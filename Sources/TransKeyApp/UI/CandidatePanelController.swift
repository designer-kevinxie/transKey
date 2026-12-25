import AppKit
import SwiftUI
import TransKeyCore

/// Non-activating borderless NSPanel that floats effortlessly over full-screen apps
/// without ever stealing keyboard focus from the active editor/browser/chat window.
private final class NonActivatingHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class CandidatePanelController {
    static let shared = CandidatePanelController()

    private var panel: NonActivatingHUDPanel
    private var hostingView: NSHostingView<AnyView>?
    private var lastAnchorRect: NSRect = .zero

    private init() {
        panel = NonActivatingHUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 140),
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
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .none
    }

    func bind(
        hud: HUDViewModel,
        onSelectPinyin: @escaping (Int) -> Void,
        onSelectTranslation: @escaping (Int) -> Void,
        onToggleLanguage: @escaping () -> Void,
        onCycleTone: @escaping () -> Void,
        onToggleTypingMode: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        let rootView = CandidateHUDView(
            hud: hud,
            onSelectPinyin: onSelectPinyin,
            onSelectTranslation: onSelectTranslation,
            onToggleLanguage: onToggleLanguage,
            onCycleTone: onCycleTone,
            onToggleTypingMode: onToggleTypingMode,
            onOpenSettings: onOpenSettings
        )

        let hosting = NSHostingView(rootView: AnyView(rootView))
        hosting.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView = hosting
        hostingView = hosting
    }

    func show(near caretRect: NSRect) {
        lastAnchorRect = caretRect
        repositionAndResize(near: caretRect)
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    func hide() {
        if panel.isVisible {
            panel.orderOut(nil)
        }
    }

    private func repositionAndResize(near caretRect: NSRect) {
        guard let contentView = panel.contentView else { return }
        contentView.layoutSubtreeIfNeeded()

        let fitting = contentView.fittingSize
        let width = max(360, min(520, fitting.width > 0 ? fitting.width : 420))
        let height = max(92, min(420, fitting.height > 0 ? fitting.height : 140))

        // Locate the screen containing the caret (multi-monitor aware)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(caretRect.origin) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let verticalGap: CGFloat = 6
        var originX = caretRect.minX
        var originY = caretRect.minY - height - verticalGap

        // Flip above the text line if not enough room below
        if originY < visibleFrame.minY + 8 {
            originY = caretRect.maxY + verticalGap
        }

        // Clamp horizontally within screen bounds
        if originX + width > visibleFrame.maxX - 10 {
            originX = visibleFrame.maxX - width - 10
        }
        if originX < visibleFrame.minX + 10 {
            originX = visibleFrame.minX + 10
        }

        // Final vertical safety clamp
        if originY + height > visibleFrame.maxY - 10 {
            originY = visibleFrame.maxY - height - 10
        }
        if originY < visibleFrame.minY + 10 {
            originY = visibleFrame.minY + 10
        }

        panel.setFrame(NSRect(x: originX, y: originY, width: width, height: height), display: true)
    }
}
