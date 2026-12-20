import AppKit

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
// A snapshot runs without a Dock icon and never takes the focus.
application.setActivationPolicy(UserDefaults.standard.string(forKey: "I76Snapshot") == nil ? .regular : .prohibited)
application.run()
