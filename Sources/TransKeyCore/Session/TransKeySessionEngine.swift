import Foundation
import Observation

/// Lightweight, platform-agnostic key event representation for deterministic unit testing and IMK bridging.
public struct SessionKeyEvent: Sendable, Equatable {
    public struct Modifiers: OptionSet, Sendable, Equatable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }

        public static let shift   = Modifiers(rawValue: 1 << 0)
        public static let control = Modifiers(rawValue: 1 << 1)
        public static let option  = Modifiers(rawValue: 1 << 2)
        public static let command = Modifiers(rawValue: 1 << 3)
    }

    public let keyCode: UInt16
    public let characters: String
    public let charactersIgnoringModifiers: String
    public let modifiers: Modifiers

    public init(
        keyCode: UInt16,
        characters: String = "",
        charactersIgnoringModifiers: String? = nil,
        modifiers: Modifiers = []
    ) {
        self.keyCode = keyCode
        self.characters = characters
        self.charactersIgnoringModifiers = charactersIgnoringModifiers ?? characters
        self.modifiers = modifiers
    }
}

/// Standard macOS virtual key codes used by the IME state machine.
public enum MacKeyCode {
    public static let returnKey: UInt16 = 36
    public static let keypadEnter: UInt16 = 76
    public static let tab: UInt16 = 48
    public static let space: UInt16 = 49
    public static let backspace: UInt16 = 51
    public static let escape: UInt16 = 53
    public static let leftArrow: UInt16 = 123
    public static let rightArrow: UInt16 = 124
    public static let downArrow: UInt16 = 125
    public static let upArrow: UInt16 = 126
    public static let minus: UInt16 = 27
    public static let equal: UInt16 = 24
    public static let leftBracket: UInt16 = 33
    public static let rightBracket: UInt16 = 30
    public static let rKey: UInt16 = 15
}

/// Live translation state rendered in the floating HUD.
public enum TranslationHUDState: Equatable, Sendable {
    case idle
    case translating
    case ready(TranslationResult)
    case error(String)
}

/// Actions emitted by `TransKeySessionEngine` back to `IMKInputController` (or a test harness).
public enum SessionAction: Equatable, Sendable {
    /// Pass event untouched to the host application.
    case passThrough
    /// Consume event; update inline marked text and refresh HUD.
    case updateUI
    /// Commit final text into the host application and clear/hide HUD.
    case commit(text: String, historyRecord: HistoryRecord?)
    /// Cancel composition and dismiss HUD.
    case cancel
}

/// Observable snapshot of the floating HUD view model.
@MainActor
@Observable
public final class HUDViewModel {
    public var isVisible: Bool = false
    public var typingMode: TypingMode = .chinesePinyin
    public var targetLanguage: TargetLanguage = .english
    public var tone: TranslationTone = .natural

    public var composedText: String = ""
    public var formattedPinyin: String = ""
    public var pinyinPageCandidates: [PinyinCandidate] = []
    public var selectedPinyinIndex: Int = 0
    public var pinyinPage: Int = 0
    public var pinyinTotalPages: Int = 0

    public var translationState: TranslationHUDState = .idle
    /// Most recent successful translation kept visible (dimmed) while a newer translation is in-flight
    /// so the HUD never flickers or bounces vertically on every keystroke.
    public var lastCompletedResult: TranslationResult? = nil
    public var isRefreshing: Bool = false
    public var selectedTranslationIndex: Int = 0
    public var isPendingCommit: Bool = false
    public var isInlineEnglishActive: Bool = false

    public var effectiveSourcePreview: String {
        if let active = pinyinPageCandidates[safe: selectedPinyinIndex] {
            return composedText + active.text
        }
        return composedText + formattedPinyin.replacingOccurrences(of: "'", with: "")
    }

    public init() {}
}

/// Pure, testable IME session controller coordinating built-in Pinyin composition,
/// direct text buffering, debounced live translation, tone/language toggling, and commits.
@MainActor
public final class TransKeySessionEngine {
    public let hud: HUDViewModel
    public var onAsyncAction: ((SessionAction) -> Void)?

    private let pinyinEngine: PinyinEngine
    private let translator: any TranslationServiceProtocol
    private let configProvider: @MainActor () -> TransKeyConfiguration

    private var composedText: String = ""
    /// Tracks each Chinese segment accepted during the current sentence so that upon commit
    /// we learn both individual selections, bigram transitions, and newly stitched compound phrases
    /// — while cleanly discarding any segment the user backspaced away!
    private struct AcceptedSegment {
        let startOffset: Int
        let length: Int
        let pinyin: String
        let text: String

        var endOffset: Int { startOffset + length }
    }
    private var acceptedSegments: [AcceptedSegment] = []

    private var rawPinyin: String = ""
    /// True after the user types an uppercase English letter (e.g. `R` in `React`, `M` in `MacBook`)
    /// so lowercase continuation letters append directly as English until `Space` returns to Pinyin.
    private var inlineEnglishActive: Bool = false
    private var pinyinQuery: PinyinQueryResult = .empty
    private var pinyinPage: Int = 0
    private var selectedPinyinIndex: Int = 0
    private let pageSize = 7

    private var typingMode: TypingMode = .chinesePinyin
    private var targetLanguage: TargetLanguage
    private var tone: TranslationTone

    private var translationState: TranslationHUDState = .idle
    private var lastCompletedResult: TranslationResult? = nil
    private var selectedTranslationIndex: Int = 0
    private var lastTranslatedSource: String = ""
    private var lastTranslatedTarget: TargetLanguage?
    private var lastTranslatedTone: TranslationTone?

    private var translationTask: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var commitOnTranslationReady: Bool = false

    public init(
        hud: HUDViewModel = HUDViewModel(),
        pinyinEngine: PinyinEngine = PinyinEngine(),
        translator: any TranslationServiceProtocol = TranslationRouter.shared,
        configProvider: @escaping @MainActor () -> TransKeyConfiguration = { SettingsStore.shared.snapshot }
    ) {
        self.hud = hud
        self.pinyinEngine = pinyinEngine
        self.translator = translator
        self.configProvider = configProvider

        let initialConfig = configProvider()
        self.targetLanguage = initialConfig.defaultTargetLanguage
        self.tone = initialConfig.defaultTone
        syncHUD()
    }

    public var isComposing: Bool {
        !composedText.isEmpty || !rawPinyin.isEmpty
    }

    public var markedText: String {
        guard isComposing else { return "" }
        if !rawPinyin.isEmpty {
            let preview = currentSelectedPinyinCandidate?.text ?? rawPinyin
            return composedText + preview
        }
        return composedText
    }

    public var currentTargetLanguage: TargetLanguage { targetLanguage }
    public var currentTone: TranslationTone { tone }
    public var currentTypingMode: TypingMode { typingMode }

    public func setTargetLanguage(_ language: TargetLanguage) {
        guard targetLanguage != language else { return }
        targetLanguage = language
        if isComposing {
            scheduleTranslation(immediate: true)
        }
        syncHUD()
    }

    public func setTone(_ newTone: TranslationTone) {
        guard tone != newTone else { return }
        tone = newTone
        if isComposing {
            scheduleTranslation(immediate: true)
        }
        syncHUD()
    }

    public func setTypingMode(_ mode: TypingMode) {
        if mode == .passthrough && isComposing {
            resetBuffer()
        }
        typingMode = mode
        syncHUD()
    }

    public func toggleTypingMode() {
        // If user had raw pinyin, flush top candidate into composedText before switching to direct mode
        if typingMode == .chinesePinyin && !rawPinyin.isEmpty {
            flushTopPinyinCandidate()
        }
        inlineEnglishActive = false
        typingMode = typingMode.nextActive
        if isComposing {
            scheduleTranslation(immediate: false)
        }
        syncHUD()
    }

    /// Restores a saved per-app profile (when idle) without interrupting an active composition.
    public func applyProfile(targetLanguage newLang: TargetLanguage, typingMode newMode: TypingMode, tone newTone: TranslationTone) {
        guard !isComposing else { return }
        self.targetLanguage = newLang
        self.typingMode = newMode
        self.tone = newTone
        syncHUD()
    }

    /// Retries translation immediately (triggered by `⌘R` or clicking the HUD error strip).
    public func retryTranslation() {
        guard isComposing else { return }
        lastTranslatedSource = ""
        scheduleTranslation(immediate: true)
        syncHUD()
    }

    /// Forces all pending composition to clear (e.g. when client deactivates or user clicks another window).
    /// Commits the user's original source text rather than an unexpected partial translation.
    public func commitExternalAndReset() -> String? {
        guard isComposing else { return nil }
        let fallbackText = effectiveSourceText
        resetBuffer()
        syncHUD()
        return fallbackText
    }

    public func reset() {
        resetBuffer()
        syncHUD()
    }

    /// Click handler from HUD UI to pick a Pinyin candidate directly.
    public func selectPinyinCandidate(at pageIndex: Int) -> SessionAction {
        let globalIndex = pinyinPage * pageSize + pageIndex
        guard let candidate = pinyinQuery.candidates[safe: globalIndex] else {
            return .updateUI
        }
        acceptPinyinCandidate(candidate)
        scheduleTranslation(immediate: false)
        syncHUD()
        return .updateUI
    }

    public func previousPinyinPage() {
        guard !rawPinyin.isEmpty, pinyinPage > 0 else { return }
        pinyinPage -= 1
        selectedPinyinIndex = 0
        syncHUD()
    }

    public func nextPinyinPage() {
        guard !rawPinyin.isEmpty else { return }
        let totalPages = max(1, (pinyinQuery.candidates.count + pageSize - 1) / pageSize)
        guard pinyinPage + 1 < totalPages else { return }
        pinyinPage += 1
        selectedPinyinIndex = 0
        syncHUD()
    }

    public func cycleTranslationCandidate(delta: Int) {
        guard case .ready(let res) = translationState, res.candidates.count > 1 else { return }
        selectedTranslationIndex = (selectedTranslationIndex + delta + res.candidates.count) % res.candidates.count
        syncHUD()
    }

    /// Click handler from HUD UI to commit a specific translation candidate directly.
    public func commitTranslationCandidate(at index: Int) -> SessionAction {
        guard case .ready(let res) = translationState,
              let candidate = res.candidates[safe: index] else {
            return .updateUI
        }
        learnCurrentSessionMemory()
        let record = makeHistoryRecord(from: res, chosen: candidate)
        resetBuffer()
        syncHUD()
        return .commit(text: candidate.text, historyRecord: record)
    }

    // MARK: - Main Keystroke Handler

    public func handleKeyEvent(_ event: SessionKeyEvent) -> SessionAction {
        if typingMode == .passthrough {
            return .passThrough
        }

        let mods = event.modifiers

        // 1. Handle Command shortcuts carefully
        if mods.contains(.command) {
            if isComposing {
                // Cmd+1 / Cmd+2 / Cmd+3 -> directly commit translation candidate #1..#3
                if let digit = Int(event.charactersIgnoringModifiers), (1...3).contains(digit) {
                    if case .ready(let res) = translationState,
                       let chosen = res.candidates[safe: digit - 1] {
                        learnCurrentSessionMemory()
                        let record = makeHistoryRecord(from: res, chosen: chosen)
                        resetBuffer()
                        syncHUD()
                        return .commit(text: chosen.text, historyRecord: record)
                    }
                }
                // Cmd+R -> retry failed or stale translation immediately
                if event.keyCode == MacKeyCode.rKey || event.charactersIgnoringModifiers.lowercased() == "r" {
                    retryTranslation()
                    return .updateUI
                }
                // Cmd+Return -> commit translation (or wait for in-flight translation)
                if event.keyCode == MacKeyCode.returnKey || event.keyCode == MacKeyCode.keypadEnter {
                    return handleReturnKey(commitOriginal: false)
                }
            }
            // Never interfere with app shortcuts like Cmd+C, Cmd+V, Cmd+S, Cmd+Tab
            return .passThrough
        }

        // Control shortcuts (except Ctrl+Space which toggles Pinyin <-> Direct mode)
        if mods.contains(.control) {
            if event.keyCode == MacKeyCode.space {
                toggleTypingMode()
                return .updateUI
            }
            return .passThrough
        }

        // Option+Space toggles Pinyin <-> Direct mode cleanly
        if mods.contains(.option) && event.keyCode == MacKeyCode.space {
            toggleTypingMode()
            return .updateUI
        }

        // 2. When composing, handle navigation, commit, toggle, and editing keys
        if isComposing {
            switch event.keyCode {
            case MacKeyCode.escape:
                resetBuffer()
                syncHUD()
                return .cancel

            case MacKeyCode.tab:
                if mods.contains(.shift) {
                    // Shift+Tab -> cycle tone (Natural -> Formal/Keigo -> Casual -> Concise)
                    tone = tone.next
                } else {
                    // Tab -> instant toggle EN <-> JA!
                    targetLanguage = targetLanguage.toggled
                }
                selectedTranslationIndex = 0
                scheduleTranslation(immediate: true)
                syncHUD()
                return .updateUI

            case MacKeyCode.returnKey, MacKeyCode.keypadEnter:
                // Shift+Return -> commit raw original source text (escape hatch)
                return handleReturnKey(commitOriginal: mods.contains(.shift))

            case MacKeyCode.backspace:
                handleBackspace()
                syncHUD()
                return isComposing ? .updateUI : .cancel

            case MacKeyCode.upArrow:
                if case .ready(let res) = translationState, res.candidates.count > 1 {
                    selectedTranslationIndex = (selectedTranslationIndex - 1 + res.candidates.count) % res.candidates.count
                    syncHUD()
                    return .updateUI
                }
                return .updateUI

            case MacKeyCode.downArrow:
                if case .ready(let res) = translationState, res.candidates.count > 1 {
                    selectedTranslationIndex = (selectedTranslationIndex + 1) % res.candidates.count
                    syncHUD()
                    return .updateUI
                }
                return .updateUI

            case MacKeyCode.leftArrow:
                if !rawPinyin.isEmpty {
                    movePinyinSelection(delta: -1)
                    syncHUD()
                    return .updateUI
                }
                return .updateUI

            case MacKeyCode.rightArrow:
                if !rawPinyin.isEmpty {
                    movePinyinSelection(delta: 1)
                    syncHUD()
                    return .updateUI
                }
                return .updateUI

            case MacKeyCode.space:
                if typingMode == .chinesePinyin && !rawPinyin.isEmpty {
                    if let candidate = currentSelectedPinyinCandidate {
                        acceptPinyinCandidate(candidate)
                    } else {
                        composedText += rawPinyin
                        clearPinyinState()
                    }
                    inlineEnglishActive = false
                    scheduleTranslation(immediate: false)
                    syncHUD()
                    return .updateUI
                } else {
                    // Exiting inline English word (e.g. `React` + Space -> resume Chinese Pinyin seamlessly!)
                    inlineEnglishActive = false
                    composedText.append(" ")
                    scheduleTranslation(immediate: false)
                    syncHUD()
                    return .updateUI
                }

            case MacKeyCode.minus where !rawPinyin.isEmpty,
                 MacKeyCode.leftBracket where !rawPinyin.isEmpty:
                previousPinyinPage()
                return .updateUI

            case MacKeyCode.equal where !rawPinyin.isEmpty,
                 MacKeyCode.rightBracket where !rawPinyin.isEmpty:
                nextPinyinPage()
                return .updateUI

            default:
                break
            }
        }

        // 3. Printable character handling
        guard !event.characters.isEmpty else {
            return .passThrough
        }

        // Ignore non-printable control characters
        guard let scalar = event.characters.unicodeScalars.first, scalar.value >= 0x20 else {
            return .passThrough
        }

        let ch = event.characters

        switch typingMode {
        case .chinesePinyin:
            return handleChinesePinyinCharacter(ch, modifiers: mods)
        case .directTranslate:
            return handleDirectCharacter(ch)
        case .passthrough:
            return .passThrough
        }
    }

    // MARK: - Character Modes

    private func handleChinesePinyinCharacter(_ ch: String, modifiers: SessionKeyEvent.Modifiers) -> SessionAction {
        // Digit 1..7 selects Pinyin candidate when rawPinyin is active
        if !rawPinyin.isEmpty, let digit = Int(ch), (1...pageSize).contains(digit) {
            let globalIndex = pinyinPage * pageSize + (digit - 1)
            if let candidate = pinyinQuery.candidates[safe: globalIndex] {
                acceptPinyinCandidate(candidate)
                scheduleTranslation(immediate: false)
                syncHUD()
                return .updateUI
            }
        }

        if ch.count == 1, let c = ch.first {
            // Inline English continuation: after an uppercase letter (e.g. `R` in `React`, `M` in `MacBook`),
            // keep appending ASCII letters/digits/symbols directly as English until Space!
            if inlineEnglishActive && rawPinyin.isEmpty {
                if c.isASCII && (c.isLetter || c.isNumber || c == "." || c == "_" || c == "-" || c == "/" || c == "+") {
                    composedText.append(c)
                    scheduleTranslation(immediate: false)
                    syncHUD()
                    return .updateUI
                } else {
                    inlineEnglishActive = false
                }
            }

            // Lowercase a-z or apostrophe builds Pinyin buffer
            if (c >= "a" && c <= "z") || (c == "'" && !rawPinyin.isEmpty) {
                rawPinyin.append(c)
                refreshPinyinQuery()
                scheduleTranslation(immediate: false)
                syncHUD()
                return .updateUI
            }

            // Uppercase letter: flush pinyin & enter inline English mode (supports `这个React组件`, `API`, `MacBook`!)
            if c >= "A" && c <= "Z" {
                if !rawPinyin.isEmpty {
                    flushTopPinyinCandidate()
                }
                composedText.append(c)
                inlineEnglishActive = true
                scheduleTranslation(immediate: false)
                syncHUD()
                return .updateUI
            }
        }

        // If already composing, digits or punctuation append into the sentence buffer
        if isComposing {
            if !rawPinyin.isEmpty {
                flushTopPinyinCandidate()
            }
            inlineEnglishActive = false
            let mapped = mapPunctuationIfNeeded(ch)
            composedText.append(mapped)
            scheduleTranslation(immediate: false)
            syncHUD()
            return .updateUI
        }

        // Not composing and user typed punctuation or digit (e.g. `,`, `.`, `1`): pass through cleanly!
        return .passThrough
    }

    private func handleDirectCharacter(_ ch: String) -> SessionAction {
        // Only start a direct-translation session on letters or digits (not stray spaces)
        if !isComposing {
            guard let first = ch.first, first.isLetter || first.isNumber else {
                return .passThrough
            }
        }
        composedText.append(ch)
        scheduleTranslation(immediate: false)
        syncHUD()
        return .updateUI
    }

    // MARK: - Return / Backspace / Pinyin Selection

    private func handleReturnKey(commitOriginal: Bool) -> SessionAction {
        let source = effectiveSourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else {
            resetBuffer()
            syncHUD()
            return .cancel
        }

        // Shift+Return commits original source text untranslated
        if commitOriginal {
            learnCurrentSessionMemory()
            resetBuffer()
            syncHUD()
            return .commit(text: source, historyRecord: nil)
        }

        // If we already have a fresh translation matching the exact current source/target/tone, commit instantly!
        if case .ready(let result) = translationState,
           lastTranslatedSource == source,
           lastTranslatedTarget == targetLanguage,
           lastTranslatedTone == tone,
           let candidate = result.candidates[safe: selectedTranslationIndex] {
            learnCurrentSessionMemory()
            let record = makeHistoryRecord(from: result, chosen: candidate)
            resetBuffer()
            syncHUD()
            return .commit(text: candidate.text, historyRecord: record)
        }

        // Otherwise, fire immediate translation and commit automatically as soon as it resolves!
        if !rawPinyin.isEmpty {
            flushTopPinyinCandidate()
        }
        commitOnTranslationReady = true
        scheduleTranslation(immediate: true)
        syncHUD()
        return .updateUI
    }

    private func handleBackspace() {
        commitOnTranslationReady = false
        if !rawPinyin.isEmpty {
            rawPinyin.removeLast()
            if rawPinyin.isEmpty {
                clearPinyinState()
            } else {
                refreshPinyinQuery()
            }
        } else if !composedText.isEmpty {
            composedText.removeLast()
            let newCount = composedText.count
            // Exact character-span alignment: only remove segments whose span exceeds the new composedText length.
            // Earlier valid segments remain 100% intact for compound/bigram learning!
            while let last = acceptedSegments.last, last.endOffset > newCount {
                acceptedSegments.removeLast()
            }
            if let lastChar = composedText.last {
                inlineEnglishActive = inlineEnglishActive && lastChar.isASCII && lastChar.isLetter
            } else {
                inlineEnglishActive = false
            }
        }

        if isComposing {
            scheduleTranslation(immediate: false)
        } else {
            resetBuffer()
        }
    }

    private func movePinyinSelection(delta: Int) {
        let total = pinyinQuery.candidates.count
        guard total > 0 else { return }
        let currentGlobal = pinyinPage * pageSize + selectedPinyinIndex
        let nextGlobal = max(0, min(total - 1, currentGlobal + delta))
        pinyinPage = nextGlobal / pageSize
        selectedPinyinIndex = nextGlobal % pageSize
        scheduleTranslation(immediate: false)
    }

    private var currentSelectedPinyinCandidate: PinyinCandidate? {
        let globalIndex = pinyinPage * pageSize + selectedPinyinIndex
        return pinyinQuery.candidates[safe: globalIndex]
    }

    private func acceptPinyinCandidate(_ candidate: PinyinCandidate) {
        let startOffset = composedText.count
        composedText += candidate.text
        if !candidate.isRawLatin {
            acceptedSegments.append(
                AcceptedSegment(
                    startOffset: startOffset,
                    length: candidate.text.count,
                    pinyin: candidate.matchedPinyin,
                    text: candidate.text
                )
            )
        }
        let remaining = pinyinEngine.remainingRawInput(afterConsuming: candidate.consumedSyllableCount, from: pinyinQuery)
        if remaining.isEmpty {
            clearPinyinState()
        } else {
            rawPinyin = remaining
            refreshPinyinQuery()
        }
    }

    private func flushTopPinyinCandidate() {
        let startOffset = composedText.count
        if let top = currentSelectedPinyinCandidate {
            composedText += top.text
            if !top.isRawLatin {
                acceptedSegments.append(
                    AcceptedSegment(
                        startOffset: startOffset,
                        length: top.text.count,
                        pinyin: top.matchedPinyin,
                        text: top.text
                    )
                )
            }
        } else {
            composedText += rawPinyin
        }
        clearPinyinState()
    }

    private func refreshPinyinQuery() {
        let cfg = configProvider()
        pinyinQuery = pinyinEngine.query(
            rawPinyin,
            fuzzy: cfg.fuzzyPinyinEnabled,
            contextText: composedText.isEmpty ? nil : composedText,
            useMemory: cfg.inputMemoryEnabled
        )
        pinyinPage = 0
        selectedPinyinIndex = 0
    }

    /// Commits learned preferences to `PinyinLexicon` once the user actually confirms their input:
    /// 1. Individual word/character selections + bigram context transitions
    /// 2. Newly stitched compound phrases (2–6 syllables combined across consecutive segments, e.g. `yi`+`jian` -> `译键`)
    private func learnCurrentSessionMemory() {
        guard configProvider().inputMemoryEnabled else { return }

        var segments = acceptedSegments
        if !rawPinyin.isEmpty, let activePy = currentSelectedPinyinCandidate, !activePy.isRawLatin {
            segments.append(
                AcceptedSegment(
                    startOffset: composedText.count,
                    length: activePy.text.count,
                    pinyin: activePy.matchedPinyin,
                    text: activePy.text
                )
            )
        }
        guard !segments.isEmpty else { return }

        // 1. Record each confirmed segment with its preceding segment as bigram context
        var runningContext = ""
        for seg in segments {
            pinyinEngine.recordPhrase(
                pinyin: seg.pinyin,
                text: seg.text,
                previousContext: runningContext.isEmpty ? nil : runningContext
            )
            runningContext += seg.text
        }

        // 2. Learn compound phrases from adjacent pure-Hanzi segments (2..6 characters total)
        // e.g. picking `凯` (`kai`) + `文` (`wen`) automatically learns `kai wen` -> `凯文`!
        guard segments.count >= 2 else { return }
        for i in 0..<(segments.count - 1) {
            var mergedText = segments[i].text
            var mergedPinyin = [segments[i].pinyin]
            guard PinyinLexicon.isPureHanzi(mergedText) else { continue }

            for j in (i + 1)..<segments.count {
                let next = segments[j]
                guard PinyinLexicon.isPureHanzi(next.text) else { break }
                mergedText += next.text
                mergedPinyin.append(next.pinyin)
                let charLen = mergedText.count
                guard charLen <= 6 else { break }
                if charLen >= 2 {
                    let combinedPinyin = mergedPinyin.joined(separator: " ")
                    let prevCtx = i > 0 ? segments[i - 1].text : nil
                    pinyinEngine.recordPhrase(
                        pinyin: combinedPinyin,
                        text: mergedText,
                        previousContext: prevCtx
                    )
                }
            }
        }
    }

    private func clearPinyinState() {
        rawPinyin = ""
        pinyinQuery = .empty
        pinyinPage = 0
        selectedPinyinIndex = 0
    }

    private func mapPunctuationIfNeeded(_ ch: String) -> String {
        guard configProvider().smartPunctuationEnabled else { return ch }
        switch ch {
        case ",": return "，"
        case ".": return "。"
        case "?": return "？"
        case "!": return "！"
        case ":": return "："
        case ";": return "；"
        case "(": return "（"
        case ")": return "）"
        default: return ch
        }
    }

    // MARK: - Async Debounced Live Translation

    private var effectiveSourceText: String {
        if !rawPinyin.isEmpty {
            return composedText + (currentSelectedPinyinCandidate?.text ?? rawPinyin)
        }
        return composedText
    }

    private func scheduleTranslation(immediate: Bool) {
        let config = configProvider()
        let source = effectiveSourceText.trimmingCharacters(in: .whitespacesAndNewlines)

        translationTask?.cancel()
        generation &+= 1
        let capturedGen = generation

        guard !source.isEmpty else {
            translationState = .idle
            return
        }

        if !immediate && !config.autoLiveTranslate {
            translationState = .idle
            return
        }

        // Skip redundant request if source/target/tone unchanged and already ready
        if case .ready = translationState,
           lastTranslatedSource == source,
           lastTranslatedTarget == targetLanguage,
           lastTranslatedTone == tone {
            return
        }

        let target = targetLanguage
        let currentTone = tone
        // Smart tail-aware debounce: when the user is mid-syllable (`mingt`), wait a bit longer
        // to avoid firing wasted API calls on broken partial characters.
        let baseDebounce = max(80, config.liveTranslateDebounceMs)
        let smartDebounce = (!rawPinyin.isEmpty && pinyinQuery.hasIncompleteTail && !pinyinQuery.hasUnparseableRemainder)
            ? max(baseDebounce + 180, 440)
            : baseDebounce
        let debounceMs = immediate ? 0 : smartDebounce
        let service = translator

        translationState = .translating
        syncHUD()

        translationTask = Task { [weak self] in
            if debounceMs > 0 {
                try? await Task.sleep(for: .milliseconds(debounceMs))
            }
            guard !Task.isCancelled else { return }

            do {
                let result = try await service.translate(
                    text: source,
                    target: target,
                    tone: currentTone,
                    configuration: config
                )
                guard !Task.isCancelled else { return }
                self?.handleTranslationSuccess(result, generation: capturedGen)
            } catch TranslationEngineError.cancelled {
                return
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.handleTranslationFailure(error.localizedDescription, generation: capturedGen, fallbackSource: source)
            }
        }
    }

    private func handleTranslationSuccess(_ result: TranslationResult, generation capturedGen: UInt64) {
        guard capturedGen == generation else { return }
        lastTranslatedSource = result.sourceText
        lastTranslatedTarget = result.targetLanguage
        lastTranslatedTone = result.tone
        lastCompletedResult = result
        translationState = .ready(result)
        selectedTranslationIndex = 0

        if commitOnTranslationReady, let chosen = result.candidates.first {
            learnCurrentSessionMemory()
            let record = makeHistoryRecord(from: result, chosen: chosen)
            resetBuffer()
            syncHUD()
            onAsyncAction?(.commit(text: chosen.text, historyRecord: record))
            return
        }

        syncHUD()
        onAsyncAction?(.updateUI)
    }

    private func handleTranslationFailure(_ message: String, generation capturedGen: UInt64, fallbackSource: String) {
        guard capturedGen == generation else { return }
        translationState = .error(message)

        if commitOnTranslationReady {
            learnCurrentSessionMemory()
            // If user hit Return and translation failed, commit original text rather than losing their input!
            resetBuffer()
            syncHUD()
            onAsyncAction?(.commit(text: fallbackSource, historyRecord: nil))
            return
        }

        syncHUD()
        onAsyncAction?(.updateUI)
    }

    private func makeHistoryRecord(from result: TranslationResult, chosen: TranslationCandidate) -> HistoryRecord {
        HistoryRecord(
            sourceText: result.sourceText,
            translatedText: chosen.text,
            reading: chosen.reading,
            targetLanguage: result.targetLanguage,
            tone: result.tone,
            engineUsed: result.engineUsed
        )
    }

    private func resetBuffer() {
        translationTask?.cancel()
        translationTask = nil
        generation &+= 1
        composedText = ""
        acceptedSegments.removeAll()
        inlineEnglishActive = false
        clearPinyinState()
        translationState = .idle
        lastCompletedResult = nil
        selectedTranslationIndex = 0
        lastTranslatedSource = ""
        lastTranslatedTarget = nil
        lastTranslatedTone = nil
        commitOnTranslationReady = false
    }

    private func syncHUD() {
        hud.isVisible = isComposing
        hud.typingMode = typingMode
        hud.targetLanguage = targetLanguage
        hud.tone = tone
        hud.composedText = composedText
        hud.formattedPinyin = pinyinQuery.formattedPinyin

        let total = pinyinQuery.candidates.count
        let totalPages = total == 0 ? 0 : (total + pageSize - 1) / pageSize
        let start = pinyinPage * pageSize
        let end = min(total, start + pageSize)
        if start < end {
            hud.pinyinPageCandidates = Array(pinyinQuery.candidates[start..<end])
        } else {
            hud.pinyinPageCandidates = []
        }
        hud.selectedPinyinIndex = selectedPinyinIndex
        hud.pinyinPage = pinyinPage
        hud.pinyinTotalPages = totalPages

        hud.translationState = translationState
        hud.lastCompletedResult = lastCompletedResult
        if case .translating = translationState {
            hud.isRefreshing = true
        } else {
            hud.isRefreshing = false
        }
        hud.selectedTranslationIndex = selectedTranslationIndex
        hud.isPendingCommit = commitOnTranslationReady
        hud.isInlineEnglishActive = inlineEnglishActive
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
