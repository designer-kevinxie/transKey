import AppKit
import InputMethodKit

// Bootstrap NSApplication + IMKServer without Storyboard/NIB fragility.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate

// If launched directly by double-clicking TransKey.app (e.g. for setup/testing),
// IMKServer still registers cleanly AND we open the Settings/Playground window!
_ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
