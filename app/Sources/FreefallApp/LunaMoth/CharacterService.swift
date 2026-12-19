// Starts and stops the LunaMoth service (`lunamoth serve` from the checkout's
// .venv: the pet's page, Live2D and speech synthesis) and watches it. Freefall
// starts its own brain; that brain sends its events to this service through
// FREEFALL_CHARACTER_TAP (set in LunaHome.boot).
//
// Settings are applied live: the card, user name and additional prompt go to
// persona.json (the brain re-reads it before every model call); the rest goes to
// the service's POST /v1/config.

import Combine
import Foundation

enum ServiceState: Equatable {
    case stopped, starting, running, external
    case downloading(String)
    case failed(String)

    var isUp: Bool { self == .running || self == .external }
    var label: String {
        switch self {
        case .stopped: return L("已停止", "Stopped")
        case .starting: return L("正在启动…", "Starting…")
        case .running: return L("运行中", "Running")
        case .external: return L("运行中（在别处启动）", "Running (started elsewhere)")
        case .downloading(let what): return L("正在下载 \(what)…", "Downloading \(what)…")
        case .failed(let why): return L("无法启动：\(why)", "Could not start: \(why)")
        }
    }
}

final class CharacterService: ObservableObject {
    static let shared = CharacterService(store: .shared)

    @Published var state: ServiceState = .stopped
    @Published var name = ""
    @Published var speaking = false

    let store: CharacterStore
    let models: ModelStore
    var onUp: (() -> Void)?
    private var proc: Process?
    private var adopted: pid_t?
    private var timer: Timer?
    private var stopping = false
    private var watch: Set<AnyCancellable> = []
    private var lastLive: [String: String] = [:]
    private var launchedPort: Int?

    init(store: CharacterStore) {
        self.store = store
        models = ModelStore(store: store)
        adoptLeftover()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.poll() }
        poll()
        Publishers.Merge(store.$s.map { _ in () }, store.$ttsKey.map { _ in () })
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] in self?.applyLive() }
            .store(in: &watch)
    }

    private func writePersona() {
        let s = store.s
        let obj: [String: String] = [
            "card": store.cardFile,
            "user": s.userName.trimmingCharacters(in: .whitespaces),
            "prompt": s.extraPrompt.trimmingCharacters(in: .whitespacesAndNewlines),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else { return }
        if (try? Data(contentsOf: LunaHome.personaFile)) != data { try? data.write(to: LunaHome.personaFile, options: .atomic) }
    }

    /// Push what changed: the brain re-reads persona.json; the service takes the rest over /v1/config.
    func applyLive() {
        writePersona()
        let s = store.s
        let tts = store.tts
        let live: [String: String] = [
            "card": store.cardFile, "user": s.userName.trimmingCharacters(in: .whitespaces),
            "lang": s.lang.rawValue, "live2d_model": s.live2dModel,
            "tts": tts.engine, "tts_base_url": tts.base, "tts_model": tts.model, "tts_voice": tts.voice,
            "tts_key": tts.key,
        ]
        if state.isUp, live != lastLive {
            let changed = live.filter { lastLive[$0.key] != $0.value }
            lastLive = live
            post("/v1/config", changed)
        }
    }

    var ours: Bool { proc != nil || adopted != nil }
    /// The port changed while it runs: a restart applies it.
    var needsRestart: Bool { ours && launchedPort != nil && launchedPort != store.s.port }

    // MARK: start / stop

    func start() {
        // The chosen Live2D model first: a sample that is not here yet is fetched before the service starts.
        if !state.isUp, !models.isInstalled(store.s.live2dModel),
           let row = models.rows.first(where: { $0.id == store.s.live2dModel && $0.sample })
        {
            state = .downloading(row.title)
            models.download(row.id) { [weak self] _ in
                guard let self else { return }
                self.state = .stopped
                self.launch()
            }
            return
        }
        launch()
    }

    private func launch() {
        guard !state.isUp else { return }
        guard let exe = store.bin("lunamoth") else {
            state = .failed(L("找不到 .venv/bin/lunamoth", "cannot find .venv/bin/lunamoth"))
            return
        }
        let s = store.s
        try? FileManager.default.createDirectory(at: store.logs, withIntermediateDirectories: true)
        writePersona()
        var env = s.env
        env["PYTHONUNBUFFERED"] = "1"
        env["LUNAMOTH_HOME"] = store.dir.path
        env["LUNAMOTH_UI_LANG"] = s.lang.rawValue
        env["LUNAMOTH_CARD"] = store.cardFile
        env["LUNAMOTH_PERSONA"] = LunaHome.personaFile.path
        if !s.userName.trimmingCharacters(in: .whitespaces).isEmpty { env["LUNAMOTH_USER"] = s.userName }
        let tts = store.tts
        env["LUNAMOTH_TTS"] = tts.engine
        env["LUNAMOTH_LIVE2D_MODEL"] = s.live2dModel
        if !tts.base.isEmpty { env["LUNAMOTH_TTS_BASE_URL"] = tts.base }
        if !tts.model.isEmpty { env["LUNAMOTH_TTS_MODEL"] = tts.model }
        if !tts.voice.isEmpty { env["LUNAMOTH_TTS_VOICE"] = tts.voice }
        if !tts.key.isEmpty { env["LUNAMOTH_TTS_API_KEY"] = tts.key }
        var args = ["serve", "--port", String(s.port)]
        if !s.olvDir.isEmpty { args += ["--olv-dir", s.olvDir] }

        let p = Process()
        p.executableURL = exe
        p.arguments = args
        p.currentDirectoryURL = store.repo
        p.environment = ProcessInfo.processInfo.environment.merging(env) { _, new in new }
        let log = store.logs.appendingPathComponent("lunamoth.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        if let h = try? FileHandle(forWritingTo: log) {
            h.seekToEndOfFile()
            h.write(Data("\n--- \(Date()) lunamoth \(args.joined(separator: " "))\n".utf8))
            p.standardOutput = h
            p.standardError = h
        }
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self else { return }
                self.proc = nil
                self.writePid(nil)
                let asked = self.stopping
                self.stopping = false
                self.launchedPort = nil
                self.state = asked || proc.terminationStatus == 0
                    ? .stopped
                    : .failed(L("退出码 \(proc.terminationStatus)，见日志", "exit code \(proc.terminationStatus), see the log"))
            }
        }
        do {
            try p.run()
            proc = p
            launchedPort = s.port
            writePid(p.processIdentifier)
            state = .starting
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func stop() {
        if let p = proc, p.isRunning {
            stopping = true
            p.terminate()
        }
        if let pid = adopted { kill(pid, SIGTERM) }
    }

    func restart() {
        let waiting = proc
        let pid = adopted
        stop()
        DispatchQueue.global().async {
            waiting?.waitUntilExit()
            if let pid { for _ in 0..<50 where kill(pid, 0) == 0 { usleep(100_000) } }
            DispatchQueue.main.async {
                self.adopted = nil
                self.state = .stopped
                self.start()
            }
        }
    }

    // MARK: a pid file: what we started survives a crash or a rebuild of this app

    private var pidFile: URL { store.dir.appendingPathComponent("run/lunamoth.pid") }

    private func adoptLeftover() {
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8),
              let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              kill(pid, 0) == 0, Self.command(of: pid).contains("lunamoth serve")
        else {
            try? FileManager.default.removeItem(at: pidFile)
            return
        }
        adopted = pid
        launchedPort = store.s.port
    }

    private static func command(of pid: pid_t) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-o", "command=", "-p", String(pid)]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        p.waitUntilExit()
        return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }

    private func writePid(_ pid: pid_t?) {
        try? FileManager.default.createDirectory(at: pidFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let pid { try? String(pid).write(to: pidFile, atomically: true, encoding: .utf8) }
        else { try? FileManager.default.removeItem(at: pidFile) }
    }

    // MARK: watching

    private func poll() {
        if let pid = adopted, kill(pid, 0) != 0 {
            adopted = nil
            writePid(nil)
        }
        probe("http://127.0.0.1:\(store.s.port)/v1/status") { [weak self] json in
            guard let self else { return }
            let was = self.state
            if let json {
                self.state = self.ours ? .running : .external
                self.name = json["name"] as? String ?? ""
                self.speaking = (json["speaking"] as? String) != nil
                if !was.isUp {
                    // Up (or found running from an earlier run): give it today's settings.
                    self.lastLive = [:]
                    self.applyLive()
                    self.onUp?()
                }
            } else {
                self.speaking = false
                if was.isUp { self.state = self.ours ? .starting : .stopped }
            }
        }
    }

    /// Calls back with the JSON body (or [:] for any non-JSON answer), or nil if nothing listens.
    private func probe(_ url: String, done: @escaping ([String: Any]?) -> Void) {
        var req = URLRequest(url: URL(string: url)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 1.5)
        req.httpMethod = "GET"
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]
        URLSession(configuration: cfg).dataTask(with: req) { data, resp, _ in
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            DispatchQueue.main.async { done(resp == nil ? nil : (json ?? [:])) }
        }.resume()
    }

    // MARK: talking to the service

    func post(_ path: String, _ body: [String: Any] = [:]) {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(store.s.port)\(path)")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        URLSession(configuration: .ephemeral).dataTask(with: req).resume()
    }

    func quiet() { post("/v1/interrupt") }

    func preview() {
        let line = uiLang == .zh
            ? "[joy] 你好，\(name.isEmpty ? "这是一句试听" : "我是\(name)")。"
            : "[joy] Hello, \(name.isEmpty ? "this is a test line" : "I'm \(name)")."
        post("/v1/say", ["text": line, "interrupt": true])
    }
}
