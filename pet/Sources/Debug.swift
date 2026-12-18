// A small self-check hook for development: another process posts
//   ai.lunamoth.pet.debug  {action: "settings" | "pet" | "menus" | "start" | "stop" | "state", tab: "0".."5"}
// as a distributed notification, and the app writes what it shows into
// <repo>/.lunamoth/debug/ (PNG snapshots of its own windows, menu structure as
// text). It draws only its own windows, so it needs no screen-recording
// permission, and it never writes anywhere else.
//
//   swift -e 'import Foundation; DistributedNotificationCenter.default().postNotificationName(.init("ai.lunamoth.pet.debug"), object: nil, userInfo: ["action": "settings", "tab": "1"], deliverImmediately: true)'

import AppKit
import SwiftUI
import WebKit

extension AppDelegate {
    func installDebugHook() {
        DistributedNotificationCenter.default().addObserver(
            forName: .init("ai.lunamoth.pet.debug"), object: nil, queue: .main
        ) { [weak self] note in
            guard let self else { return }
            let info = note.userInfo as? [String: String] ?? [:]
            let out = self.store.dir.appendingPathComponent("debug")
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            switch info["action"] ?? "" {
            case "settings":
                self.openSettings()
                let tab = Int(info["tab"] ?? "0") ?? 0
                if let tabs = self.settings?.window?.contentViewController as? NSTabViewController,
                   tab < tabs.tabViewItems.count
                {
                    tabs.selectedTabViewItemIndex = tab
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    guard let window = self.settings?.window else { return }
                    Self.snapshot(window, to: out.appendingPathComponent("settings-\(tab).png"))
                }
            case "import-card":
                let lib = CardLibrary(store: self.store)
                lib.importCard(from: URL(fileURLWithPath: info["path"] ?? ""))
                try? "card=\(self.store.s.cardPath)\nerror=\(lib.error)\nentries=\(lib.entries.map(\.name))\n"
                    .write(to: out.appendingPathComponent("card.txt"), atomically: true, encoding: .utf8)
            case "card-editor":
                let lib = CardLibrary(store: self.store)
                let host = NSHostingController(rootView: CardEditor(entry: lib.current).environmentObject(lib))
                let w = NSWindow(contentViewController: host)
                w.makeKeyAndOrderFront(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    Self.snapshot(w, to: out.appendingPathComponent("card-editor.png"))
                    w.close()
                }
            case "pet":
                self.web.takeSnapshot(with: nil) { image, _ in
                    guard let image, let tiff = image.tiffRepresentation,
                          let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
                    else { return }
                    try? png.write(to: out.appendingPathComponent("pet.png"))
                }
            case "menus":
                let status = NSMenu()
                self.menuNeedsUpdate(status)
                let text = "# menu bar\n" + Self.describe(status) + "\n# right click\n" + Self.describe(self.petMenu())
                    + "\n# icon\nrunning=\(self.services.character.isUp) template=\(self.status.button?.image?.isTemplate ?? false)\n"
                try? text.write(to: out.appendingPathComponent("menus.txt"), atomically: true, encoding: .utf8)
                if let icon = self.status.button?.image {
                    Self.writePNG(MothIcon.image(height: 64, alpha: 1), to: out.appendingPathComponent("moth.png"))
                    _ = icon
                }
            case "start": self.services.start()
            case "stop": self.services.stop()
            case "state":
                let text = "character=\(self.services.character.label)\nbrain=\(self.services.brain.label)\nours=\(self.services.ours)\nrestart=\(self.services.needsRestart)\nclickThrough=\(self.panel.ignoresMouseEvents)\nhitCells=\(self.hit.map { "\($0.bits.filter { $0 }.count)/\($0.bits.count)" } ?? "none")\n"
                try? text.write(to: out.appendingPathComponent("state.txt"), atomically: true, encoding: .utf8)
            default:
                break
            }
        }
    }

    static func describe(_ menu: NSMenu, depth: Int = 0) -> String {
        menu.items.map { i in
            let pad = String(repeating: "  ", count: depth)
            if i.isSeparatorItem { return pad + "────" }
            var line = pad + i.title
            if i.isSectionHeader { line = pad + "[\(i.title)]" }
            if i.image != nil { line += "  ◇" }
            if i.state == .on { line += "  ✓" }
            if !i.isEnabled { line += "  (disabled)" }
            if !i.keyEquivalent.isEmpty { line += "  ⌘" + i.keyEquivalent }
            if let sub = i.submenu { line += "\n" + describe(sub, depth: depth + 1) }
            return line
        }.joined(separator: "\n")
    }

    static func snapshot(_ window: NSWindow, to url: URL) {
        guard let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    static func writePNG(_ image: NSImage, to url: URL) {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(image.size.width * 2), pixelsHigh: Int(image.size.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
