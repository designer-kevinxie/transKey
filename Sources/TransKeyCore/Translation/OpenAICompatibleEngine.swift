import Foundation

/// OpenAI-compatible Chat Completions translation backend.
/// Works seamlessly with OpenAI, DeepSeek, Groq, Gemini OpenAI endpoint, OpenRouter, and local Ollama.
public struct OpenAICompatibleEngine: TranslationBackend {
    public let kind: TranslationEngineKind = .openAICompatible
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func translate(_ request: TranslationRequest) async throws -> [TranslationCandidate] {
        let cfg = request.configuration
        guard cfg.isOpenAIConfigured else {
            throw TranslationEngineError.notConfigured("尚未配置 OpenAI / LLM API Key 或本地模型地址")
        }

        var base = cfg.openAIBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        let endpointString = base.hasSuffix("/chat/completions") ? base : "\(base)/chat/completions"
        guard let url = URL(string: endpointString) else {
            throw TranslationEngineError.notConfigured("无效的 API Base URL: \(base)")
        }

        let targetName = request.targetLanguage == .english ? "English" : "Japanese"
        let toneDesc = request.tone.promptInstruction(for: request.targetLanguage)
        let glossaryRules = GlossaryProcessor.promptRules(
            for: request.text,
            glossary: cfg.glossary,
            target: request.targetLanguage
        )

        let readingHint = request.targetLanguage == .japanese
            ? "For Japanese, include natural hiragana reading in \"reading\", and a brief 6-12 Chinese-character tone/back-translation check in \"nuance\" (e.g. \"敬语委婉：请求确认时间\")."
            : "Leave \"reading\" and \"nuance\" as empty strings."

        let systemPrompt = """
        You are TransKey, a high-precision macOS input method translator.
        Task: Faithfully translate the user's exact input into \(targetName).
        Rules:
        - Preserve the exact meaning, intent, and nuance. Never add explanations, commentary, quotes, or invented content.
        - Candidate 1 MUST be the most accurate, natural, idiomatic translation matching the requested tone: \(toneDesc)
        - Candidates 2 and 3 should be genuine stylistic alternatives with the exact same meaning.\(glossaryRules)
        - \(readingHint)
        - Preserve code identifiers, URLs, product names, and numbers accurately.
        - Return strictly valid JSON (no markdown fences) matching:
        {"candidates":[{"text":"...","reading":"...","style":"\(request.tone.shortLabel)","nuance":"..."},{"text":"...","reading":"...","style":"备选 1","nuance":"..."},{"text":"...","reading":"...","style":"备选 2","nuance":"..."}]}
        """

        let body: [String: Any] = [
            "model": cfg.openAIModel.trimmingCharacters(in: .whitespacesAndNewlines),
            "temperature": 0.25,
            "max_tokens": 350,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": request.text]
            ]
        ]

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 10
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let key = cfg.openAIAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            urlRequest.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: body)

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
            throw TranslationEngineError.apiError(provider: "LLM", statusCode: http.statusCode, message: errText)
        }

        return try Self.parseOpenAIResponse(
            data: data,
            targetLanguage: request.targetLanguage,
            showReading: cfg.showJapaneseReading,
            showNuance: cfg.showJapaneseNuanceHint,
            defaultStyle: request.tone.shortLabel
        )
    }

    public static func parseOpenAIResponse(
        data: Data,
        targetLanguage: TargetLanguage,
        showReading: Bool,
        showNuance: Bool = true,
        defaultStyle: String
    ) throws -> [TranslationCandidate] {
        struct ChatResponse: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable {
                    let content: String?
                }
                let message: Message
            }
            let choices: [Choice]
        }

        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        guard let content = decoded.choices.first?.message.content?.trimmingCharacters(in: .whitespacesAndNewlines),
              !content.isEmpty else {
            throw TranslationEngineError.invalidResponse("LLM 返回内容为空")
        }

        if let structured = parseStructuredCandidates(
            from: content,
            targetLanguage: targetLanguage,
            showReading: showReading,
            showNuance: showNuance,
            defaultStyle: defaultStyle
        ), !structured.isEmpty {
            return structured
        }

        // Plain-text fallback
        let cleaned = content
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let reading = (targetLanguage == .japanese && showReading) ? JapaneseReadingHelper.romaji(for: cleaned) : nil
        return [TranslationCandidate(text: cleaned, reading: reading, styleLabel: defaultStyle)]
    }

    public static func parseStructuredCandidates(
        from rawText: String,
        targetLanguage: TargetLanguage,
        showReading: Bool,
        showNuance: Bool = true,
        defaultStyle: String
    ) -> [TranslationCandidate]? {
        struct Payload: Decodable {
            struct Item: Decodable {
                let text: String
                let reading: String?
                let style: String?
                let nuance: String?
            }
            let candidates: [Item]
        }

        // Extract JSON object even if the model wrapped it in markdown fences or prose
        let stripped = rawText
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let jsonSlice: String
        if let firstBrace = stripped.firstIndex(of: "{"),
           let lastBrace = stripped.lastIndex(of: "}"),
           firstBrace <= lastBrace {
            jsonSlice = String(stripped[firstBrace...lastBrace])
        } else {
            jsonSlice = stripped
        }

        guard let jsonData = jsonSlice.data(using: .utf8),
              let payload = try? JSONDecoder().decode(Payload.self, from: jsonData) else {
            return nil
        }

        var seen = Set<String>()
        var results: [TranslationCandidate] = []
        for item in payload.candidates {
            let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            var reading = item.reading?.trimmingCharacters(in: .whitespacesAndNewlines)
            if reading?.isEmpty == true { reading = nil }
            if targetLanguage == .japanese && showReading && reading == nil {
                reading = JapaneseReadingHelper.romaji(for: trimmed)
            }
            if !showReading {
                reading = nil
            }
            var nuance = item.nuance?.trimmingCharacters(in: .whitespacesAndNewlines)
            if nuance?.isEmpty == true || !showNuance || targetLanguage != .japanese {
                nuance = nil
            }
            let style = item.style?.trimmingCharacters(in: .whitespacesAndNewlines)
            results.append(
                TranslationCandidate(
                    text: trimmed,
                    reading: reading,
                    styleLabel: (style?.isEmpty == false) ? style : defaultStyle,
                    nuanceNote: nuance
                )
            )
            if results.count >= 3 { break }
        }
        return results
    }
}
