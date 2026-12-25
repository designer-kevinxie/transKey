import Foundation

/// DeepL API (Free & Pro) translation backend with automatic formality mapping.
public struct DeepLEngine: TranslationBackend {
    public let kind: TranslationEngineKind = .deepL
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func translate(_ request: TranslationRequest) async throws -> [TranslationCandidate] {
        let cfg = request.configuration
        let key = cfg.deepLAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw TranslationEngineError.notConfigured("尚未配置 DeepL API Key")
        }

        // DeepL Free keys end with ":fx"
        let useFree = !cfg.deepLUseProEndpoint && (key.hasSuffix(":fx") || !cfg.deepLUseProEndpoint)
        let host = useFree ? "https://api-free.deepl.com/v2/translate" : "https://api.deepl.com/v2/translate"
        guard let url = URL(string: host) else {
            throw TranslationEngineError.notConfigured("无效的 DeepL URL")
        }

        let prepared = GlossaryProcessor.protectTerms(
            in: request.text,
            glossary: cfg.glossary,
            target: request.targetLanguage
        )

        var payload: [String: Any] = [
            "text": [prepared.processedText],
            "target_lang": request.targetLanguage.deeplCode
        ]
        if let srcCode = request.sourceLanguage.deeplCode {
            payload["source_lang"] = srcCode
        }
        // DeepL formality is supported for JA (prefer_more / prefer_less)
        if request.targetLanguage == .japanese {
            switch request.tone {
            case .formal:
                payload["formality"] = "prefer_more"
            case .casual:
                payload["formality"] = "prefer_less"
            case .natural, .concise:
                payload["formality"] = "default"
            }
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 8
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("DeepL-Auth-Key \(key)", forHTTPHeaderField: "Authorization")
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: urlRequest)
        } catch is CancellationError {
            throw TranslationEngineError.cancelled
        } catch {
            throw TranslationEngineError.networkFailure(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let errText = GeminiEngine.extractAPIErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
            throw TranslationEngineError.apiError(provider: "DeepL", statusCode: http.statusCode, message: errText)
        }

        return try Self.parseResponse(
            data: data,
            replacements: prepared.replacements,
            targetLanguage: request.targetLanguage,
            showReading: cfg.showJapaneseReading
        )
    }

    public static func parseResponse(
        data: Data,
        replacements: [(placeholder: String, targetTerm: String)],
        targetLanguage: TargetLanguage,
        showReading: Bool
    ) throws -> [TranslationCandidate] {
        struct DeepLResponse: Decodable {
            struct Item: Decodable {
                let text: String
            }
            let translations: [Item]
        }

        let decoded = try JSONDecoder().decode(DeepLResponse.self, from: data)
        guard let rawText = decoded.translations.first?.text else {
            throw TranslationEngineError.invalidResponse("DeepL 返回为空")
        }

        let finalText = GlossaryProcessor.restoreTerms(in: rawText, replacements: replacements)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !finalText.isEmpty else {
            throw TranslationEngineError.invalidResponse("DeepL 译文为空")
        }

        let reading = (targetLanguage == .japanese && showReading)
            ? JapaneseReadingHelper.romaji(for: finalText)
            : nil

        return [
            TranslationCandidate(
                text: finalText,
                reading: reading,
                styleLabel: "DeepL"
            )
        ]
    }
}
