import AppKit
import Carbon
@preconcurrency import InputMethodKit
import TransKeyCore

/// Bridges non-Sendable Objective-C IMK callbacks safely across `MainActor.assumeIsolated`
/// (InputMethodKit always delivers IMKInputController events on the main thread).
private struct MainThreadBox<T>: @unchecked Sendable {
    let value: T
}

/// Native macOS InputMethodKit controller bridging keystrokes & active client apps to `TransKeySessionEngine`.
@objc(TransKeyInputController)
final class TransKeyInputController: IMKInputController, @unchecked Sendable {
    private static let enModeID = "com.transkey.inputmethod.TransKey.en"
    private static let jaModeID = "com.transkey.inputmethod.TransKey.ja"

    private let engine: TransKeySessionEngine
    private weak var activeClient: (any IMKTextInput)?
    private var currentAppBundleID: String = ""
    private var currentAppName: String = ""

    /// Tracks tap-Shift gesture (pressing & releasing Shift alone toggles Pinyin <-> Direct mode).
    private var shiftPressedAlone: Bool = false

    override init!(server: IMKServer!, delegate: Any!, client inputClient: Any!) {
        let sessionEngine = MainActor.assumeIsolated {
            TransKeySessionEngine()
        }
        self.engine = sessionEngine
        super.init(server: server, delegate: delegate, client: inputClient)

        let boxedClient = MainThreadBox(value: inputClient as? any IMKTextInput)
        MainActor.assumeIsolated {
            self.activeClient = boxedClient.value
            self.wireCallbacks()
        }
    }

    @MainActor
    private func resolvedClient() -> (any IMKTextInput)? {
        if let activeClient { return activeClient }
        return self.client()
    }

    @MainActor
    private func wireCallbacks() {
        engine.onAsyncAction = { [weak self] action in
            guard let self else { return }
            self.apply(action: action, to: self.resolvedClient())
        }
    }

    // MARK: - IMK Lifecycle

    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        let boxedSender = MainThreadBox(value: sender as? any IMKTextInput)
        MainActor.assumeIsolated {
            self.activeClient = boxedSender.value
            self.restorePerAppProfile(for: boxedSender.value)
            CandidatePanelController.shared.bind(
                hud: engine.hud,
                onSelectPinyin: { [weak self] idx in
                    guard let self else { return }
                    let action = self.engine.selectPinyinCandidate(at: idx)
                    self.apply(action: action, to: self.resolvedClient())
                },
                onPrevPinyinPage: { [weak self] in
                    guard let self else { return }
                    self.engine.previousPinyinPage()
                    self.updateUI(for: self.resolvedClient())
                },
                onNextPinyinPage: { [weak self] in
                    guard let self else { return }
                    self.engine.nextPinyinPage()
                    self.updateUI(for: self.resolvedClient())
                },
                onSelectTranslation: { [weak self] idx in
                    guard let self else { return }
                    let action = self.engine.commitTranslationCandidate(at: idx)
                    self.apply(action: action, to: self.resolvedClient())
                },
                onCycleTranslation: { [weak self] delta in
                    guard let self else { return }
                    self.engine.cycleTranslationCandidate(delta: delta)
                    self.updateUI(for: self.resolvedClient())
                },
                onRetryTranslation: { [weak self] in
                    guard let self else { return }
                    self.engine.retryTranslation()
                    self.updateUI(for: self.resolvedClient())
                },
                onToggleLanguage: { [weak self] in
                    guard let self else { return }
                    self.engine.setTargetLanguage(self.engine.currentTargetLanguage.toggled)
                    self.persistCurrentAppProfile()
                    self.updateUI(for: self.resolvedClient())
                },
                onCycleTone: { [weak self] in
                    guard let self else { return }
                    self.engine.setTone(self.engine.currentTone.next)
                    self.persistCurrentAppProfile()
                    self.updateUI(for: self.resolvedClient())
                },
                onToggleTypingMode: { [weak self] in
                    guard let self else { return }
                    self.engine.toggleTypingMode()
                    self.persistCurrentAppProfile()
                    self.updateUI(for: self.resolvedClient())
                },
                onOpenSettings: { tab in
                    SettingsWindowController.shared.showWindow(initialTab: tab)
                }
            )
            if engine.isComposing {
                updateUI(for: self.activeClient)
            }
        }
    }

    override func deactivateServer(_ sender: Any!) {
        let boxedSender = MainThreadBox(value: sender as? any IMKTextInput)
        MainActor.assumeIsolated {
            let textClient = boxedSender.value ?? self.activeClient
            if let remaining = engine.commitExternalAndReset(), !remaining.isEmpty {
                insertFinalText(remaining, into: textClient)
            }
            CandidatePanelController.shared.hide()
        }
        super.deactivateServer(sender)
    }

    override func commitComposition(_ sender: Any!) {
        let boxedSender = MainThreadBox(value: sender as? any IMKTextInput)
        MainActor.assumeIsolated {
            let textClient = boxedSender.value ?? self.activeClient
            if let remaining = engine.commitExternalAndReset(), !remaining.isEmpty {
                insertFinalText(remaining, into: textClient)
            }
            CandidatePanelController.shared.hide()
        }
    }

    override func setValue(_ value: Any!, forTag tag: Int, client sender: Any!) {
        super.setValue(value, forTag: tag, client: sender)
        guard let modeString = value as? String else { return }
        let boxedSender = MainThreadBox(value: sender as? any IMKTextInput)
        MainActor.assumeIsolated {
            self.activeClient = boxedSender.value
            if modeString == Self.enModeID {
                engine.setTargetLanguage(.english)
            } else if modeString == Self.jaModeID {
                engine.setTargetLanguage(.japanese)
            }
            if engine.isComposing {
                updateUI(for: self.activeClient)
            }
        }
    }

    // MARK: - Key Event Handling

    override func recognizedEvents(_ sender: Any!) -> Int {
        let mask: NSEvent.EventTypeMask = [.keyDown, .flagsChanged]
        return Int(mask.rawValue)
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event else { return false }
        let boxedEvent = MainThreadBox(value: event)
        let boxedSender = MainThreadBox(value: sender as? any IMKTextInput)

        return MainActor.assumeIsolated {
            let ev = boxedEvent.value
            let textClient = boxedSender.value ?? self.activeClient
            self.activeClient = textClient

            // Handle tap-Shift (press and release Shift alone to toggle Pinyin <-> Direct mode)
            if ev.type == .flagsChanged {
                let flags = ev.modifierFlags.intersection(.deviceIndependentFlagsMask)
                let isShiftKey = (ev.keyCode == 56 || ev.keyCode == 60)
                if isShiftKey {
                    if flags == .shift {
                        shiftPressedAlone = true
                    } else if flags.isEmpty && shiftPressedAlone {
                        shiftPressedAlone = false
                        engine.toggleTypingMode()
                        persistCurrentAppProfile()
                        if engine.isComposing {
                            updateUI(for: textClient)
                        } else {
                            showModeToast(for: textClient)
                        }
                        return true
                    } else {
                        shiftPressedAlone = false
                    }
                } else {
                    shiftPressedAlone = false
                }
                return false
            }

            guard ev.type == .keyDown else { return false }
            shiftPressedAlone = false

            let prevLang = engine.currentTargetLanguage
            let prevMode = engine.currentTypingMode
            let prevTone = engine.currentTone
            let wasComposing = engine.isComposing

            let sessionEvent = convert(ev)
            let action = engine.handleKeyEvent(sessionEvent)
            apply(action: action, to: textClient)

            let modeOrLangChanged = (engine.currentTargetLanguage != prevLang)
                || (engine.currentTypingMode != prevMode)
                || (engine.currentTone != prevTone)
            if modeOrLangChanged {
                persistCurrentAppProfile()
                if !wasComposing && !engine.isComposing {
                    showModeToast(for: textClient)
                }
            }
            return action != .passThrough
        }
    }

    // MARK: - Native Input Method Menu

    override func menu() -> NSMenu! {
        MainActor.assumeIsolated {
            MainThreadBox(value: buildMenu())
        }.value
    }

    @MainActor
    private func buildMenu() -> NSMenu {
        let menu = NSMenu(title: "TransKey 译键")

        let header = NSMenuItem(title: "TransKey 译键 · 快速翻译输入法", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        // Target Language
        let enItem = NSMenuItem(
            title: "翻译为英语 (English)",
            action: #selector(selectEnglishMode),
            keyEquivalent: ""
        )
        enItem.target = self
        enItem.state = engine.currentTargetLanguage == .english ? .on : .off
        menu.addItem(enItem)

        let jaItem = NSMenuItem(
            title: "翻译为日语 (日本語)",
            action: #selector(selectJapaneseMode),
            keyEquivalent: ""
        )
        jaItem.target = self
        jaItem.state = engine.currentTargetLanguage == .japanese ? .on : .off
        menu.addItem(jaItem)

        menu.addItem(.separator())

        // Typing Mode
        let pinyinItem = NSMenuItem(
            title: "中文拼音输入模式",
            action: #selector(selectPinyinMode),
            keyEquivalent: ""
        )
        pinyinItem.target = self
        pinyinItem.state = engine.currentTypingMode == .chinesePinyin ? .on : .off
        menu.addItem(pinyinItem)

        let directItem = NSMenuItem(
            title: "直接输入翻译模式 (EN→JA 等)",
            action: #selector(selectDirectMode),
            keyEquivalent: ""
        )
        directItem.target = self
        directItem.state = engine.currentTypingMode == .directTranslate ? .on : .off
        menu.addItem(directItem)

        let pauseItem = NSMenuItem(
            title: "暂停翻译 (原文直出)",
            action: #selector(selectPassthroughMode),
            keyEquivalent: ""
        )
        pauseItem.target = self
        pauseItem.state = engine.currentTypingMode == .passthrough ? .on : .off
        menu.addItem(pauseItem)

        menu.addItem(.separator())

        // Tone submenu
        let toneMenu = NSMenu(title: "翻译语气")
        for tone in TranslationTone.allCases {
            let item = NSMenuItem(
                title: tone.displayName,
                action: #selector(selectToneFromMenu(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = tone.rawValue
            item.state = engine.currentTone == tone ? .on : .off
            toneMenu.addItem(item)
        }
        let toneRoot = NSMenuItem(title: "翻译语气 (\(engine.currentTone.shortLabel))", action: nil, keyEquivalent: "")
        toneRoot.submenu = toneMenu
        menu.addItem(toneRoot)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: "偏好设置与实时体验...",
            action: #selector(openPreferences),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        return menu
    }

    @objc private func selectEnglishMode() {
        MainActor.assumeIsolated {
            engine.setTargetLanguage(.english)
            SettingsStore.shared.defaultTargetLanguage = .english
            persistCurrentAppProfile()
            if !engine.isComposing { showModeToast(for: resolvedClient()) }
        }
    }

    @objc private func selectJapaneseMode() {
        MainActor.assumeIsolated {
            engine.setTargetLanguage(.japanese)
            SettingsStore.shared.defaultTargetLanguage = .japanese
            persistCurrentAppProfile()
            if !engine.isComposing { showModeToast(for: resolvedClient()) }
        }
    }

    @objc private func selectPinyinMode() {
        MainActor.assumeIsolated {
            engine.setTypingMode(.chinesePinyin)
            persistCurrentAppProfile()
            if !engine.isComposing { showModeToast(for: resolvedClient()) }
        }
    }

    @objc private func selectDirectMode() {
        MainActor.assumeIsolated {
            engine.setTypingMode(.directTranslate)
            persistCurrentAppProfile()
            if !engine.isComposing { showModeToast(for: resolvedClient()) }
        }
    }

    @objc private func selectPassthroughMode() {
        MainActor.assumeIsolated {
            engine.setTypingMode(.passthrough)
            persistCurrentAppProfile()
            if !engine.isComposing { showModeToast(for: resolvedClient()) }
        }
    }

    @objc private func selectToneFromMenu(_ sender: NSMenuItem) {
        let raw = MainThreadBox(value: sender).value.representedObject as? String
        guard let raw, let tone = TranslationTone(rawValue: raw) else { return }
        MainActor.assumeIsolated {
            engine.setTone(tone)
            SettingsStore.shared.defaultTone = tone
            persistCurrentAppProfile()
        }
    }

    // MARK: - Per-App Memory & Mode Toast

    @MainActor
    private func restorePerAppProfile(for client: (any IMKTextInput)?) {
        let bundleID = client?.bundleIdentifier() ?? ""
        currentAppBundleID = bundleID
        if !bundleID.isEmpty,
           let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
           let name = app.localizedName {
            currentAppName = name
        } else {
            currentAppName = bundleID
        }

        if let saved = SettingsStore.shared.profile(forBundleID: bundleID) {
            engine.applyProfile(
                targetLanguage: saved.targetLanguage,
                typingMode: saved.typingMode,
                tone: saved.tone
            )
        }
    }

    @MainActor
    private func persistCurrentAppProfile() {
        guard !currentAppBundleID.isEmpty else { return }
        SettingsStore.shared.saveProfile(
            forBundleID: currentAppBundleID,
            appName: currentAppName,
            targetLanguage: engine.currentTargetLanguage,
            typingMode: engine.currentTypingMode,
            tone: engine.currentTone
        )
    }

    @MainActor
    private func showModeToast(for client: (any IMKTextInput)?) {
        let anchor = resolveCaretRect(from: client)
        ModeToastPanelController.shared.show(
            typingMode: engine.currentTypingMode,
            targetLanguage: engine.currentTargetLanguage,
            tone: engine.currentTone,
            near: anchor
        )
    }

    @objc private func openPreferences() {
        MainActor.assumeIsolated {
            SettingsWindowController.shared.showWindow()
        }
    }

    // MARK: - Applying Actions to IMKTextInput & HUD

    @MainActor
    private func apply(action: SessionAction, to client: (any IMKTextInput)?) {
        switch action {
        case .passThrough:
            break

        case .updateUI:
            updateUI(for: client)

        case .commit(let text, let record):
            insertFinalText(text, into: client)
            CandidatePanelController.shared.hide()
            if let record {
                SettingsStore.shared.appendHistory(record)
            }

        case .cancel:
            clearMarkedText(in: client)
            CandidatePanelController.shared.hide()
        }
    }

    @MainActor
    private func updateUI(for client: (any IMKTextInput)?) {
        let marked = engine.markedText
        if let client {
            let attr = NSAttributedString(
                string: marked,
                attributes: [
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                    .markedClauseSegment: 0
                ]
            )
            let range = NSRange(location: marked.utf16.count, length: 0)
            let replaceRange = NSRange(location: NSNotFound, length: NSNotFound)
            client.setMarkedText(attr, selectionRange: range, replacementRange: replaceRange)
        }

        if engine.isComposing {
            let caretRect = resolveCaretRect(from: client)
            CandidatePanelController.shared.show(near: caretRect)
        } else {
            CandidatePanelController.shared.hide()
        }
    }

    @MainActor
    private func insertFinalText(_ text: String, into client: (any IMKTextInput)?) {
        guard let client else { return }
        let replaceRange = NSRange(location: NSNotFound, length: NSNotFound)
        client.insertText(text, replacementRange: replaceRange)
    }

    @MainActor
    private func clearMarkedText(in client: (any IMKTextInput)?) {
        guard let client else { return }
        let replaceRange = NSRange(location: NSNotFound, length: NSNotFound)
        client.setMarkedText("", selectionRange: NSRange(location: 0, length: 0), replacementRange: replaceRange)
    }

    @MainActor
    private func resolveCaretRect(from client: (any IMKTextInput)?) -> NSRect {
        let screens = NSScreen.screens.map { ScreenBounds(frame: $0.frame, visibleFrame: $0.visibleFrame) }
        let endIdx = max(0, engine.markedText.utf16.count - 1)
        var lineRect: NSRect?

        if let client {
            // 1. Query attributes(forCharacterIndex:lineHeightRectangle:) first (reliable in AppKit & Electron)
            var attrStart = NSRect.zero
            _ = client.attributes(forCharacterIndex: 0, lineHeightRectangle: &attrStart)
            if CaretLayoutCalculator.isValidScreenRect(attrStart, screens: screens) {
                lineRect = attrStart
            }

            // 2. Fallback to firstRect(forCharacterRange:actualRange:)
            if lineRect == nil {
                var actual = NSRange(location: 0, length: 0)
                let first = client.firstRect(forCharacterRange: NSRange(location: 0, length: 0), actualRange: &actual)
                if CaretLayoutCalculator.isValidScreenRect(first, screens: screens) {
                    lineRect = first
                }
            }

            // 3. Retry at end of marked text (some WebView/Chromium editors report only end-of-composition)
            if lineRect == nil && endIdx > 0 {
                var attrEnd = NSRect.zero
                _ = client.attributes(forCharacterIndex: endIdx, lineHeightRectangle: &attrEnd)
                if CaretLayoutCalculator.isValidScreenRect(attrEnd, screens: screens) {
                    lineRect = attrEnd
                }
            }
            if lineRect == nil && endIdx > 0 {
                var actual = NSRange(location: 0, length: 0)
                let firstEnd = client.firstRect(forCharacterRange: NSRange(location: endIdx, length: 0), actualRange: &actual)
                if CaretLayoutCalculator.isValidScreenRect(firstEnd, screens: screens) {
                    lineRect = firstEnd
                }
            }
        }

        // 4. Bulletproof fallback if host app returns degenerate (0,0) coordinates: anchor cleanly near mouse cursor
        let rawResolved = lineRect ?? {
            let mouse = NSEvent.mouseLocation
            return NSRect(x: mouse.x, y: mouse.y - 26, width: 4, height: 22)
        }()

        return CaretLayoutCalculator.normalizedCaretRect(rawResolved, minLineHeight: 22)
    }

    private func convert(_ event: NSEvent) -> SessionKeyEvent {
        var mods: SessionKeyEvent.Modifiers = []
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.shift)   { mods.insert(.shift) }
        if flags.contains(.control) { mods.insert(.control) }
        if flags.contains(.option)  { mods.insert(.option) }
        if flags.contains(.command) { mods.insert(.command) }

        return SessionKeyEvent(
            keyCode: event.keyCode,
            characters: event.characters ?? "",
            charactersIgnoringModifiers: event.charactersIgnoringModifiers ?? "",
            modifiers: mods
        )
    }
}
