import AppKit
import SwiftUI
import TransKeyCore

private final class NonActivatingToastPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Sleek 0.8s non-activating floating micro-pill shown near the cursor when the user switches
/// typing mode (tap-Shift / ⌥Space) or target language while idle.
@MainActor
final class ModeToastPanelController {
    static let shared = ModeToastPanelController()

    private var panel: NonActivatingToastPanel
    private var dismissWorkItem: DispatchWorkItem?

    private init() {
        panel = NonActivatingToastPanel(
            contentRect: NSRect(x: 0, y: 0, width: 170, height: 34),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    }

    func show(
        typingMode: TypingMode,
        targetLanguage: TargetLanguage,
        tone: TranslationTone,
        near anchorRect: NSRect?
    ) {
        dismissWorkItem?.cancel()

        let title: String
        let detail: String
        switch typingMode {
        case .chinesePinyin:
            title = "拼音 → \(targetLanguage.flag) \(targetLanguage.shortBadge)"
            detail = tone.shortLabel
        case .directTranslate:
            title = "直输 → \(targetLanguage.flag) \(targetLanguage.shortBadge)"
            detail = tone.shortLabel
        case .passthrough:
            title = "暂停翻译"
            detail = "原文直出"
        }

        let toastView = HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary)
            Text("· \(detail)")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            ZStack {
                VisualEffectBackdrop(material: .popover)
                Color(nsColor: .windowBackgroundColor).opacity(0.90)
            }
        )
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.8), lineWidth: 0.75)
        )

        let hosting = NSHostingView(rootView: toastView)
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        let width = max(130, ceil(size.width) + 4)
        let height = max(32, ceil(size.height) + 2)

        panel.contentView = hosting

        let screens = NSScreen.screens.map { ScreenBounds(frame: $0.frame, visibleFrame: $0.visibleFrame) }
        let caret = anchorRect ?? {
            let mouse = NSEvent.mouseLocation
            return NSRect(x: mouse.x, y: mouse.y - 24, width: 4, height: 22)
        }()
        let frame = CaretLayoutCalculator.computePanelFrame(
            caretRect: caret,
            panelSize: CGSize(width: width, height: height),
            screens: screens,
            clearance: 8,
            margin: 12
        )

        panel.alphaValue = 1.0
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                self.panel.animator().alphaValue = 0.0
            }, completionHandler: {
                Task { @MainActor in
                    if self.panel.alphaValue <= 0.01 {
                        self.panel.orderOut(nil)
                        self.panel.alphaValue = 1.0
                    }
                }
            })
        }
        dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.78, execute: work)
    }

    func hideImmediately() {
        dismissWorkItem?.cancel()
        panel.orderOut(nil)
        panel.alphaValue = 1.0
    }
}
