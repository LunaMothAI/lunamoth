// LunaMoth desktop pet: a transparent, always-on-top window on the desktop that
// shows the character and her speech bubble, plus the menu bar moth that starts
// and stops everything, and a Settings window for the card, keys and voice.
//
// - The character is the page lunamoth serves at /pet/ (Live2D, bubble, lip sync);
//   this app is the window around it and the launcher for the two services.
// - No Dock icon. Menu bar moth: solid when running, faded when stopped.
// - Drag her anywhere. Double-click to type to her. Right-click for her menu.
//
// Build: pet/build.sh   Run: open pet/build/LunaMothPet.app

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

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate,
    WKNavigationDelegate, WKScriptMessageHandler
{
    let store = SettingsStore()
    lazy var services = Services(store: store)
    lazy var models = ModelStore(store: store)
    var panel: PetPanel!
    var web: PetWebView!
    var status: NSStatusItem!
    var settings: SettingsWindowController?
    var retryTimer: Timer?
    var watch: Set<AnyCancellable> = []
    /// Where she is in the window (from the page), so clicks elsewhere go to what is behind.
    var hit: HitMask?
    var hitTimer: Timer?

    var petURL: URL {
        let raw = ProcessInfo.processInfo.environment["LUNAMOTH_PET_URL"]
            ?? CommandLine.arguments.dropFirst().first(where: { $0.hasPrefix("http") })
            ?? "http://127.0.0.1:\(store.s.port)/pet/"
        return URL(string: raw)!
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        installMainMenu()
        makePanel()
        makeStatusItem()
        installDebugHook()
        // Click-through: 30 times a second, take clicks only when the pointer is over her.
        hitTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            self?.updateClickThrough()
        }
        quitOnSIGTERM()

        services.models = models
        services.onCharacterUp = { [weak self] in self?.load() }
        services.$character.combineLatest(services.$brain, services.$speaking)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshStatusIcon() }
            .store(in: &watch)

        if store.s.autoStart {
            // Give the first poll a moment, so a server someone else started is not started twice.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self, !self.services.character.isUp else { return }
                self.services.start()
            }
        }
    }

    func applicationWillTerminate(_ note: Notification) {
        services.stop()
    }

    /// `kill`, `pkill` or a logout: quit properly, so the services stop with us.
    var sigterm: DispatchSourceSignal?
    func quitOnSIGTERM() {
        signal(SIGTERM, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        src.setEventHandler { NSApp.terminate(nil) }
        src.resume()
        sigterm = src
    }

    // MARK: the pet window

    var petSize: NSSize {
        NSSize(width: basePetSize.width * store.s.scaleFactor, height: basePetSize.height * store.s.scaleFactor)
    }

    func makePanel() {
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
        web.contextMenu = { [weak self] in self?.petMenu() ?? NSMenu() }
        panel.contentView = web
        panel.orderFrontRegardless()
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
        let frame = NSRect(x: old.midX - size.width / 2, y: old.minY, width: size.width, height: size.height)
        panel.setFrame(frame, display: true, animate: true)
    }

    func load() {
        web.load(URLRequest(url: petURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5))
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

    /// Typing needs real keyboard focus (and the input method): activate the app.
    @objc func openTextBox() {
        if !panel.isVisible { panel.orderFrontRegardless() }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        web.typing = true
        web.evaluateJavaScript("window.__petAsk && window.__petAsk(true)", completionHandler: nil)
    }

    // The page tells us when the text box closes, so drags work again.
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        if let h = body["hit"] as? [String: Any], let mask = HitMask(h) {
            hit = mask
            updateClickThrough()
        }
        if let typing = body["typing"] as? Bool {
            web.typing = typing
            if !typing, settings?.window?.isVisible != true { NSApp.hide(nil); panel.orderFrontRegardless() }
        }
    }

    func updateClickThrough() {
        guard let panel, panel.isVisible else { return }
        let take: Bool
        if web.typing || hit == nil {
            take = true
        } else if NSEvent.pressedMouseButtons != 0 {
            take = !panel.ignoresMouseEvents // keep whatever a drag started with
        } else {
            let p = NSEvent.mouseLocation, f = panel.frame
            take = f.contains(p) && hit!.covers(x: (p.x - f.minX) / f.width, y: (f.maxY - p.y) / f.height)
        }
        if panel.ignoresMouseEvents == take { panel.ignoresMouseEvents = !take }
    }

    // MARK: menus

    func installMainMenu() {
        // Never shown (no Dock icon), but it gives the text box and Settings
        // cmd+C / V / A / Z, cmd+W and cmd+, .
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(withTitle: "Quit LunaMoth", action: #selector(quit), keyEquivalent: "q").target = self
        appItem.submenu = appMenu
        main.addItem(appItem)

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

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.mainMenu = main
    }

    func makeStatusItem() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = MothIcon.image(alpha: 0.4)
        status.button?.toolTip = "LunaMoth"
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
    }

    func refreshStatusIcon() {
        let up = services.character.isUp
        status.button?.image = MothIcon.image(alpha: up ? 1 : 0.4)
        status.button?.toolTip = "LunaMoth · " + (up ? (services.speaking ? T("正在说话", "Speaking") : T("运行中", "Running")) : T("已停止", "Stopped"))
    }

    /// The menu bar menu is rebuilt every time it opens, so it always shows the current state.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let name = services.name.isEmpty ? "LunaMoth" : services.name
        menu.addItem(.sectionHeader(title: name))
        menu.addItem(info(characterLine, symbol: "person.wave.2"))
        menu.addItem(info(brainLine, symbol: "brain"))
        menu.addItem(.separator())
        addPowerItems(to: menu)
        menu.addItem(.separator())
        let show = item(panel.isVisible ? T("隐藏桌宠", "Hide Pet") : T("显示桌宠", "Show Pet"),
                        panel.isVisible ? "eye.slash" : "eye", #selector(togglePet))
        menu.addItem(show)
        menu.addItem(item(talkTitle, "bubble.left", #selector(openTextBox)))
        menu.addItem(.separator())
        menu.addItem(item(T("打开日志", "Open Logs"), "doc.text", #selector(openLogs)))
        menu.addItem(item(T("设置…", "Settings…"), "gearshape", #selector(openSettings), key: ","))
        menu.addItem(.separator())
        menu.addItem(item(T("退出 LunaMoth", "Quit LunaMoth"), "power", #selector(quit), key: "q"))
    }

    /// Her own menu, on a right click: the things you do to her first, the app last.
    func petMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(item(talkTitle, "bubble.left", #selector(openTextBox)))
        let hush = item(T("让她安静", "Hush"), "speaker.slash", #selector(hush))
        hush.isEnabled = services.speaking
        menu.addItem(hush)
        menu.addItem(.separator())

        let sizeItem = NSMenuItem(title: T("大小", "Size"), action: nil, keyEquivalent: "")
        sizeItem.image = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: nil)
        let sizes = NSMenu()
        for scale in PetSettings.scales {
            let s = NSMenuItem(title: scale.label, action: #selector(pickScale(_:)), keyEquivalent: "")
            s.target = self
            s.representedObject = scale.id
            s.state = store.s.petScale == scale.id ? .on : .off
            sizes.addItem(s)
        }
        sizeItem.submenu = sizes
        menu.addItem(sizeItem)
        let pin = item(T("保持在最前", "Keep on Top"), "pin", #selector(togglePin))
        pin.state = store.s.pinned ? .on : .off
        menu.addItem(pin)
        menu.addItem(item(T("回到右下角", "Back to Corner"), "arrow.down.right.square", #selector(home)))
        menu.addItem(item(T("更换形象…", "Change Appearance…"), "figure.stand", #selector(openAppearance)))
        menu.addItem(.separator())
        addPowerItems(to: menu)
        menu.addItem(item(T("设置…", "Settings…"), "gearshape", #selector(openSettings)))
        menu.addItem(.separator())
        menu.addItem(item(T("隐藏桌宠", "Hide Pet"), "eye.slash", #selector(togglePet)))
        menu.autoenablesItems = false
        return menu
    }

    /// "Talk to 小荧…": her name when we know it.
    var talkTitle: String {
        let n = services.name
        if n.isEmpty { return T("跟她说话…", "Talk to Her…") }
        // Chinese puts a space around a Latin name: 跟 Vesper 说话 / 跟小荧说话
        let latin = n.unicodeScalars.first.map { $0.isASCII } ?? false
        return T(latin ? "跟 \(n) 说话…" : "跟\(n)说话…", "Talk to \(n)…")
    }

    var characterLine: String {
        switch services.character {
        case .running, .external: return services.speaking ? T("正在说话", "Speaking") : T("在桌面上", "On your desktop")
        default: return T("角色：", "Character: ") + services.character.label
        }
    }

    var brainLine: String {
        switch services.brain {
        case .running, .external:
            return T("大脑：", "Brain: ") + (store.s.plannerModel.split(separator: "/").last.map(String.init) ?? T("运行中", "running"))
        default: return T("大脑：", "Brain: ") + services.brain.label
        }
    }

    func addPowerItems(to menu: NSMenu) {
        if services.anyUp {
            if services.needsRestart {
                menu.addItem(item(T("重启以应用更改", "Restart to Apply Changes"), "arrow.clockwise", #selector(restartServices)))
            }
            let stop = item(T("停止 LunaMoth", "Stop LunaMoth"), "stop.circle", #selector(stopServices))
            stop.isEnabled = services.ours
            if !services.ours { stop.toolTip = T("服务是在别处启动的", "The services were started elsewhere") }
            menu.addItem(stop)
        } else {
            menu.addItem(item(T("启动 LunaMoth", "Start LunaMoth"), "play.circle", #selector(startServices)))
        }
    }

    func item(_ title: String, _ symbol: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return i
    }

    func info(_ title: String, symbol: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        i.isEnabled = false
        return i
    }

    // MARK: actions

    @objc func togglePet() {
        if panel.isVisible { panel.orderOut(nil) } else { panel.orderFrontRegardless() }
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

    @objc func hush() { services.quiet() }
    @objc func startServices() { services.start() }
    @objc func stopServices() { services.stop() }
    @objc func restartServices() { services.restart() }

    @objc func openLogs() {
        try? FileManager.default.createDirectory(at: store.logs, withIntermediateDirectories: true)
        NSWorkspace.shared.open(store.logs)
    }

    @objc func openSettings() {
        if settings == nil { settings = SettingsWindowController(store: store, services: services, models: models) }
        models.refresh()
        settings?.show()
    }

    @objc func openAppearance() {
        openSettings()
        settings?.show(tab: 2)
    }

    @objc func quit() { NSApp.terminate(nil) }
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
