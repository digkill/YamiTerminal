import AppKit

SSHAskpass.runIfRequested()
InterfaceLanguage.applySavedPreference()
let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.regular)
application.run()
