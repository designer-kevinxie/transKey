import Foundation

/// Target translation language supported by TransKey.
public enum TargetLanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case english = "en"
    case japanese = "ja"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .english: return "English"
        case .japanese: return "日本語"
        }
    }

    public var chineseName: String {
        switch self {
        case .english: return "英语"
        case .japanese: return "日语"
        }
    }

    public var shortBadge: String {
        switch self {
        case .english: return "EN"
        case .japanese: return "JA"
        }
    }

    public var flag: String {
        switch self {
        case .english: return "🇺🇸"
        case .japanese: return "🇯🇵"
        }
    }

    public var toggled: TargetLanguage {
        switch self {
        case .english: return .japanese
        case .japanese: return .english
        }
    }

    public var bcp47Code: String {
        switch self {
        case .english: return "en-US"
        case .japanese: return "ja-JP"
        }
    }

    public var deeplCode: String {
        switch self {
        case .english: return "EN-US"
        case .japanese: return "JA"
        }
    }
}

/// Source language detected or specified.
public enum SourceLanguage: String, CaseIterable, Codable, Sendable {
    case chineseSimplified = "zh-Hans"
    case english = "en"
    case japanese = "ja"
    case auto = "auto"

    public var googleCode: String {
        switch self {
        case .chineseSimplified: return "zh-CN"
        case .english: return "en"
        case .japanese: return "ja"
        case .auto: return "auto"
        }
    }

    public var deeplCode: String? {
        switch self {
        case .chineseSimplified: return "ZH"
        case .english: return "EN"
        case .japanese: return "JA"
        case .auto: return nil
        }
    }

    public var shortBadge: String {
        switch self {
        case .chineseSimplified: return "中"
        case .english: return "EN"
        case .japanese: return "日"
        case .auto: return "自动"
        }
    }
}

/// Tone / register for translation output (especially powerful for Japanese keigo vs casual and English business vs chat).
public enum TranslationTone: String, CaseIterable, Codable, Sendable, Identifiable {
    case natural = "natural"
    case formal = "formal"
    case casual = "casual"
    case concise = "concise"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .natural: return "自然"
        case .formal: return "正式 / 敬语"
        case .casual: return "口语 / 轻松"
        case .concise: return "简洁 / 商务"
        }
    }

    public var shortLabel: String {
        switch self {
        case .natural: return "自然"
        case .formal: return "敬语"
        case .casual: return "口语"
        case .concise: return "简洁"
        }
    }

    public var next: TranslationTone {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return .natural }
        return all[(idx + 1) % all.count]
    }

    public func promptInstruction(for target: TargetLanguage) -> String {
        switch (self, target) {
        case (.natural, .english):
            return "Natural, idiomatic modern English suitable for everyday and workplace communication."
        case (.formal, .english):
            return "Polite, formal, professional business English."
        case (.casual, .english):
            return "Friendly, relaxed, conversational English suitable for chat or Slack."
        case (.concise, .english):
            return "Ultra-concise, direct, punchy English with zero filler words."
        case (.natural, .japanese):
            return "Natural, idiomatic Japanese using polite です/ます form (丁寧語)."
        case (.formal, .japanese):
            return "Respectful Japanese business keigo (敬語 / 謙譲語・尊敬語) appropriate for clients or superiors."
        case (.casual, .japanese):
            return "Casual, friendly Japanese (タメ口 / 普通体) appropriate for close friends or peers."
        case (.concise, .japanese):
            return "Short, clear, concise Japanese suitable for quick chat messages or UI."
        }
    }
}

/// Supported translation engine backends.
public enum TranslationEngineKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case auto = "auto"
    case gemini = "gemini"
    case appleTranslation = "apple_translation"
    case appleIntelligence = "apple_intelligence"
    case openAICompatible = "openai_compatible"
    case deepL = "deepl"
    case googleFast = "google_fast"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "智能自动 (推荐)"
        case .gemini: return "Google Gemini (AI Studio 原生)"
        case .appleTranslation: return "Apple 本地翻译 (离线)"
        case .appleIntelligence: return "Apple Intelligence (端侧 AI)"
        case .openAICompatible: return "OpenAI / DeepSeek / Ollama"
        case .deepL: return "DeepL API"
        case .googleFast: return "Google 极速翻译 (免配置)"
        }
    }

    public var shortBadge: String {
        switch self {
        case .auto: return "Auto"
        case .gemini: return "Gemini"
        case .appleTranslation: return "Apple 本地"
        case .appleIntelligence: return "Apple AI"
        case .openAICompatible: return "LLM"
        case .deepL: return "DeepL"
        case .googleFast: return "Google"
        }
    }

    public var subtitle: String {
        switch self {
        case .auto: return "优先使用已配置的 Gemini / LLM / 本地离线引擎，不可用时自动降级到免配置极速翻译"
        case .gemini: return "直连 Google Gemini 原生 Interactions API（store=false 不留存输入），极速输出 3 条风格候选与日语读音"
        case .appleTranslation: return "macOS 原生离线翻译，零网络延迟、完全隐私（需下载系统语言包）"
        case .appleIntelligence: return "macOS 端侧 FoundationModels 大模型，支持语气切换与多候选"
        case .openAICompatible: return "支持 OpenAI、DeepSeek、Groq、Ollama 本地模型，支持 3 候选 + 日语读音"
        case .deepL: return "支持 DeepL Free / Pro API，自动映射正式/口语敬语"
        case .googleFast: return "开箱即用，无需 API Key，响应快，自动提供日语罗马音读音"
        }
    }
}

/// A single translation candidate shown in the HUD.
public struct TranslationCandidate: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let text: String
    /// Optional reading/pronunciation hint (e.g. Hiragana or Romaji for Japanese).
    public let reading: String?
    /// Optional style label (e.g. "标准", "敬语", "口语").
    public let styleLabel: String?
    /// Optional concise Chinese nuance/back-translation hint (especially helpful for verifying Japanese register).
    public let nuanceNote: String?

    public init(
        id: String = UUID().uuidString,
        text: String,
        reading: String? = nil,
        styleLabel: String? = nil,
        nuanceNote: String? = nil
    ) {
        self.id = id
        self.text = text
        self.reading = reading
        self.styleLabel = styleLabel
        self.nuanceNote = nuanceNote
    }
}

/// Result returned by a translation engine.
public struct TranslationResult: Equatable, Sendable {
    public let sourceText: String
    public let detectedSource: SourceLanguage
    public let targetLanguage: TargetLanguage
    public let tone: TranslationTone
    public let candidates: [TranslationCandidate]
    public let engineUsed: TranslationEngineKind
    public let latencyMs: Int
    public let fromCache: Bool
    public let fallbackNotice: String?

    public init(
        sourceText: String,
        detectedSource: SourceLanguage,
        targetLanguage: TargetLanguage,
        tone: TranslationTone,
        candidates: [TranslationCandidate],
        engineUsed: TranslationEngineKind,
        latencyMs: Int,
        fromCache: Bool = false,
        fallbackNotice: String? = nil
    ) {
        self.sourceText = sourceText
        self.detectedSource = detectedSource
        self.targetLanguage = targetLanguage
        self.tone = tone
        self.candidates = candidates
        self.engineUsed = engineUsed
        self.latencyMs = latencyMs
        self.fromCache = fromCache
        self.fallbackNotice = fallbackNotice
    }
}

/// User-defined glossary entry to lock terminology translation.
public struct GlossaryEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var sourceTerm: String
    public var englishTarget: String
    public var japaneseTarget: String

    public init(
        id: UUID = UUID(),
        sourceTerm: String,
        englishTarget: String,
        japaneseTarget: String
    ) {
        self.id = id
        self.sourceTerm = sourceTerm
        self.englishTarget = englishTarget
        self.japaneseTarget = japaneseTarget
    }

    public func target(for language: TargetLanguage) -> String {
        switch language {
        case .english: return englishTarget
        case .japanese: return japaneseTarget
        }
    }
}

/// Saved translation history record.
public struct HistoryRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let sourceText: String
    public let translatedText: String
    public let reading: String?
    public let targetLanguage: TargetLanguage
    public let tone: TranslationTone
    public let engineUsed: TranslationEngineKind

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        sourceText: String,
        translatedText: String,
        reading: String? = nil,
        targetLanguage: TargetLanguage,
        tone: TranslationTone,
        engineUsed: TranslationEngineKind
    ) {
        self.id = id
        self.timestamp = timestamp
        self.sourceText = sourceText
        self.translatedText = translatedText
        self.reading = reading
        self.targetLanguage = targetLanguage
        self.tone = tone
        self.engineUsed = engineUsed
    }
}

/// Input typing mode inside TransKey.
public enum TypingMode: String, Codable, Sendable, CaseIterable {
    /// Built-in Chinese Pinyin composer -> translates composed Chinese to target language.
    case chinesePinyin = "pinyin"
    /// Direct text buffer (e.g. English/mixed text) -> translates directly to target language.
    case directTranslate = "direct"
    /// Pass-through raw keyboard input without intercepting (quick pause).
    case passthrough = "passthrough"

    public var shortLabel: String {
        switch self {
        case .chinesePinyin: return "拼音"
        case .directTranslate: return "直输"
        case .passthrough: return "暂停"
        }
    }

    public var nextActive: TypingMode {
        switch self {
        case .chinesePinyin: return .directTranslate
        case .directTranslate: return .chinesePinyin
        case .passthrough: return .chinesePinyin
        }
    }
}

/// Saved per-application input preference (e.g. Slack -> EN, LINE -> JA, Terminal -> passthrough).
public struct AppInputProfile: Codable, Equatable, Sendable, Identifiable {
    public var id: String { bundleIdentifier }
    public let bundleIdentifier: String
    public var appName: String
    public var targetLanguage: TargetLanguage
    public var typingMode: TypingMode
    public var tone: TranslationTone
    public var updatedAt: Date

    public init(
        bundleIdentifier: String,
        appName: String,
        targetLanguage: TargetLanguage,
        typingMode: TypingMode,
        tone: TranslationTone,
        updatedAt: Date = Date()
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.targetLanguage = targetLanguage
        self.typingMode = typingMode
        self.tone = tone
        self.updatedAt = updatedAt
    }
}

/// Preset configurations for popular OpenAI-compatible providers.
public struct OpenAIProviderPreset: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let baseURL: String
    public let defaultModel: String
    public let requiresAPIKey: Bool

    public static let presets: [OpenAIProviderPreset] = [
        OpenAIProviderPreset(
            id: "openai",
            name: "OpenAI",
            baseURL: "https://api.openai.com/v1",
            defaultModel: "gpt-4.1-mini",
            requiresAPIKey: true
        ),
        OpenAIProviderPreset(
            id: "deepseek",
            name: "DeepSeek",
            baseURL: "https://api.deepseek.com/v1",
            defaultModel: "deepseek-chat",
            requiresAPIKey: true
        ),
        OpenAIProviderPreset(
            id: "gemini",
            name: "Google Gemini (OpenAI 兼容)",
            baseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
            defaultModel: "gemini-3.5-flash-lite",
            requiresAPIKey: true
        ),
        OpenAIProviderPreset(
            id: "groq",
            name: "Groq (超低延迟)",
            baseURL: "https://api.groq.com/openai/v1",
            defaultModel: "llama-3.3-70b-versatile",
            requiresAPIKey: true
        ),
        OpenAIProviderPreset(
            id: "ollama",
            name: "Ollama (本机离线模型)",
            baseURL: "http://127.0.0.1:11434/v1",
            defaultModel: "qwen2.5:7b",
            requiresAPIKey: false
        )
    ]
}
