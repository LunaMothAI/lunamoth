// Entry point: an accessory app (no Dock icon) with the pet window and a menu bar moth.
import AppKit

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
