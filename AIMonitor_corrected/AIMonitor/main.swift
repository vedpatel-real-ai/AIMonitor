import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory) // menu bar only, no Dock icon, no app switcher entry

let delegate = AppDelegate()
app.delegate = delegate
app.run()
