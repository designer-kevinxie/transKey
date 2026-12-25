import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// On-device Apple Intelligence LLM translation backend (macOS 26+ FoundationModels).
/// Supports tone control and multi-variant suggestions completely offline on Apple Silicon Macs!
public struct AppleIntelligenceEngine: TranslationBackend {
    public let kind: TranslationEngineKind = .appleIntelligence

    public init() {}

    public static var isAvailableOnThisMac: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return SystemLanguageModel.default.isAvailable
        }
        #endif
        return false
    }

    public func translate(_ request: TranslationRequest) async throws -> [TranslationCandidate] {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard SystemLanguageModel.default.isAvailable else {
                throw TranslationEngineError.unavailable("此 Mac 未启用或不支持 Apple Intelligence 端侧模型")
            }

            let targetName = request.targetLanguage == .english ? "English" : "Japanese"
            let toneDesc = request.tone.promptInstruction(for: request.targetLanguage)
            let glossaryRules = GlossaryProcessor.promptRules(
                for: request.text,
                glossary: request.configuration.glossary,
                target: request.targetLanguage
            )

            let instructions = """
            You are a lightning-fast bilingual translator inside a macOS keyboard input method.
            Translate the user's input into \(targetName).
            Style requirement: \(toneDesc)\(glossaryRules)
            Output ONLY valid JSON with no markdown code fences:
            {"candidates":[{"text":"primary translation","reading":"optional romaji or hiragana for Japanese, empty for English","style":"\(request.tone.shortLabel)"},{"text":"alternative natural phrasing","reading":"","style":"备选"}]}
            Keep translations crisp, idiomatic, and preserve inline technical terms or code identifiers.
            """

            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: request.text)
            let raw = response.content.trimmingCharacters(in: .whitespacesAndNewlines)

            if let parsed = OpenAICompatibleEngine.parseStructuredCandidates(
                from: raw,
                targetLanguage: request.targetLanguage,
                showReading: request.configuration.showJapaneseReading,
                defaultStyle: request.tone.shortLabel
            ), !parsed.isEmpty {
                return parsed
            }

            // Graceful fallback if model returned plain translated text instead of JSON
            let cleaned = raw
                .replacingOccurrences(of: "```json", with: "")
                .replacingOccurrences(of: "```", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else {
                throw TranslationEngineError.invalidResponse("Apple Intelligence 返回为空")
            }
            let reading = (request.targetLanguage == .japanese && request.configuration.showJapaneseReading)
                ? JapaneseReadingHelper.romaji(for: cleaned)
                : nil
            return [TranslationCandidate(text: cleaned, reading: reading, styleLabel: request.tone.shortLabel)]
        } else {
            throw TranslationEngineError.unavailable("Apple Intelligence 需要 macOS 26 或更新版本")
        }
        #else
        throw TranslationEngineError.unavailable("当前 SDK 不支持 FoundationModels")
        #endif
    }
}
