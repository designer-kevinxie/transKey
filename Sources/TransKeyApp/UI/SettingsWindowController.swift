import AppKit
import SwiftUI
import TransKeyCore

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private var window: NSWindow?

    func showWindow(initialTab: SettingsTab = .playground) {
        if let window {
            window.contentViewController = NSHostingController(
                rootView: SettingsView(store: SettingsStore.shared, initialTab: initialTab)
            )
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let contentView = SettingsView(store: SettingsStore.shared, initialTab: initialTab)
        let hostingController = NSHostingController(rootView: contentView)

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "TransKey 译键 — 偏好设置与实时体验"
        win.titlebarAppearsTransparent = false
        win.minSize = NSSize(width: 680, height: 480)
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentViewController = hostingController

        self.window = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        // Keep window cached for instant reopen while LSUIElement stays alive
    }
}
