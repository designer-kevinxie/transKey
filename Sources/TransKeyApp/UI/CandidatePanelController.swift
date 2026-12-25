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
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 110),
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
        onPrevPinyinPage: @escaping () -> Void,
        onNextPinyinPage: @escaping () -> Void,
        onSelectTranslation: @escaping (Int) -> Void,
        onCycleTranslation: @escaping (Int) -> Void,
        onToggleLanguage: @escaping () -> Void,
        onCycleTone: @escaping () -> Void,
        onToggleTypingMode: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        let rootView = CandidateHUDView(
            hud: hud,
            onSelectPinyin: onSelectPinyin,
            onPrevPinyinPage: onPrevPinyinPage,
            onNextPinyinPage: onNextPinyinPage,
            onSelectTranslation: onSelectTranslation,
            onCycleTranslation: onCycleTranslation,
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
        // Re-measure one runloop tick later after SwiftUI finishes async text wrapping
        // so the panel never grows upward/downward onto the user's typed line.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible else { return }
            self.repositionAndResize(near: self.lastAnchorRect)
        }
    }

    func hide() {
        if panel.isVisible {
            panel.orderOut(nil)
        }
    }

    private func repositionAndResize(near caretRect: NSRect) {
        guard let hosting = hostingView else { return }
        hosting.invalidateIntrinsicContentSize()
        hosting.layoutSubtreeIfNeeded()

        let fitting = hosting.fittingSize
        let width = max(360, min(520, fitting.width > 10 ? ceil(fitting.width) : 440))
        let height = max(78, min(220, fitting.height > 10 ? ceil(fitting.height) : 112))

        // Locate the screen containing the caret (multi-monitor aware)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(caretRect.origin) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let clearance: CGFloat = 10
        let spaceBelow = caretRect.minY - visibleFrame.minY
        let spaceAbove = visibleFrame.maxY - caretRect.maxY

        // Prefer placing strictly BELOW the text line; flip strictly ABOVE if room below is insufficient.
        var originY: CGFloat
        if spaceBelow >= height + clearance + 6 {
            originY = caretRect.minY - height - clearance
        } else if spaceAbove >= height + clearance + 6 {
            originY = caretRect.maxY + clearance
        } else if spaceBelow >= spaceAbove {
            originY = max(visibleFrame.minY + 6, caretRect.minY - height - clearance)
        } else {
            originY = min(visibleFrame.maxY - height - 6, caretRect.maxY + clearance)
        }

        // Clamp horizontally within screen bounds
        var originX = caretRect.minX
        if originX + width > visibleFrame.maxX - 10 {
            originX = visibleFrame.maxX - width - 10
        }
        if originX < visibleFrame.minX + 10 {
            originX = visibleFrame.minX + 10
        }

        // Final anti-occlusion guard: if clamping caused vertical overlap with the active text line,
        // shift strictly above or below so the user's text is NEVER covered.
        let textBand = caretRect.insetBy(dx: -4, dy: -4)
        var frame = NSRect(x: originX, y: originY, width: width, height: height)
        if frame.intersects(textBand) {
            if spaceAbove >= spaceBelow {
                frame.origin.y = caretRect.maxY + clearance
            } else {
                frame.origin.y = caretRect.minY - height - clearance
            }
        }

        panel.setFrame(frame, display: true)
    }
}
