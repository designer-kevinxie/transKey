import Foundation
import Observation

/// Immutable snapshot of settings passed safely across actor boundaries.
public struct TransKeyConfiguration: Sendable, Equatable {
    public var defaultTargetLanguage: TargetLanguage
    public var defaultTone: TranslationTone
    public var preferredEngine: TranslationEngineKind
    public var autoLiveTranslate: Bool
    public var liveTranslateDebounceMs: Int
    public var showJapaneseReading: Bool
    public var fuzzyPinyinEnabled: Bool
    public var smartPunctuationEnabled: Bool
    public var inputMemoryEnabled: Bool
    public var perAppMemoryEnabled: Bool
    public var showJapaneseNuanceHint: Bool
    public var geminiAPIKey: String
    public var geminiModel: String
    public var openAIBaseURL: String
    public var openAIModel: String
    public var openAIAPIKey: String
    public var deepLAPIKey: String
    public var deepLUseProEndpoint: Bool
    public var glossary: [GlossaryEntry]

    public init(
        defaultTargetLanguage: TargetLanguage = .english,
        defaultTone: TranslationTone = .natural,
        preferredEngine: TranslationEngineKind = .auto,
        autoLiveTranslate: Bool = true,
        liveTranslateDebounceMs: Int = 260,
        showJapaneseReading: Bool = true,
        fuzzyPinyinEnabled: Bool = false,
        smartPunctuationEnabled: Bool = true,
        inputMemoryEnabled: Bool = true,
        perAppMemoryEnabled: Bool = true,
        showJapaneseNuanceHint: Bool = true,
        geminiAPIKey: String = "",
        geminiModel: String = "gemini-3.5-flash-lite",
        openAIBaseURL: String = "https://api.openai.com/v1",
        openAIModel: String = "gpt-4.1-mini",
        openAIAPIKey: String = "",
        deepLAPIKey: String = "",
        deepLUseProEndpoint: Bool = false,
        glossary: [GlossaryEntry] = []
    ) {
        self.defaultTargetLanguage = defaultTargetLanguage
        self.defaultTone = defaultTone
        self.preferredEngine = preferredEngine
        self.autoLiveTranslate = autoLiveTranslate
        self.liveTranslateDebounceMs = liveTranslateDebounceMs
        self.showJapaneseReading = showJapaneseReading
        self.fuzzyPinyinEnabled = fuzzyPinyinEnabled
        self.smartPunctuationEnabled = smartPunctuationEnabled
        self.inputMemoryEnabled = inputMemoryEnabled
        self.perAppMemoryEnabled = perAppMemoryEnabled
        self.showJapaneseNuanceHint = showJapaneseNuanceHint
        self.geminiAPIKey = geminiAPIKey
        self.geminiModel = geminiModel
        self.openAIBaseURL = openAIBaseURL
        self.openAIModel = openAIModel
        self.openAIAPIKey = openAIAPIKey
        self.deepLAPIKey = deepLAPIKey
        self.deepLUseProEndpoint = deepLUseProEndpoint
        self.glossary = glossary
    }

    public var isGeminiConfigured: Bool {
        !geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var isOpenAIConfigured: Bool {
        let base = openAIBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return false }
        // Local Ollama/LM Studio doesn't require an API key
        if base.contains("127.0.0.1") || base.contains("localhost") {
            return !openAIModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return !openAIAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var isDeepLConfigured: Bool {
        !deepLAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Persistent settings & history store backed by UserDefaults + Keychain.
@MainActor
@Observable
public final class SettingsStore {
    public static let shared = SettingsStore()

    private let defaults: UserDefaults
    private let useKeychain: Bool

    private enum Keys {
        static let targetLanguage = "tk.defaultTargetLanguage"
        static let tone = "tk.defaultTone"
        static let preferredEngine = "tk.preferredEngine"
        static let autoLiveTranslate = "tk.autoLiveTranslate"
        static let debounceMs = "tk.debounceMs"
        static let showJapaneseReading = "tk.showJapaneseReading"
        static let fuzzyPinyin = "tk.fuzzyPinyin"
        static let smartPunctuation = "tk.smartPunctuation"
        static let inputMemory = "tk.inputMemory"
        static let perAppMemory = "tk.perAppMemory"
        static let showJapaneseNuance = "tk.showJapaneseNuance"
        static let appProfiles = "tk.appProfiles"
        static let geminiModel = "tk.geminiModel"
        static let openAIBaseURL = "tk.openAIBaseURL"
        static let openAIModel = "tk.openAIModel"
        static let deepLUsePro = "tk.deepLUsePro"
        static let glossary = "tk.glossary"
        static let history = "tk.history"
        static let geminiKeychainKey = "gemini_api_key"
        static let openAIKeychainKey = "openai_api_key"
        static let deepLKeychainKey = "deepl_api_key"
    }

    public var defaultTargetLanguage: TargetLanguage {
        didSet { defaults.set(defaultTargetLanguage.rawValue, forKey: Keys.targetLanguage) }
    }

    public var defaultTone: TranslationTone {
        didSet { defaults.set(defaultTone.rawValue, forKey: Keys.tone) }
    }

    public var preferredEngine: TranslationEngineKind {
        didSet { defaults.set(preferredEngine.rawValue, forKey: Keys.preferredEngine) }
    }

    public var autoLiveTranslate: Bool {
        didSet { defaults.set(autoLiveTranslate, forKey: Keys.autoLiveTranslate) }
    }

    public var liveTranslateDebounceMs: Int {
        didSet { defaults.set(liveTranslateDebounceMs, forKey: Keys.debounceMs) }
    }

    public var showJapaneseReading: Bool {
        didSet { defaults.set(showJapaneseReading, forKey: Keys.showJapaneseReading) }
    }

    public var fuzzyPinyinEnabled: Bool {
        didSet { defaults.set(fuzzyPinyinEnabled, forKey: Keys.fuzzyPinyin) }
    }

    public var smartPunctuationEnabled: Bool {
        didSet { defaults.set(smartPunctuationEnabled, forKey: Keys.smartPunctuation) }
    }

    public var inputMemoryEnabled: Bool {
        didSet { defaults.set(inputMemoryEnabled, forKey: Keys.inputMemory) }
    }

    public var perAppMemoryEnabled: Bool {
        didSet { defaults.set(perAppMemoryEnabled, forKey: Keys.perAppMemory) }
    }

    public var showJapaneseNuanceHint: Bool {
        didSet { defaults.set(showJapaneseNuanceHint, forKey: Keys.showJapaneseNuance) }
    }

    public var appProfiles: [String: AppInputProfile] {
        didSet {
            if let data = try? JSONEncoder().encode(appProfiles) {
                defaults.set(data, forKey: Keys.appProfiles)
            }
        }
    }

    public var geminiModel: String {
        didSet { defaults.set(geminiModel, forKey: Keys.geminiModel) }
    }

    public var geminiAPIKey: String {
        didSet {
            if useKeychain {
                KeychainHelper.save(key: Keys.geminiKeychainKey, value: geminiAPIKey)
            }
        }
    }

    public var openAIBaseURL: String {
        didSet { defaults.set(openAIBaseURL, forKey: Keys.openAIBaseURL) }
    }

    public var openAIModel: String {
        didSet { defaults.set(openAIModel, forKey: Keys.openAIModel) }
    }

    public var openAIAPIKey: String {
        didSet {
            if useKeychain {
                KeychainHelper.save(key: Keys.openAIKeychainKey, value: openAIAPIKey)
            }
        }
    }

    public var deepLAPIKey: String {
        didSet {
            if useKeychain {
                KeychainHelper.save(key: Keys.deepLKeychainKey, value: deepLAPIKey)
            }
        }
    }

    public var deepLUseProEndpoint: Bool {
        didSet { defaults.set(deepLUseProEndpoint, forKey: Keys.deepLUsePro) }
    }

    public var glossary: [GlossaryEntry] {
        didSet {
            if let data = try? JSONEncoder().encode(glossary) {
                defaults.set(data, forKey: Keys.glossary)
            }
        }
    }

    public var history: [HistoryRecord] {
        didSet {
            if let data = try? JSONEncoder().encode(history) {
                defaults.set(data, forKey: Keys.history)
            }
        }
    }

    public init(defaults: UserDefaults = .standard, useKeychain: Bool = true) {
        self.defaults = defaults
        self.useKeychain = useKeychain

        self.defaultTargetLanguage = defaults.string(forKey: Keys.targetLanguage)
            .flatMap(TargetLanguage.init(rawValue:)) ?? .english
        self.defaultTone = defaults.string(forKey: Keys.tone)
            .flatMap(TranslationTone.init(rawValue:)) ?? .natural
        self.preferredEngine = defaults.string(forKey: Keys.preferredEngine)
            .flatMap(TranslationEngineKind.init(rawValue:)) ?? .auto
        self.autoLiveTranslate = defaults.object(forKey: Keys.autoLiveTranslate) as? Bool ?? true
        self.liveTranslateDebounceMs = defaults.object(forKey: Keys.debounceMs) as? Int ?? 260
        self.showJapaneseReading = defaults.object(forKey: Keys.showJapaneseReading) as? Bool ?? true
        self.fuzzyPinyinEnabled = defaults.object(forKey: Keys.fuzzyPinyin) as? Bool ?? false
        self.smartPunctuationEnabled = defaults.object(forKey: Keys.smartPunctuation) as? Bool ?? true
        self.inputMemoryEnabled = defaults.object(forKey: Keys.inputMemory) as? Bool ?? true
        self.perAppMemoryEnabled = defaults.object(forKey: Keys.perAppMemory) as? Bool ?? true
        self.showJapaneseNuanceHint = defaults.object(forKey: Keys.showJapaneseNuance) as? Bool ?? true
        if let data = defaults.data(forKey: Keys.appProfiles),
           let decoded = try? JSONDecoder().decode([String: AppInputProfile].self, from: data) {
            self.appProfiles = decoded
        } else {
            self.appProfiles = [:]
        }
        self.geminiModel = defaults.string(forKey: Keys.geminiModel) ?? "gemini-3.5-flash-lite"
        self.openAIBaseURL = defaults.string(forKey: Keys.openAIBaseURL) ?? "https://api.openai.com/v1"
        self.openAIModel = defaults.string(forKey: Keys.openAIModel) ?? "gpt-4.1-mini"
        self.deepLUseProEndpoint = defaults.object(forKey: Keys.deepLUsePro) as? Bool ?? false

        if useKeychain {
            self.geminiAPIKey = KeychainHelper.load(key: Keys.geminiKeychainKey)
            self.openAIAPIKey = KeychainHelper.load(key: Keys.openAIKeychainKey)
            self.deepLAPIKey = KeychainHelper.load(key: Keys.deepLKeychainKey)
        } else {
            self.geminiAPIKey = ""
            self.openAIAPIKey = ""
            self.deepLAPIKey = ""
        }

        if let data = defaults.data(forKey: Keys.glossary),
           let decoded = try? JSONDecoder().decode([GlossaryEntry].self, from: data) {
            self.glossary = decoded
        } else {
            self.glossary = [
                GlossaryEntry(sourceTerm: "需求评审", englishTarget: "PRD review", japaneseTarget: "仕様レビュー"),
                GlossaryEntry(sourceTerm: "上线", englishTarget: "launch", japaneseTarget: "リリース")
            ]
        }

        if let data = defaults.data(forKey: Keys.history),
           let decoded = try? JSONDecoder().decode([HistoryRecord].self, from: data) {
            self.history = decoded
        } else {
            self.history = []
        }
    }

    public var snapshot: TransKeyConfiguration {
        TransKeyConfiguration(
            defaultTargetLanguage: defaultTargetLanguage,
            defaultTone: defaultTone,
            preferredEngine: preferredEngine,
            autoLiveTranslate: autoLiveTranslate,
            liveTranslateDebounceMs: liveTranslateDebounceMs,
            showJapaneseReading: showJapaneseReading,
            fuzzyPinyinEnabled: fuzzyPinyinEnabled,
            smartPunctuationEnabled: smartPunctuationEnabled,
            inputMemoryEnabled: inputMemoryEnabled,
            perAppMemoryEnabled: perAppMemoryEnabled,
            showJapaneseNuanceHint: showJapaneseNuanceHint,
            geminiAPIKey: geminiAPIKey,
            geminiModel: geminiModel,
            openAIBaseURL: openAIBaseURL,
            openAIModel: openAIModel,
            openAIAPIKey: openAIAPIKey,
            deepLAPIKey: deepLAPIKey,
            deepLUseProEndpoint: deepLUseProEndpoint,
            glossary: glossary
        )
    }

    public func appendHistory(_ record: HistoryRecord) {
        // Deduplicate consecutive identical translations
        if let first = history.first,
           first.sourceText == record.sourceText,
           first.translatedText == record.translatedText,
           first.targetLanguage == record.targetLanguage {
            return
        }
        history.insert(record, at: 0)
        if history.count > 100 {
            history.removeLast(history.count - 100)
        }
    }

    public func clearHistory() {
        history.removeAll()
    }

    public func applyPreset(_ preset: OpenAIProviderPreset) {
        openAIBaseURL = preset.baseURL
        openAIModel = preset.defaultModel
    }

    // MARK: - Per-App Input Profiles

    public func profile(forBundleID bundleID: String) -> AppInputProfile? {
        guard perAppMemoryEnabled, !bundleID.isEmpty else { return nil }
        return appProfiles[bundleID]
    }

    public func saveProfile(
        forBundleID bundleID: String,
        appName: String,
        targetLanguage: TargetLanguage,
        typingMode: TypingMode,
        tone: TranslationTone
    ) {
        guard perAppMemoryEnabled, !bundleID.isEmpty else { return }
        // Don't record TransKey's own Preferences window as an external app profile
        guard !bundleID.hasPrefix("com.transkey.inputmethod") else { return }
        appProfiles[bundleID] = AppInputProfile(
            bundleIdentifier: bundleID,
            appName: appName.isEmpty ? bundleID : appName,
            targetLanguage: targetLanguage,
            typingMode: typingMode,
            tone: tone,
            updatedAt: Date()
        )
    }

    public func removeProfile(forBundleID bundleID: String) {
        appProfiles.removeValue(forKey: bundleID)
    }

    public func clearAppProfiles() {
        appProfiles.removeAll()
    }
}
