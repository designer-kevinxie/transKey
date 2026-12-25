import AppKit
import InputMethodKit
import TransKeyCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var imkServer: IMKServer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()

        let bundleID = Bundle.main.bundleIdentifier ?? "com.transkey.inputmethod.TransKey"
        let connectionName = (Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String)
            ?? "TransKey_1_Connection"

        imkServer = IMKServer(name: connectionName, bundleIdentifier: bundleID)

        // Pre-warm the Pinyin lexicon in background so the very first keystroke is instant (<1ms)
        Task.detached(priority: .userInitiated) {
            _ = PinyinLexicon.shared
        }

        // If user explicitly launched the app bundle from Finder or CLI flags, open Settings window.
        if CommandLine.arguments.contains("--engines") {
            SettingsWindowController.shared.showWindow(initialTab: .engines)
        } else if CommandLine.arguments.contains("--settings") || CommandLine.arguments.contains("--playground") {
            SettingsWindowController.shared.showWindow(initialTab: .playground)
        }
    }

    /// Installs a standard macOS mainMenu so Cmd+C / Cmd+V / Cmd+X / Cmd+A / Cmd+Z
    /// work natively inside SwiftUI TextField / SecureField / TextEditor in Preferences.
    private func installMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关闭偏好设置", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit menu (required for standard copy/paste/cut/select-all/undo in AppKit & SwiftUI text fields)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindowController.shared.showWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        PinyinLexicon.shared.flushToDisk()
        CandidatePanelController.shared.hide()
    }
}
