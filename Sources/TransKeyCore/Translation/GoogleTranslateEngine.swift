import Foundation

/// Zero-configuration fast Google Translate backend (gtx endpoint).
/// Works out of the box with no API key required, and automatically extracts Japanese romanization!
public struct GoogleTranslateEngine: TranslationBackend {
    public let kind: TranslationEngineKind = .googleFast
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func translate(_ request: TranslationRequest) async throws -> [TranslationCandidate] {
        let prepared = GlossaryProcessor.protectTerms(
            in: request.text,
            glossary: request.configuration.glossary,
            target: request.targetLanguage
        )

        var components = URLComponents(string: "https://translate.googleapis.com/translate_a/single")!
        components.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: request.sourceLanguage.googleCode),
            URLQueryItem(name: "tl", value: request.targetLanguage.rawValue),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "dt", value: "rm"),
            URLQueryItem(name: "q", value: prepared.processedText)
        ]

        guard let url = components.url else {
            throw TranslationEngineError.invalidResponse("无法构造翻译 URL")
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "GET"
        urlRequest.timeoutInterval = 6
        urlRequest.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: urlRequest)
        } catch is CancellationError {
            throw TranslationEngineError.cancelled
        } catch {
            throw TranslationEngineError.networkFailure(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let hint = http.statusCode == 429 ? "免费接口触发频控限流，建议配置 Gemini 或下载 Apple 离线语言包" : "HTTP \(http.statusCode)"
            throw TranslationEngineError.apiError(provider: "Google", statusCode: http.statusCode, message: hint)
        }

        return try Self.parseResponse(
            data: data,
            replacements: prepared.replacements,
            targetLanguage: request.targetLanguage,
            showReading: request.configuration.showJapaneseReading
        )
    }

    /// Parses the compact JSON array returned by Google Translate's gtx endpoint:
    /// `[[["translated","source",null,null,10],[null,null,"romaji_reading"]], ...]`
    public static func parseResponse(
        data: Data,
        replacements: [(placeholder: String, targetTerm: String)],
        targetLanguage: TargetLanguage,
        showReading: Bool
    ) throws -> [TranslationCandidate] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [Any],
              let sentences = root.first as? [Any] else {
            throw TranslationEngineError.invalidResponse("Google 翻译返回格式异常")
        }

        var translatedChunks: [String] = []
        var romanizedChunks: [String] = []

        for item in sentences {
            guard let tuple = item as? [Any] else { continue }
            if let translated = tuple.first as? String, !translated.isEmpty {
                translatedChunks.append(translated)
            }
            // Reading/transliteration sits at index 2 when dt=rm is requested
            if tuple.count > 2, let rm = tuple[2] as? String, !rm.isEmpty {
                romanizedChunks.append(rm)
            }
        }

        let joined = translatedChunks.joined()
        let finalText = GlossaryProcessor.restoreTerms(in: joined, replacements: replacements)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !finalText.isEmpty else {
            throw TranslationEngineError.invalidResponse("译文为空")
        }

        var reading: String? = nil
        if targetLanguage == .japanese && showReading {
            let rm = romanizedChunks.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            reading = !rm.isEmpty ? rm : JapaneseReadingHelper.romaji(for: finalText)
        }

        return [
            TranslationCandidate(
                text: finalText,
                reading: reading,
                styleLabel: "标准"
            )
        ]
    }
}
