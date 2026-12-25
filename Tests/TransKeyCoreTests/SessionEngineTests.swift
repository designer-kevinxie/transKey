import Foundation
import Testing
@testable import TransKeyCore

private final class MockTranslator: TranslationServiceProtocol, @unchecked Sendable {
    func translate(
        text: String,
        target: TargetLanguage,
        tone: TranslationTone,
        configuration: TransKeyConfiguration
    ) async throws -> TranslationResult {
        let translated: String
        let reading: String?
        switch (target, tone) {
        case (.english, .formal):
            translated = "[Formal EN] \(text)"
            reading = nil
        case (.english, _):
            translated = "[EN] \(text)"
            reading = nil
        case (.japanese, .formal):
            translated = "[敬語 JA] \(text)"
            reading = "keigo reading"
        case (.japanese, _):
            translated = "[JA] \(text)"
            reading = "ja reading"
        }

        return TranslationResult(
            sourceText: text,
            detectedSource: LanguageDetector.detect(text),
            targetLanguage: target,
            tone: tone,
            candidates: [
                TranslationCandidate(text: translated, reading: reading, styleLabel: tone.shortLabel),
                TranslationCandidate(text: translated + " (Alt)", reading: reading, styleLabel: "备选")
            ],
            engineUsed: .googleFast,
            latencyMs: 12
        )
    }
}

@MainActor
@Suite("TransKey Session State Machine Tests")
struct SessionEngineTests {
    private func makeSession() -> TransKeySessionEngine {
        let config = TransKeyConfiguration(
            defaultTargetLanguage: .english,
            defaultTone: .natural,
            autoLiveTranslate: true,
            liveTranslateDebounceMs: 80
        )
        return TransKeySessionEngine(
            pinyinEngine: PinyinEngine(),
            translator: MockTranslator(),
            configProvider: { config }
        )
    }

    private func typeASCII(_ text: String, into session: TransKeySessionEngine) {
        for ch in text {
            let action = session.handleKeyEvent(SessionKeyEvent(keyCode: 0, characters: String(ch)))
            #expect(action == .updateUI)
        }
    }

    @Test("Typing Pinyin previews Hanzi, live-translates, and commits translation on Return")
    func pinyinToEnglishCommitFlow() async throws {
        let session = makeSession()
        typeASCII("nihao", into: session)

        #expect(session.isComposing)
        #expect(session.markedText == "你好")

        // Wait briefly for 80ms debounced mock translation
        try await Task.sleep(for: .milliseconds(160))

        guard case .ready(let res) = session.hud.translationState else {
            Issue.record("Expected ready translation state, got \(session.hud.translationState)")
            return
        }
        #expect(res.candidates.first?.text == "[EN] 你好")

        let commitAction = session.handleKeyEvent(SessionKeyEvent(keyCode: MacKeyCode.returnKey))
        if case .commit(let committed, let history) = commitAction {
            #expect(committed == "[EN] 你好")
            #expect(history?.sourceText == "你好")
            #expect(history?.targetLanguage == .english)
        } else {
            Issue.record("Expected commit action, got \(commitAction)")
        }
        #expect(!session.isComposing)
    }

    @Test("Tab toggles EN <-> JA and Shift+Tab cycles tone immediately")
    func tabTogglesLanguageAndTone() async throws {
        let session = makeSession()
        typeASCII("nihao", into: session)

        // Press Tab -> switch to Japanese immediately
        let tabAction = session.handleKeyEvent(SessionKeyEvent(keyCode: MacKeyCode.tab))
        #expect(tabAction == .updateUI)
        #expect(session.currentTargetLanguage == .japanese)

        try await Task.sleep(for: .milliseconds(80))
        if case .ready(let res) = session.hud.translationState {
            #expect(res.candidates.first?.text == "[JA] 你好")
            #expect(res.candidates.first?.reading == "ja reading")
        } else {
            Issue.record("Expected JA translation ready")
        }

        // Press Shift+Tab -> switch tone to Formal/Keigo
        let shiftTab = session.handleKeyEvent(SessionKeyEvent(keyCode: MacKeyCode.tab, modifiers: [.shift]))
        #expect(shiftTab == .updateUI)
        #expect(session.currentTone == .formal)

        try await Task.sleep(for: .milliseconds(80))
        if case .ready(let res) = session.hud.translationState {
            #expect(res.candidates.first?.text == "[敬語 JA] 你好")
        } else {
            Issue.record("Expected Formal JA translation ready")
        }
    }

    @Test("Shift+Return commits original Chinese text untranslated")
    func shiftReturnCommitsOriginal() {
        let session = makeSession()
        typeASCII("nihao", into: session)

        let action = session.handleKeyEvent(SessionKeyEvent(keyCode: MacKeyCode.returnKey, modifiers: [.shift]))
        #expect(action == .commit(text: "你好", historyRecord: nil))
        #expect(!session.isComposing)
    }

    @Test("Cmd+2 directly commits the second translation candidate")
    func cmdDigitCommitsAlternativeCandidate() async throws {
        let session = makeSession()
        typeASCII("nihao", into: session)
        try await Task.sleep(for: .milliseconds(160))

        let action = session.handleKeyEvent(
            SessionKeyEvent(keyCode: 19, characters: "2", charactersIgnoringModifiers: "2", modifiers: [.command])
        )
        if case .commit(let text, _) = action {
            #expect(text == "[EN] 你好 (Alt)")
        } else {
            Issue.record("Expected commit of 2nd candidate, got \(action)")
        }
    }

    @Test("Pressing Return before debounce finishes awaits translation and emits async commit")
    func fastReturnAwaitsAsyncCommit() async throws {
        let session = makeSession()
        var asyncCommitted: String?
        session.onAsyncAction = { action in
            if case .commit(let text, _) = action {
                asyncCommitted = text
            }
        }

        typeASCII("nihao", into: session)
        // Hit Return immediately before 80ms debounce fires
        let syncAction = session.handleKeyEvent(SessionKeyEvent(keyCode: MacKeyCode.returnKey))
        #expect(syncAction == .updateUI)

        try await Task.sleep(for: .milliseconds(100))
        #expect(asyncCommitted == "[EN] 你好")
        #expect(!session.isComposing)
    }

    @Test("Direct mode translates English sentences into Japanese cleanly")
    func directModeEnglishToJapanese() async throws {
        let session = makeSession()
        session.setTargetLanguage(.japanese)
        session.setTypingMode(.directTranslate)

        typeASCII("hello", into: session)
        _ = session.handleKeyEvent(SessionKeyEvent(keyCode: MacKeyCode.space, characters: " "))
        typeASCII("world", into: session)

        #expect(session.markedText == "hello world")
        try await Task.sleep(for: .milliseconds(160))

        let action = session.handleKeyEvent(SessionKeyEvent(keyCode: MacKeyCode.returnKey))
        if case .commit(let text, _) = action {
            #expect(text == "[JA] hello world")
        } else {
            Issue.record("Expected JA commit, got \(action)")
        }
    }

    @Test("Stitching single characters and committing automatically learns compound phrase and ignores backspaced typos")
    func sessionLearnsCompoundPhraseAndIgnoresBackspacedTypos() {
        let lex = PinyinLexicon(userDictURL: nil, persistToDisk: false)
        lex.loadFromTSV("""
        kai\t开\t180000
        kai\t凯\t60000
        wen\t问\t160000
        wen\t文\t120000
        kai wen\t开问\t150000
        """)
        let config = TransKeyConfiguration(autoLiveTranslate: false, inputMemoryEnabled: true)
        let session = TransKeySessionEngine(
            pinyinEngine: PinyinEngine(lexicon: lex),
            translator: MockTranslator(),
            configProvider: { config }
        )

        // 1. Type `kai`, accidentally pick #1 (`开`), backspace it away (must NOT pollute memory!), then pick #2 (`凯`)
        typeASCII("kai", into: session)
        _ = session.handleKeyEvent(SessionKeyEvent(keyCode: MacKeyCode.space, characters: " "))
        #expect(session.markedText == "开")
        _ = session.handleKeyEvent(SessionKeyEvent(keyCode: MacKeyCode.backspace))
        #expect(!session.isComposing)

        // Now type `kai` -> select #2 (`凯`), then `wen` -> select #2 (`文`), then Shift+Return to commit!
        typeASCII("kai", into: session)
        _ = session.handleKeyEvent(SessionKeyEvent(keyCode: 19, characters: "2"))
        #expect(session.markedText == "凯")

        typeASCII("wen", into: session)
        _ = session.handleKeyEvent(SessionKeyEvent(keyCode: 19, characters: "2"))
        #expect(session.markedText == "凯文")

        let commit = session.handleKeyEvent(SessionKeyEvent(keyCode: MacKeyCode.returnKey, modifiers: [.shift]))
        #expect(commit == .commit(text: "凯文", historyRecord: nil))

        // Next time user types `kaiwen` directly, `凯文` is ALREADY #1!
        typeASCII("kaiwen", into: session)
        #expect(session.markedText == "凯文")
        #expect(session.hud.pinyinPageCandidates.first?.text == "凯文")

        // Verify backspaced typo `开` was NOT learned
        let learnedTexts = lex.allMemoryEntries().map(\.text)
        #expect(learnedTexts.contains("凯文"))
        #expect(!learnedTexts.contains("开"))
    }

    @Test("App Command shortcuts pass through untouched")
    func commandShortcutsPassThrough() {
        let session = makeSession()
        let cmdC = session.handleKeyEvent(
            SessionKeyEvent(keyCode: 8, characters: "c", charactersIgnoringModifiers: "c", modifiers: [.command])
        )
        #expect(cmdC == .passThrough)
    }
}
