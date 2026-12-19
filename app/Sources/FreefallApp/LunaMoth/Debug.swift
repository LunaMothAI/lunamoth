// A debug hook for checking the app without screen recording: another process
// posts a distributed notification and the app writes what it shows into
// .lunamoth/debug/.
//
//   ai.lunamoth.pet.debug  {action: "settings" (pane: Pane raw value) | "pet" | "menus" | "state"
//                                   | "import-card" (path) | "card-editor"}
//   swift -e 'import Foundation; DistributedNotificationCenter.default().postNotificationName(.init("ai.lunamoth.pet.debug"), object: nil, userInfo: ["action": "settings", "pane": "Character"], deliverImmediately: true)'

import AppKit
import SwiftUI
import WebKit

extension Notification.Name {
    /// Asks the Settings window for a pane (object: SettingsView.Pane).
    static let lunaMothShowPane = Notification.Name("LunaMothShowPane")
}

enum LunaDebug {
    static func install(openSettings: @escaping (SettingsView.Pane?) -> Void, settingsWindow: @escaping () -> NSWindow?,
                        statusMenu: @escaping () -> NSMenu)
    {
        DistributedNotificationCenter.default().addObserver(
            forName: .init("ai.lunamoth.pet.debug"), object: nil, queue: .main
        ) { note in
            let info = note.userInfo as? [String: String] ?? [:]
            let out = LunaHome.dir.appendingPathComponent("debug")
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            let pet = PetController.shared
            switch info["action"] ?? "" {
            case "settings":
                let pane = SettingsView.Pane(rawValue: info["pane"] ?? "") ?? .character
                openSettings(pane)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    guard let w = settingsWindow() else { return }
                    snapshot(w, to: out.appendingPathComponent("settings-\(pane.rawValue).png"))
                }
            case "pane":
                // One pane on its own, in a plain window (the split view does not draw into a bitmap cache).
                let name = info["pane"] ?? "Character"
                let view: AnyView
                switch name {
                case "Live2D": view = AnyView(Live2DPane())
                case "LunaMoth": view = AnyView(LunaMothPane())
                case "Voice": view = AnyView(Form { CharacterVoiceSection(openAIKeySet: false) })
                default: view = AnyView(CharacterPane())
                }
                let host = NSHostingController(rootView: view.formStyle(.grouped).frame(width: 530, height: 640))
                let w = NSWindow(contentViewController: host)
                w.makeKeyAndOrderFront(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    snapshot(w, to: out.appendingPathComponent("pane-\(name).png"))
                    w.close()
                }
            case "pet":
                pet.web?.takeSnapshot(with: nil) { image, _ in
                    guard let image, let tiff = image.tiffRepresentation,
                          let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
                    else { return }
                    try? png.write(to: out.appendingPathComponent("pet.png"))
                }
            case "menus":
                let text = "# menu bar\n" + describe(statusMenu()) + "\n# right click\n" + describe(pet.menu())
                try? text.write(to: out.appendingPathComponent("menus.txt"), atomically: true, encoding: .utf8)
            case "import-card":
                let lib = CardLibrary(store: .shared)
                lib.importCard(from: URL(fileURLWithPath: info["path"] ?? ""))
                try? "card=\(CharacterStore.shared.s.cardPath)\nerror=\(lib.error)\nentries=\(lib.entries.map(\.name))\n"
                    .write(to: out.appendingPathComponent("card.txt"), atomically: true, encoding: .utf8)
            case "card-editor":
                let lib = CardLibrary(store: .shared)
                let host = NSHostingController(rootView: CardEditor(entry: lib.current).environmentObject(lib))
                let w = NSWindow(contentViewController: host)
                w.makeKeyAndOrderFront(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    snapshot(w, to: out.appendingPathComponent("card-editor.png"))
                    w.close()
                }
            default:  // "state"
                let s = CharacterService.shared
                let lines = [
                    "service=\(s.state.label)", "name=\(s.name)", "speaking=\(s.speaking)",
                    "pet=\(pet.panel?.isVisible ?? false)", "clickThrough=\(pet.panel?.ignoresMouseEvents ?? false)",
                    "home=\(LunaHome.dir.path)", "tap=\(ProcessInfo.processInfo.environment["FREEFALL_CHARACTER_TAP"] ?? "")",
                    "persona=\(ProcessInfo.processInfo.environment["LUNAMOTH_PERSONA"] ?? "")",
                ]
                try? lines.joined(separator: "\n").write(to: out.appendingPathComponent("state.txt"), atomically: true, encoding: .utf8)
            }
        }
    }

    static func snapshot(_ window: NSWindow, to url: URL) {
        guard let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    static func describe(_ menu: NSMenu, indent: String = "") -> String {
        menu.items.map { i in
            if i.isSeparatorItem { return indent + "---" }
            var line = indent + i.title + (i.state == .on ? " ✓" : "") + (i.isEnabled ? "" : " (disabled)")
            if let sub = i.submenu { line += "\n" + describe(sub, indent: indent + "  ") }
            return line
        }.joined(separator: "\n")
    }
}
