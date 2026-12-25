import Foundation

/// Supported native Google Gemini models for TransKey translation.
public struct GeminiModelOption: Identifiable, Sendable, Equatable {
    public let id: String
    public let label: String
    public let thinkingLevel: String

    public static let options: [GeminiModelOption] = [
        GeminiModelOption(
            id: "gemini-3.5-flash-lite",
            label: "gemini-3.5-flash-lite（极速低延迟 · 推荐）",
            thinkingLevel: "minimal"
        ),
        GeminiModelOption(
            id: "gemini-helium",
            label: "gemini-helium（均衡流畅 · 日常默认）",
            thinkingLevel: "minimal"
        ),
        GeminiModelOption(
            id: "gemini-4-neon",
            label: "gemini-4-neon（旗舰语义 · 付费层）",
            thinkingLevel: "low"
        )
    ]

    public static func recommendedThinkingLevel(for model: String) -> String {
        let lower = model.lowercased()
        if lower.contains("flash-lite") || lower.contains("helium") {
            return "minimal"
        }
        return "low"
    }
}

/// Native Google Gemini API backend using the stable Interactions API (`POST /v1/interactions`).
/// Sets `store: false` so typed text is not retained server-side, and uses minimal/low thinking
/// for ultra-fast IME latency with 2–3 tone-aware candidates and Japanese reading hints.
public struct GeminiEngine: TranslationBackend {
    public let kind: TranslationEngineKind = .gemini
    private let session: URLSession

    /// Dedicated warm session keeping HTTP/3 QUIC connections pooled for low-latency live typing.
    private static let warmSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.waitsForConnectivity = false
        cfg.httpMaximumConnectionsPerHost = 4
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 15
        return URLSession(configuration: cfg)
    }()

    public init(session: URLSession? = nil) {
        self.session = session ?? Self.warmSession
    }

    public func translate(_ request: TranslationRequest) async throws -> [TranslationCandidate] {
        let cfg = request.configuration
        let apiKey = cfg.geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            throw TranslationEngineError.notConfigured("尚未配置 Google Gemini API Key")
        }

        let model = cfg.geminiModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "gemini-3.5-flash-lite"
            : cfg.geminiModel.trimmingCharacters(in: .whitespacesAndNewlines)

        let url = URL(string: "https://generativelanguage.googleapis.com/v1/interactions")!
        let urlRequest = try Self.buildURLRequest(
            url: url,
            apiKey: apiKey,
            model: model,
            request: request,
            includeResponseFormat: true
        )

        let (data, response) = try await perform(urlRequest)

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let errText = Self.extractAPIErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
            // If a specific model/tier rejects structured response_format, retry cleanly without it
            if http.statusCode == 400 && errText.localizedCaseInsensitiveContains("response_format") {
                let fallbackReq = try Self.buildURLRequest(
                    url: url,
                    apiKey: apiKey,
                    model: model,
                    request: request,
                    includeResponseFormat: false
                )
                let (retryData, retryResponse) = try await perform(fallbackReq)
                if let retryHTTP = retryResponse as? HTTPURLResponse, !(200...299).contains(retryHTTP.statusCode) {
                    let retryErr = Self.extractAPIErrorMessage(from: retryData) ?? "HTTP \(retryHTTP.statusCode)"
                    throw TranslationEngineError.apiError(provider: "Gemini", statusCode: retryHTTP.statusCode, message: retryErr)
                }
                return try Self.parseInteractionsResponse(
                    data: retryData,
                    targetLanguage: request.targetLanguage,
                    showReading: cfg.showJapaneseReading,
                    showNuance: cfg.showJapaneseNuanceHint,
                    defaultStyle: request.tone.shortLabel
                )
            }
            throw TranslationEngineError.apiError(provider: "Gemini", statusCode: http.statusCode, message: errText)
        }

        return try Self.parseInteractionsResponse(
            data: data,
            targetLanguage: request.targetLanguage,
            showReading: cfg.showJapaneseReading,
            showNuance: cfg.showJapaneseNuanceHint,
            defaultStyle: request.tone.shortLabel
        )
    }

    private func perform(_ urlRequest: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: urlRequest)
        } catch is CancellationError {
            throw TranslationEngineError.cancelled
        } catch {
            throw TranslationEngineError.networkFailure(error.localizedDescription)
        }
    }

    public static func buildURLRequest(
        url: URL,
        apiKey: String,
        model: String,
        request: TranslationRequest,
        includeResponseFormat: Bool = true
    ) throws -> URLRequest {
        let targetName = request.targetLanguage == .english ? "English" : "Japanese"
        let toneDesc = request.tone.promptInstruction(for: request.targetLanguage)
        let glossaryRules = GlossaryProcessor.promptRules(
            for: request.text,
            glossary: request.configuration.glossary,
            target: request.targetLanguage
        )
        let readingHint = request.targetLanguage == .japanese
            ? "For Japanese, include natural hiragana reading in \"reading\", and a very brief 6-12 Chinese-character tone/back-translation check in \"nuance\" (e.g. \"礼貌委婉：表达还有改进空间\")."
            : "Leave \"reading\" and \"nuance\" as empty strings."

        let systemInstruction = """
        You are TransKey, a high-precision macOS input method translator.
        Task: Faithfully translate the user's exact input into \(targetName).
        Rules:
        - Preserve the exact meaning, intent, tense, and nuance of the input. Never add explanations, greetings, quotes, or invented details.
        - If the input is already in \(targetName), lightly polish it for naturalness without changing its meaning.
        - Candidate 1 MUST be the most accurate, natural, idiomatic translation matching the requested tone: \(toneDesc)
        - Candidates 2 and 3 should be concise stylistic alternatives expressing the exact same meaning.\(glossaryRules)
        - \(readingHint)
        - Preserve code identifiers, URLs, product names, and numbers accurately.
        - Output ONLY valid JSON matching:
        {"candidates":[{"text":"...","reading":"...","style":"\(request.tone.shortLabel)","nuance":"..."},{"text":"...","reading":"...","style":"备选 1","nuance":"..."},{"text":"...","reading":"...","style":"备选 2","nuance":"..."}]}
        """

        let thinkingLevel = GeminiModelOption.recommendedThinkingLevel(for: model)
        var payload: [String: Any] = [
            "model": model,
            "system_instruction": systemInstruction,
            "input": request.text,
            "store": false,
            "generation_config": [
                "thinking_level": thinkingLevel
            ]
        ]

        if includeResponseFormat {
            payload["response_format"] = [
                "type": "text",
                "mime_type": "application/json",
                "schema": [
                    "type": "object",
                    "properties": [
                        "candidates": [
                            "type": "array",
                            "items": [
                                "type": "object",
                                "properties": [
                                    "text": ["type": "string"],
                                    "reading": ["type": "string"],
                                    "style": ["type": "string"],
                                    "nuance": ["type": "string"]
                                ],
                                "required": ["text", "reading", "style", "nuance"]
                            ]
                        ]
                    ],
                    "required": ["candidates"]
                ]
            ]
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 12
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        urlRequest.setValue("2026-05-20", forHTTPHeaderField: "Api-Revision")
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload)
        return urlRequest
    }

    /// Parses Gemini Interactions API response (`steps` with `model_output` content blocks,
    /// plus defensive support for `outputs` / `output_text`).
    public static func parseInteractionsResponse(
        data: Data,
        targetLanguage: TargetLanguage,
        showReading: Bool,
        showNuance: Bool = true,
        defaultStyle: String
    ) throws -> [TranslationCandidate] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TranslationEngineError.invalidResponse("Gemini 返回不是有效的 JSON")
        }

        let extractedText = extractOutputText(from: root)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !extractedText.isEmpty else {
            throw TranslationEngineError.invalidResponse("Gemini 返回译文为空")
        }

        if let structured = OpenAICompatibleEngine.parseStructuredCandidates(
            from: extractedText,
            targetLanguage: targetLanguage,
            showReading: showReading,
            showNuance: showNuance,
            defaultStyle: defaultStyle
        ), !structured.isEmpty {
            return structured
        }

        let cleaned = extractedText
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let reading = (targetLanguage == .japanese && showReading)
            ? JapaneseReadingHelper.romaji(for: cleaned)
            : nil
        return [TranslationCandidate(text: cleaned, reading: reading, styleLabel: defaultStyle)]
    }

    private static func extractOutputText(from root: [String: Any]) -> String? {
        if let steps = root["steps"] as? [[String: Any]] {
            var chunks: [String] = []
            for step in steps {
                guard (step["type"] as? String) == "model_output" else { continue }
                if let content = step["content"] as? [[String: Any]] {
                    for part in content {
                        if let text = part["text"] as? String, !text.isEmpty {
                            chunks.append(text)
                        }
                    }
                } else if let text = step["text"] as? String, !text.isEmpty {
                    chunks.append(text)
                }
            }
            if !chunks.isEmpty {
                return chunks.joined()
            }
        }

        if let direct = root["output_text"] as? String, !direct.isEmpty {
            return direct
        }
        if let outputs = root["outputs"] as? [[String: Any]] {
            let texts = outputs.compactMap { $0["text"] as? String }.filter { !$0.isEmpty }
            if !texts.isEmpty {
                return texts.joined()
            }
        }
        return nil
    }

    /// Parses error messages from both JSON object `{"error":{"message":...}}`
    /// and JSON array `[{"error":{"message":...}}]` responses returned by Google APIs.
    public static func extractAPIErrorMessage(from data: Data) -> String? {
        if let obj = try? JSONSerialization.jsonObject(with: data) {
            if let dict = obj as? [String: Any] {
                if let err = dict["error"] as? [String: Any], let msg = err["message"] as? String {
                    return msg
                }
                if let msg = dict["message"] as? String {
                    return msg
                }
            } else if let arr = obj as? [[String: Any]] {
                for item in arr {
                    if let err = item["error"] as? [String: Any], let msg = err["message"] as? String {
                        return msg
                    }
                }
            }
        }
        return String(data: data, encoding: .utf8).map { String($0.prefix(200)) }
    }
}
