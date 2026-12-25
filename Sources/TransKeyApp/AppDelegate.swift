import AppKit
import InputMethodKit
import TransKeyCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var imkServer: IMKServer?

    func applicationDidFinishLaunching(_ notification: Notification) {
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

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindowController.shared.showWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        CandidatePanelController.shared.hide()
    }
}
