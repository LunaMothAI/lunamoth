// The desktop pet: a transparent panel that floats over everything and shows the
// page the LunaMoth service serves at /pet/ (Live2D, speech bubble, lip sync).
//
// - Drag her anywhere. Double-click to type to her: the text goes to Freefall as
//   a request (AppState.ask), like the command box.
// - Right-click for her menu.
// - Click-through outside the character, bubble and text box (the page posts a
//   coarse mask of where she is drawn).

import AppKit
import Combine
import WebKit

let basePetSize = NSSize(width: 320, height: 460)

/// A panel that floats over everything, on every Space, without stealing focus
/// until you double-click to type.
final class PetPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// The web view: transparent. A drag anywhere moves the window; a double click
/// opens the text box; a right click (or control-click) opens her menu.
final class PetWebView: WKWebView {
    var typing = false
    var onDoubleClick: (() -> Void)?
    var contextMenu: (() -> NSMenu)?

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
        } else if typing {
            super.mouseDown(with: event)
        } else if event.clickCount >= 2 {
            onDoubleClick?()
        } else {
            window?.performDrag(with: event)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let menu = contextMenu?() else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    override func menu(for event: NSEvent) -> NSMenu? { contextMenu?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class PetController: NSObject, NSWindowDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    static let shared = PetController()

    let store = CharacterStore.shared
    let service = CharacterService.shared
    /// Opens a Settings pane (set by the app delegate).
    var openSettings: ((SettingsView.Pane?) -> Void)?
    /// Sends typed text to Freefall (set by the app delegate).
    var ask: ((String) -> Void)?

    var panel: PetPanel!
    var web: PetWebView!
    private var retryTimer: Timer?
    private var hit: HitMask?
    private var hitTimer: Timer?

    var petURL: URL {
        let raw = ProcessInfo.processInfo.environment["LUNAMOTH_PET_URL"] ?? "http://127.0.0.1:\(store.s.port)/pet/"
        return URL(string: raw)!
    }

    /// Shows the pet and starts the LunaMoth service.
    func start() {
        makePanel()
        // Click-through: 30 times a second, take clicks only when the pointer is over her.
        hitTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            self?.updateClickThrough()
        }
        service.onUp = { [weak self] in self?.load() }
        if !service.state.isUp {
            // Give the first poll a moment, so a service started elsewhere is not started twice.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self, !self.service.state.isUp else { return }
                self.service.start()
            }
        }
    }

    func stop() { service.stop() }

    // MARK: the window

    var petSize: NSSize {
        NSSize(width: basePetSize.width * store.s.scaleFactor, height: basePetSize.height * store.s.scaleFactor)
    }

    private func makePanel() {
        let size = petSize
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var origin = NSPoint(x: screen.maxX - size.width - 24, y: screen.minY + 8)
        if let x = store.s.petX, let y = store.s.petY,
           NSScreen.screens.contains(where: { $0.visibleFrame.insetBy(dx: -40, dy: -40).contains(NSPoint(x: x + 40, y: y + 40)) })
        {
            origin = NSPoint(x: x, y: y)
        }
        panel = PetPanel(
            contentRect: NSRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = store.s.pinned ? .floating : .normal
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.delegate = self
        // Freefall's screen capture leaves out its own windows by title; name this one too.
        panel.title = "LunaMoth Pet"

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(self, name: "pet")
        web = PetWebView(frame: NSRect(origin: .zero, size: size), configuration: config)
        web.setValue(false, forKey: "drawsBackground")
        web.underPageBackgroundColor = .clear
        web.autoresizingMask = [.width, .height]
        web.navigationDelegate = self
        web.onDoubleClick = { [weak self] in self?.openTextBox() }
        web.contextMenu = { [weak self] in self?.menu() ?? NSMenu() }
        panel.contentView = web
        if store.s.petVisible { panel.orderFrontRegardless() }
        load()
    }

    func windowDidMove(_ note: Notification) {
        store.s.petX = panel.frame.minX
        store.s.petY = panel.frame.minY
    }

    /// Keep her feet where they are: resize around the bottom centre.
    func setScale(_ id: String) {
        store.s.petScale = id
        let old = panel.frame, size = petSize
        panel.setFrame(NSRect(x: old.midX - size.width / 2, y: old.minY, width: size.width, height: size.height),
                       display: true, animate: true)
    }

    func load() {
        web?.load(URLRequest(url: petURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5))
    }

    // The service may start after the pet: keep trying quietly.
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { retryLater() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { retryLater() }
    // Sleep or GPU pressure can kill the page's process: bring her back.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { retryLater() }

    private func retryLater() {
        retryTimer?.invalidate()
        retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in self?.load() }
    }

    /// Typing needs real keyboard focus (and the input method): activate the app.
    @objc func openTextBox() {
        if !panel.isVisible { showPet() }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        web.typing = true
        web.evaluateJavaScript("window.__petAsk && window.__petAsk(true)", completionHandler: nil)
    }

    // The page tells us where she is, when the text box closes, and what was typed.
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        if let h = body["hit"] as? [String: Any], let mask = HitMask(h) {
            hit = mask
            updateClickThrough()
        }
        if let text = body["ask"] as? String { ask?(text) }
        if let typing = body["typing"] as? Bool {
            web.typing = typing
            // Back to the app that was in front, unless a Freefall window (Settings, History) is open.
            if !typing, !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) {
                NSApp.hide(nil)
                panel.orderFrontRegardless()
            }
        }
    }

    private func updateClickThrough() {
        guard let panel, panel.isVisible else { return }
        let take: Bool
        if web.typing || hit == nil {
            take = true
        } else if NSEvent.pressedMouseButtons != 0 {
            take = !panel.ignoresMouseEvents  // keep whatever a drag started with
        } else {
            let p = NSEvent.mouseLocation, f = panel.frame
            take = f.contains(p) && hit!.covers(x: (p.x - f.minX) / f.width, y: (f.maxY - p.y) / f.height)
        }
        if panel.ignoresMouseEvents == take { panel.ignoresMouseEvents = !take }
    }

    // MARK: menus

    /// "Talk to 小荧…": her name when it is known.
    var talkTitle: String {
        let n = service.name
        if n.isEmpty { return L("输入文字…", "Type to Her…") }
        let latin = n.unicodeScalars.first.map { $0.isASCII } ?? false
        return L(latin ? "跟 \(n) 说话…" : "跟\(n)说话…", "Talk to \(n)…")
    }

    /// Her right-click menu.
    func menu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(item(talkTitle, "bubble.left", #selector(openTextBox)))
        let hush = item(L("停止说话", "Stop Speaking"), "speaker.slash", #selector(hush))
        hush.isEnabled = service.speaking
        menu.addItem(hush)
        menu.addItem(.separator())
        let sizeItem = NSMenuItem(title: L("大小", "Size"), action: nil, keyEquivalent: "")
        sizeItem.image = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: nil)
        let sizes = NSMenu()
        for scale in CharacterSettings.scales {
            let s = NSMenuItem(title: scale.label, action: #selector(pickScale(_:)), keyEquivalent: "")
            s.target = self
            s.representedObject = scale.id
            s.state = store.s.petScale == scale.id ? .on : .off
            sizes.addItem(s)
        }
        sizeItem.submenu = sizes
        menu.addItem(sizeItem)
        let pin = item(L("保持在最前", "Keep on Top"), "pin", #selector(togglePin))
        pin.state = store.s.pinned ? .on : .off
        menu.addItem(pin)
        menu.addItem(item(L("回到右下角", "Move to Corner"), "arrow.down.right.square", #selector(home)))
        menu.addItem(.separator())
        menu.addItem(item(L("角色设置…", "Character Settings…"), "person.crop.square", #selector(openCharacter)))
        menu.addItem(item(L("Live2D 设置…", "Live2D Settings…"), "figure.stand", #selector(openLive2D)))
        menu.addItem(.separator())
        menu.addItem(item(L("隐藏桌宠", "Hide Pet"), "eye.slash", #selector(togglePet)))
        return menu
    }

    /// The items the menu-bar menu adds.
    func statusItems() -> [NSMenuItem] {
        let visible = panel?.isVisible ?? false
        let state = NSMenuItem(title: "LunaMoth: " + (service.speaking ? L("正在说话", "Speaking") : service.state.label),
                               action: nil, keyEquivalent: "")
        state.isEnabled = false
        var out = [state,
                   item(visible ? L("隐藏桌宠", "Hide Pet") : L("显示桌宠", "Show Pet"), visible ? "eye.slash" : "eye", #selector(togglePet)),
                   item(talkTitle, "bubble.left", #selector(openTextBox))]
        if !service.state.isUp, service.state != .starting {
            out.append(item(L("启动 LunaMoth 服务", "Start LunaMoth Service"), "play.circle", #selector(startService)))
        } else if service.needsRestart {
            out.append(item(L("重启 LunaMoth 服务", "Restart LunaMoth Service"), "arrow.clockwise", #selector(restartService)))
        }
        return out
    }

    private func item(_ title: String, _ symbol: String, _ action: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return i
    }

    // MARK: actions

    func showPet() {
        store.s.petVisible = true
        panel.orderFrontRegardless()
    }

    @objc func togglePet() {
        if panel.isVisible {
            store.s.petVisible = false
            panel.orderOut(nil)
        } else {
            showPet()
        }
    }

    @objc func togglePin() {
        store.s.pinned.toggle()
        panel.level = store.s.pinned ? .floating : .normal
    }

    @objc func pickScale(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { setScale(id) }
    }

    @objc func home() {
        guard let screen = (panel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: screen.maxX - panel.frame.width - 24, y: screen.minY + 8))
    }

    @objc func hush() { service.quiet() }
    @objc func startService() { service.start() }
    @objc func restartService() { service.restart() }
    @objc func openCharacter() { openSettings?(.character) }
    @objc func openLive2D() { openSettings?(.live2d) }
}

/// A coarse picture of where the pet is drawn: cols x rows cells, "1" where she is.
struct HitMask {
    let cols: Int
    let rows: Int
    let bits: [Bool]

    init?(_ d: [String: Any]) {
        guard let c = d["cols"] as? Int, let r = d["rows"] as? Int, let s = d["bits"] as? String,
              c > 0, r > 0, s.count == c * r
        else { return nil }
        cols = c
        rows = r
        bits = s.map { $0 == "1" }
    }

    /// x, y from the window's top left, 0...1.
    func covers(x: CGFloat, y: CGFloat) -> Bool {
        let cx = min(cols - 1, max(0, Int(x * CGFloat(cols))))
        let cy = min(rows - 1, max(0, Int(y * CGFloat(rows))))
        return bits[cy * cols + cx]
    }
}
