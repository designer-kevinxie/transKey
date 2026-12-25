import Foundation

/// Errors produced by translation backends.
public enum TranslationEngineError: Error, LocalizedError, Sendable {
    case emptyInput
    case notConfigured(String)
    case unavailable(String)
    case languagePackNotInstalled(source: String, target: String)
    case apiError(provider: String, statusCode: Int, message: String)
    case networkFailure(String)
    case invalidResponse(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "没有可翻译的内容"
        case .notConfigured(let msg):
            return msg
        case .unavailable(let msg):
            return msg
        case .languagePackNotInstalled(let src, let dst):
            return "Apple 离线语言包未安装 (\(src) → \(dst))，可在偏好设置中一键下载"
        case .apiError(let provider, let statusCode, let message):
            return "\(provider) 接口错误 (HTTP \(statusCode)): \(message)"
        case .networkFailure(let msg):
            return "网络连接失败: \(msg)"
        case .invalidResponse(let msg):
            return "翻译结果解析失败: \(msg)"
        case .cancelled:
            return "翻译已取消"
        }
    }
}

/// Request sent to an individual translation backend.
public struct TranslationRequest: Sendable, Equatable {
    public let text: String
    public let sourceLanguage: SourceLanguage
    public let targetLanguage: TargetLanguage
    public let tone: TranslationTone
    public let configuration: TransKeyConfiguration

    public init(
        text: String,
        sourceLanguage: SourceLanguage,
        targetLanguage: TargetLanguage,
        tone: TranslationTone,
        configuration: TransKeyConfiguration
    ) {
        self.text = text
        self.sourceLanguage = sourceLanguage
        self.targetLanguage = targetLanguage
        self.tone = tone
        self.configuration = configuration
    }
}

/// Protocol implemented by each pluggable translation backend.
public protocol TranslationBackend: Sendable {
    var kind: TranslationEngineKind { get }
    func translate(_ request: TranslationRequest) async throws -> [TranslationCandidate]
}

/// High-level protocol consumed by the IME session engine (enables deterministic mock testing).
public protocol TranslationServiceProtocol: Sendable {
    func translate(
        text: String,
        target: TargetLanguage,
        tone: TranslationTone,
        configuration: TransKeyConfiguration
    ) async throws -> TranslationResult
}

/// Helper for applying user glossary terms both as prompt instructions (for LLM engines)
/// and as placeholder/post-processing locks (for neural machine translation engines).
public enum GlossaryProcessor {
    public struct PreparedText: Sendable {
        public let processedText: String
        public let replacements: [(placeholder: String, targetTerm: String)]
    }

    /// Builds concise LLM glossary instructions for any matching terms in `text`.
    public static func promptRules(for text: String, glossary: [GlossaryEntry], target: TargetLanguage) -> String {
        let matched = glossary.filter { entry in
            let src = entry.sourceTerm.trimmingCharacters(in: .whitespacesAndNewlines)
            let dst = entry.target(for: target).trimmingCharacters(in: .whitespacesAndNewlines)
            return !src.isEmpty && !dst.isEmpty && text.localizedCaseInsensitiveContains(src)
        }
        guard !matched.isEmpty else { return "" }
        let lines = matched.map { "- \"\($0.sourceTerm)\" MUST be translated as \"\($0.target(for: target))\"" }
        return "\nTerminology glossary (strictly follow):\n" + lines.joined(separator: "\n")
    }

    /// Replaces glossary terms with opaque markers before NMT (Apple/DeepL/Google) and restores them afterwards.
    public static func protectTerms(in text: String, glossary: [GlossaryEntry], target: TargetLanguage) -> PreparedText {
        var current = text
        var replacements: [(String, String)] = []

        // Sort longest source terms first to avoid partial shadowing
        let sorted = glossary.sorted { $0.sourceTerm.count > $1.sourceTerm.count }
        for (idx, entry) in sorted.enumerated() {
            let src = entry.sourceTerm.trimmingCharacters(in: .whitespacesAndNewlines)
            let dst = entry.target(for: target).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !src.isEmpty, !dst.isEmpty, current.contains(src) else { continue }
            let token = "TKTERM\(idx)X"
            current = current.replacingOccurrences(of: src, with: token)
            replacements.append((token, dst))
        }
        return PreparedText(processedText: current, replacements: replacements)
    }

    public static func restoreTerms(in text: String, replacements: [(placeholder: String, targetTerm: String)]) -> String {
        var result = text
        for (placeholder, targetTerm) in replacements {
            result = result.replacingOccurrences(of: placeholder, with: targetTerm, options: .caseInsensitive)
        }
        return result
    }
}
