// LunaMoth desktop pet: a transparent, always-on-top window on the desktop that
// shows the character and her speech bubble. The character itself is the
// page lunamoth serves at /pet/ (Live2D, bubble, lip sync); this app is only
// the window around it.
//
// - No Dock icon; a menu bar item (moth) to show/hide, pin, reload and quit.
// - Drag her anywhere. Double-click to type to her (Return sends, Esc closes).
// - Nothing is stored on disk: the web view's data store is in memory only.
//
// Build: pet/build.sh   Run: open pet/build/LunaMothPet.app
// URL:   LUNAMOTH_PET_URL (default http://127.0.0.1:12393/pet/)

import AppKit
import WebKit

let defaultURL = "http://127.0.0.1:12393/pet/"
let petSize = NSSize(width: 320, height: 460)

/// A panel that floats over everything, on every Space, without stealing focus
/// until you double-click to type.
final class PetPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// The web view: transparent. A drag anywhere moves the window; a double click
/// opens the text box (handled here, because a drag swallows the page's clicks).
/// While the text box is open, mouse events go to the page as usual.
final class PetWebView: WKWebView {
    var typing = false
    var onDoubleClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        if typing {
            super.mouseDown(with: event)
        } else if event.clickCount >= 2 {
            onDoubleClick?()
        } else {
            window?.performDrag(with: event)
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    var panel: PetPanel!
    var web: PetWebView!
    var status: NSStatusItem!
    var url: URL!
    var retryTimer: Timer?

    func applicationDidFinishLaunching(_ note: Notification) {
        let raw = ProcessInfo.processInfo.environment["LUNAMOTH_PET_URL"]
            ?? CommandLine.arguments.dropFirst().first(where: { $0.hasPrefix("http") })
            ?? defaultURL
        url = URL(string: raw) ?? URL(string: defaultURL)!

        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = NSRect(
            x: screen.maxX - petSize.width - 24, y: screen.minY + 8,
            width: petSize.width, height: petSize.height)
        panel = PetPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(self, name: "pet")
        web = PetWebView(frame: NSRect(origin: .zero, size: petSize), configuration: config)
        web.setValue(false, forKey: "drawsBackground")
        web.underPageBackgroundColor = .clear
        web.autoresizingMask = [.width, .height]
        web.navigationDelegate = self
        web.onDoubleClick = { [weak self] in self?.openTextBox() }
        panel.contentView = web
        panel.orderFrontRegardless()
        load()

        installEditMenu()

        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.title = "🦋"
        status.button?.toolTip = "LunaMoth"
        let menu = NSMenu()
        menu.addItem(withTitle: "显示 / 隐藏", action: #selector(toggle), keyEquivalent: "h")
        let pin = menu.addItem(withTitle: "置顶", action: #selector(togglePin(_:)), keyEquivalent: "p")
        pin.state = .on
        menu.addItem(withTitle: "回到右下角", action: #selector(home), keyEquivalent: "")
        menu.addItem(withTitle: "重新载入", action: #selector(reload), keyEquivalent: "r")
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 LunaMoth", action: #selector(quit), keyEquivalent: "q")
        for item in menu.items { item.target = self }
        status.menu = menu
    }

    /// Without an Edit menu, cmd+C / cmd+V / cmd+A do nothing in the text box.
    func installEditMenu() {
        let main = NSMenu()
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    /// Typing needs real keyboard focus (and the input method): activate the app.
    func openTextBox() {
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        web.typing = true
        web.evaluateJavaScript("window.__petAsk && window.__petAsk(true)", completionHandler: nil)
    }

    // The page tells us when the text box closes, so drags work again.
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        if let typing = body["typing"] as? Bool {
            web.typing = typing
            if !typing { NSApp.hide(nil); panel.orderFrontRegardless() }
        }
    }

    func load() {
        web.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5))
    }

    // The server may start after the pet: keep trying quietly.
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        retryLater()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        retryLater()
    }

    // Sleep or GPU pressure can kill the page's process: bring her back.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        retryLater()
    }

    func retryLater() {
        retryTimer?.invalidate()
        retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in self?.load() }
    }

    @objc func toggle() {
        if panel.isVisible { panel.orderOut(nil) } else { panel.orderFrontRegardless() }
    }

    @objc func togglePin(_ item: NSMenuItem) {
        panel.level = panel.level == .floating ? .normal : .floating
        item.state = panel.level == .floating ? .on : .off
    }

    @objc func home() {
        guard let screen = (panel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: screen.maxX - petSize.width - 24, y: screen.minY + 8))
    }

    @objc func reload() { load() }

    @objc func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
