import Foundation
import Testing
@testable import TransKeyCore

private struct StubBackend: TranslationBackend {
    let kind: TranslationEngineKind
    let handler: @Sendable (TranslationRequest) async throws -> [TranslationCandidate]

    func translate(_ request: TranslationRequest) async throws -> [TranslationCandidate] {
        try await handler(request)
    }
}

@Suite("Translation Engines & Router Tests")
struct TranslationEngineTests {
    @Test("Language detector identifies Chinese, mixed Chinese+English, English, and Japanese")
    func languageDetection() {
        #expect(LanguageDetector.detect("明天下午开会") == .chineseSimplified)
        #expect(LanguageDetector.detect("这个 API 的 latency 太高了") == .chineseSimplified)
        #expect(LanguageDetector.detect("Please review this pull request") == .english)
        #expect(LanguageDetector.detect("明日の会議について確認したいです") == .japanese)
    }

    @Test("Glossary processor protects and restores terms for NMT engines")
    func glossaryProtectionAndRestoration() {
        let glossary = [
            GlossaryEntry(sourceTerm: "需求评审", englishTarget: "PRD review", japaneseTarget: "仕様レビュー"),
            GlossaryEntry(sourceTerm: "上线", englishTarget: "launch", japaneseTarget: "リリース")
        ]
        let prepared = GlossaryProcessor.protectTerms(in: "明天做需求评审然后上线", glossary: glossary, target: .english)
        #expect(!prepared.processedText.contains("需求评审"))
        #expect(!prepared.processedText.contains("上线"))

        let simulatedNMT = "Tomorrow do \(prepared.replacements[0].placeholder) then \(prepared.replacements[1].placeholder)"
        let restored = GlossaryProcessor.restoreTerms(in: simulatedNMT, replacements: prepared.replacements)
        #expect(restored == "Tomorrow do PRD review then launch")
    }

    @Test("Google Translate parser extracts translation and Japanese romaji reading")
    func googleResponseParsing() throws {
        let json = """
        [
          [
            ["明日の午後3時に会議があります", "明天下午三点开会", null, null, 10],
            [null, null, "Ashita no gogo 3-ji ni kaigi ga arimasu"]
          ],
          null,
          "zh-CN"
        ]
        """
        let candidates = try GoogleTranslateEngine.parseResponse(
            data: Data(json.utf8),
            replacements: [],
            targetLanguage: .japanese,
            showReading: true
        )
        #expect(candidates.count == 1)
        #expect(candidates[0].text == "明日の午後3時に会議があります")
        #expect(candidates[0].reading == "Ashita no gogo 3-ji ni kaigi ga arimasu")
    }

    @Test("OpenAI parser extracts multi-candidate JSON even when wrapped in markdown fences")
    func openAIResponseParsing() throws {
        let payload = """
        {
          "choices": [
            {
              "message": {
                "content": "```json\\n{\\"candidates\\":[{\\"text\\":\\"Let's meet tomorrow at 3 PM.\\",\\"reading\\":\\"\\",\\"style\\":\\"自然\\"},{\\"text\\":\\"Meeting tomorrow at 3 PM.\\",\\"reading\\":\\"\\",\\"style\\":\\"简洁\\"}]}\\n```"
              }
            }
          ]
        }
        """
        let candidates = try OpenAICompatibleEngine.parseOpenAIResponse(
            data: Data(payload.utf8),
            targetLanguage: .english,
            showReading: true,
            defaultStyle: "自然"
        )
        #expect(candidates.count == 2)
        #expect(candidates[0].text == "Let's meet tomorrow at 3 PM.")
        #expect(candidates[1].styleLabel == "简洁")
    }

    @Test("DeepL parser decodes translation and restores glossary placeholders")
    func deepLResponseParsing() throws {
        let json = """
        {"translations":[{"detected_source_language":"ZH","text":"明日はTKTERM0Xを予定しています。"}]}
        """
        let candidates = try DeepLEngine.parseResponse(
            data: Data(json.utf8),
            replacements: [("TKTERM0X", "仕様レビュー")],
            targetLanguage: .japanese,
            showReading: true
        )
        #expect(candidates.first?.text == "明日は仕様レビューを予定しています。")
        #expect(candidates.first?.reading != nil)
    }

    @Test("Router caches identical queries and falls back cleanly when primary backend fails")
    func routerFallbackAndCache() async throws {
        actor CallCounter {
            var googleCalls = 0
            func inc() { googleCalls += 1 }
        }
        let counter = CallCounter()

        let failingApple = StubBackend(kind: .appleTranslation) { _ in
            throw TranslationEngineError.languagePackNotInstalled(source: "zh-Hans", target: "en-US")
        }
        let workingGoogle = StubBackend(kind: .googleFast) { req in
            await counter.inc()
            return [TranslationCandidate(text: "Hello, \(req.targetLanguage.shortBadge)")]
        }

        let router = TranslationRouter(
            cache: TranslationCache(),
            backends: [
                .appleTranslation: failingApple,
                .googleFast: workingGoogle
            ]
        )

        let cfg = TransKeyConfiguration(preferredEngine: .appleTranslation)

        let first = try await router.translate(text: "你好", target: .english, tone: .natural, configuration: cfg)
        #expect(first.engineUsed == .googleFast)
        #expect(first.fromCache == false)
        #expect(first.fallbackNotice != nil)
        #expect(first.candidates.first?.text == "Hello, EN")

        // Second identical call should hit LRU cache with 0 backend invocations
        let second = try await router.translate(text: "你好", target: .english, tone: .natural, configuration: cfg)
        #expect(second.fromCache == true)
        #expect(await counter.googleCalls == 1)
    }

    @Test("Gemini native Interactions API request sets privacy store=false, Api-Revision, and thinking_level")
    func geminiRequestPayload() throws {
        let cfg = TransKeyConfiguration(geminiAPIKey: "AIzaTestKey", geminiModel: "gemini-3.5-flash-lite")
        let req = TranslationRequest(
            text: "明天下午开会",
            sourceLanguage: .chineseSimplified,
            targetLanguage: .japanese,
            tone: .formal,
            configuration: cfg
        )
        let urlRequest = try GeminiEngine.buildURLRequest(
            url: URL(string: "https://generativelanguage.googleapis.com/v1/interactions")!,
            apiKey: "AIzaTestKey",
            model: "gemini-3.5-flash-lite",
            request: req
        )

        #expect(urlRequest.value(forHTTPHeaderField: "x-goog-api-key") == "AIzaTestKey")
        #expect(urlRequest.value(forHTTPHeaderField: "Api-Revision") == "2026-05-20")

        let json = try JSONSerialization.jsonObject(with: try #require(urlRequest.httpBody)) as? [String: Any]
        #expect(json?["model"] as? String == "gemini-3.5-flash-lite")
        #expect(json?["store"] as? Bool == false)
        let genCfg = json?["generation_config"] as? [String: Any]
        #expect(genCfg?["thinking_level"] as? String == "minimal")
        #expect(genCfg?["temperature"] == nil)

        let respFmt = json?["response_format"] as? [String: Any]
        #expect(respFmt?["type"] as? String == "text")
        #expect(respFmt?["mime_type"] as? String == "application/json")
        #expect(respFmt?["schema"] != nil)

        // Verify array-wrapped Google RPC error extraction
        let arrayErr = Data("""
        [{"error":{"code":400,"message":"API key not valid. Please pass a valid API key."}}]
        """.utf8)
        #expect(GeminiEngine.extractAPIErrorMessage(from: arrayErr) == "API key not valid. Please pass a valid API key.")
    }

    @Test("Gemini Interactions API parser extracts multi-candidate translations from model_output steps")
    func geminiResponseParsing() throws {
        let json = """
        {
          "id": "int_123",
          "status": "completed",
          "steps": [
            {"type": "thought", "signature": "sig"},
            {
              "type": "model_output",
              "content": [
                {
                  "type": "text",
                  "text": "{\\"candidates\\":[{\\"text\\":\\"明日の午後3時に会議を予定しております。\\",\\"reading\\":\\"あしたの ごご3じに かいぎを よていしております。\\",\\"style\\":\\"敬语\\",\\"nuance\\":\\"敬语正式：预约明天下午3点会议\\"},{\\"text\\":\\"明日の午後3時に会議があります。\\",\\"reading\\":\\"あしたの ごご3じに かいぎが あります。\\",\\"style\\":\\"自然\\",\\"nuance\\":\\"日常礼貌：明天下午3点有会\\"}]}"
                }
              ]
            }
          ]
        }
        """
        let candidates = try GeminiEngine.parseInteractionsResponse(
            data: Data(json.utf8),
            targetLanguage: .japanese,
            showReading: true,
            showNuance: true,
            defaultStyle: "敬语"
        )
        #expect(candidates.count == 2)
        #expect(candidates[0].text == "明日の午後3時に会議を予定しております。")
        #expect(candidates[0].reading == "あしたの ごご3じに かいぎを よていしております。")
        #expect(candidates[0].styleLabel == "敬语")
        #expect(candidates[0].nuanceNote == "敬语正式：预约明天下午3点会议")
        #expect(candidates[1].styleLabel == "自然")

        let hiddenNuance = try GeminiEngine.parseInteractionsResponse(
            data: Data(json.utf8),
            targetLanguage: .japanese,
            showReading: true,
            showNuance: false,
            defaultStyle: "敬语"
        )
        #expect(hiddenNuance[0].nuanceNote == nil)
    }

    @MainActor
    @Test("Backup store exports and merges user memory, glossary, and per-app profiles cleanly")
    func backupExportAndImportRoundTrip() throws {
        let srcLex = PinyinLexicon(userDictURL: nil, persistToDisk: false)
        srcLex.addCustomWord(pinyin: "yi jian", text: "译键", isPinned: true)

        let glossary = [
            GlossaryEntry(sourceTerm: "上线", englishTarget: "launch", japaneseTarget: "リリース")
        ]
        let profiles: [String: AppInputProfile] = [
            "com.tinyspeck.slackmacgap": AppInputProfile(
                bundleIdentifier: "com.tinyspeck.slackmacgap",
                appName: "Slack",
                targetLanguage: .english,
                typingMode: .chinesePinyin,
                tone: .casual
            )
        ]

        let jsonData = try TransKeyBackupStore.exportJSON(
            lexicon: srcLex,
            glossary: glossary,
            appProfiles: profiles
        )
        let decoded = try TransKeyBackupStore.decodeJSON(jsonData)

        let dstLex = PinyinLexicon(userDictURL: nil, persistToDisk: false)
        let suiteName = "tk.test.backup.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let dstSettings = SettingsStore(defaults: defaults, useKeychain: false)

        let summary = TransKeyBackupStore.importArchive(decoded, into: dstLex, settings: dstSettings)
        #expect(summary.importedMemoryEntries == 1)
        #expect(summary.importedGlossaryEntries == 1)
        #expect(summary.importedAppProfiles == 1)
        #expect(dstLex.allMemoryEntries().first?.text == "译键")
        #expect(dstLex.allMemoryEntries().first?.isPinned == true)
        #expect(dstSettings.profile(forBundleID: "com.tinyspeck.slackmacgap")?.targetLanguage == .english)
    }

    @Test("Router prioritizes Gemini automatically when Gemini API Key is configured")
    func routerPrioritizesGeminiInAutoMode() async throws {
        let geminiStub = StubBackend(kind: .gemini) { _ in
            [TranslationCandidate(text: "Meeting tomorrow at 3 PM.", styleLabel: "自然")]
        }
        let googleStub = StubBackend(kind: .googleFast) { _ in
            [TranslationCandidate(text: "Fallback Google")]
        }

        let router = TranslationRouter(
            cache: TranslationCache(),
            backends: [
                .gemini: geminiStub,
                .googleFast: googleStub
            ]
        )
        let cfg = TransKeyConfiguration(preferredEngine: .auto, geminiAPIKey: "AIzaConfiguredKey")
        let result = try await router.translate(text: "明天下午三点开会", target: .english, tone: .natural, configuration: cfg)
        #expect(result.engineUsed == .gemini)
        #expect(result.candidates.first?.text == "Meeting tomorrow at 3 PM.")
    }
}
