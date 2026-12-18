// Starts and stops the two Python services from the checkout's .venv:
//   lunamoth serve  (LunaMoth service: speech synthesis, the pet's page and Live2D)
//   freefall serve  (Freefall Agent: plans and acts; needs its model's API key)
// and watches whether they are up. A service someone else started (make pet,
// a terminal) is shown as running and left alone.

import Combine
import Foundation

enum ServiceState: Equatable {
    case stopped, starting, running, external
    case downloading(String)
    case needsKey, failed(String)

    var isUp: Bool { self == .running || self == .external }
    var label: String {
        switch self {
        case .stopped: return T("已停止", "Stopped")
        case .starting: return T("正在启动…", "Starting…")
        case .running: return T("运行中", "Running")
        case .external: return T("运行中（在别处启动）", "Running (started elsewhere)")
        case .downloading(let what): return T("正在下载 \(what)…", "Downloading \(what)…")
        case .needsKey: return T("缺少 API 密钥", "API key missing")
        case .failed(let why): return T("没能启动：\(why)", "Could not start: \(why)")
        }
    }
}

final class Services: ObservableObject {
    @Published var character: ServiceState = .stopped
    @Published var brain: ServiceState = .stopped
    @Published var name = ""
    @Published var speaking = false
    /// What the running services were started with that cannot change while they run
    /// (ports, the brain's model and key): a change there shows "restart to apply".
    /// Everything else (card, name, prompt, model, voice, language) is applied live.
    @Published private(set) var launched: String?

    let store: SettingsStore
    var models: ModelStore?
    var onCharacterUp: (() -> Void)?
    private var procs: [String: Process] = [:]
    /// Services this app started in an earlier run (found by their pid files).
    private var adopted: [String: pid_t] = [:]
    private var timer: Timer?
    private var stopping = Set<String>()
    private var watch: Set<AnyCancellable> = []
    private var lastLive: [String: String] = [:]

    init(store: SettingsStore) {
        self.store = store
        adoptLeftovers()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.poll() }
        poll()
        // Live settings: applied a moment after the last keystroke, no restart.
        Publishers.Merge3(store.$s.map { _ in () }, store.$ttsKey.map { _ in () }, store.$keys.map { _ in () })
        .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
        .sink { [weak self] in self?.applyLive() }
        .store(in: &watch)
    }

    /// The persona the brain reads before every step (see freefall/persona.py, LUNAMOTH_PERSONA).
    var personaFile: URL { store.dir.appendingPathComponent("persona.json") }

    private func writePersona() {
        let s = store.s
        let obj: [String: String] = [
            "card": store.cardFile,
            "user": s.userName.trimmingCharacters(in: .whitespaces),
            "prompt": s.extraPrompt.trimmingCharacters(in: .whitespacesAndNewlines),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else { return }
        if (try? Data(contentsOf: personaFile)) != data { try? data.write(to: personaFile, options: .atomic) }
    }

    /// Push what changed to the running services: the brain re-reads the persona file on
    /// its next step; the character service takes the rest over /v1/config.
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
        if character.isUp, live != lastLive {
            let changed = live.filter { lastLive[$0.key] != $0.value }
            lastLive = live
            post("/v1/config", changed)
        }
        // A key typed in while only the character runs: start the brain now.
        let hadKey = lastHadKey
        lastHadKey = !store.plannerKeyMissing
        if !hadKey, lastHadKey, character.isUp, !brain.isUp, brain != .starting, ours { start() }
    }
    private lazy var lastHadKey = !store.plannerKeyMissing

    var anyUp: Bool {
        if case .downloading = character { return true }
        return character.isUp || brain.isUp || character == .starting || brain == .starting
    }
    var ours: Bool { !procs.isEmpty || !adopted.isEmpty }
    private func mine(_ key: String) -> Bool { procs[key] != nil || adopted[key] != nil }

    var needsRestart: Bool { ours && launched != nil && launched != fingerprint() }

    /// Only what needs a restart: the ports, the brain's model, safety check, speech input and key.
    private func fingerprint() -> String {
        let s = store.s
        let brainKey = brain == .needsKey ? "" : Provider.all.map { "\(store.key($0.id).hashValue)" }.joined(separator: ",")
        return [
            "\(s.port)", "\(s.brainPort)", s.olvDir, store.plannerSpec, s.compatBaseURL, s.decider, s.liveProvider,
            s.stt, s.sttLanguage, s.whisperServerURL,
            s.env.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ","), brainKey,
        ].joined(separator: "|")
    }

    // MARK: start / stop

    func start() {
        // The chosen Live2D model first: a free sample that is not here yet is fetched before the character starts.
        if let models, !character.isUp, !models.isInstalled(store.s.live2dModel),
           let row = models.rows.first(where: { $0.id == store.s.live2dModel && $0.sample })
        {
            character = .downloading(row.title)
            models.download(row.id) { [weak self] _ in
                guard let self else { return }
                self.character = .stopped
                self.launchAll()
            }
            return
        }
        launchAll()
    }

    private func launchAll() {
        let s = store.s
        try? FileManager.default.createDirectory(at: store.logs, withIntermediateDirectories: true)
        var common = s.env
        common["PYTHONUNBUFFERED"] = "1"
        common["LUNAMOTH_HOME"] = store.dir.path
        common["FREEFALL_MODELS_DIR"] = store.toolEnv["FREEFALL_MODELS_DIR"]
        common["LUNAMOTH_UI_LANG"] = s.lang.rawValue
        if !s.userName.trimmingCharacters(in: .whitespaces).isEmpty { common["LUNAMOTH_USER"] = s.userName }
        if !store.cardFile.isEmpty { common["LUNAMOTH_CARD"] = store.cardFile }
        writePersona()
        common["LUNAMOTH_PERSONA"] = personaFile.path

        if !character.isUp {
            if let exe = store.bin("lunamoth") {
                var env = common
                let tts = store.tts
                env["LUNAMOTH_TTS"] = tts.engine
                env["LUNAMOTH_LIVE2D_MODEL"] = s.live2dModel
                if !tts.base.isEmpty { env["LUNAMOTH_TTS_BASE_URL"] = tts.base }
                if !tts.model.isEmpty { env["LUNAMOTH_TTS_MODEL"] = tts.model }
                if !tts.voice.isEmpty { env["LUNAMOTH_TTS_VOICE"] = tts.voice }
                if !tts.key.isEmpty { env["LUNAMOTH_TTS_API_KEY"] = tts.key }
                var args = ["serve", "--port", String(s.port)]
                if !s.olvDir.isEmpty { args += ["--olv-dir", s.olvDir] }
                launch("lunamoth", exe, args, env) { self.character = $0 }
            } else {
                character = .failed(T("找不到 .venv/bin/lunamoth", "cannot find .venv/bin/lunamoth"))
            }
        }

        if !brain.isUp {
            if store.plannerKeyMissing {
                brain = .needsKey
            } else if let exe = store.bin("freefall") {
                var env = common
                // Every saved key: Freefall uses a key only for the services the settings name.
                for p in Provider.all where !store.key(p.id).isEmpty { env[p.env] = store.key(p.id) }
                env["FREEFALL_CHARACTER_TAP"] = "ws://127.0.0.1:\(s.port)/v1/tap"
                env["FREEFALL_LIVE_PROVIDER"] = s.liveProvider
                if s.plannerProvider == "openai-compatible" { env["FREEFALL_OPENAI_COMPATIBLE_BASE_URL"] = s.compatBaseURL }
                if s.stt.hasPrefix("whisper-local") { env["FREEFALL_WHISPER_LOCAL_BASE_URL"] = s.whisperServerURL }
                let args = [
                    "serve", "--port", String(s.brainPort), "--provider", store.plannerSpec,
                    "--decider", s.decider, "--stt", s.stt, "--stt-language", s.sttLanguage,
                ]
                launch("freefall", exe, args, env) { self.brain = $0 }
            } else {
                brain = .failed(T("找不到 .venv/bin/freefall", "cannot find .venv/bin/freefall"))
            }
        }
        launched = fingerprint()
    }

    func stop() {
        for (key, p) in procs where p.isRunning {
            stopping.insert(key)
            p.terminate()
        }
        for (_, pid) in adopted { kill(pid, SIGTERM) }
    }

    func restart() {
        let waiting = procs.values.filter(\.isRunning)
        let pids = Array(adopted.values)
        stop()
        DispatchQueue.global().async {
            for p in waiting { p.waitUntilExit() }
            for pid in pids {
                for _ in 0..<50 where kill(pid, 0) == 0 { usleep(100_000) }
            }
            DispatchQueue.main.async {
                self.adopted = [:]
                self.start()
            }
        }
    }

    // MARK: pid files: what we started survives a crash or a rebuild of this app

    private var runDir: URL { store.dir.appendingPathComponent("run") }

    private func adoptLeftovers() {
        for key in ["lunamoth", "freefall"] {
            let file = runDir.appendingPathComponent("\(key).pid")
            guard let text = try? String(contentsOf: file, encoding: .utf8), let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)),
                  kill(pid, 0) == 0, Self.command(of: pid).contains("\(key) serve")
            else {
                try? FileManager.default.removeItem(at: file)
                continue
            }
            adopted[key] = pid
        }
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

    private func writePid(_ key: String, _ pid: pid_t?) {
        try? FileManager.default.createDirectory(at: runDir, withIntermediateDirectories: true)
        let file = runDir.appendingPathComponent("\(key).pid")
        if let pid { try? String(pid).write(to: file, atomically: true, encoding: .utf8) }
        else { try? FileManager.default.removeItem(at: file) }
    }

    private func launch(_ key: String, _ exe: URL, _ args: [String], _ env: [String: String],
                        set: @escaping (ServiceState) -> Void) {
        let p = Process()
        p.executableURL = exe
        p.arguments = args
        p.currentDirectoryURL = store.repo
        p.environment = ProcessInfo.processInfo.environment.merging(env) { _, new in new }
        let log = store.logs.appendingPathComponent("\(key).log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        if let h = try? FileHandle(forWritingTo: log) {
            h.write(Data("\n--- \(Date()) \(exe.lastPathComponent) \(args.joined(separator: " "))\n".utf8))
            p.standardOutput = h
            p.standardError = h
        }
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self else { return }
                self.procs[key] = nil
                self.writePid(key, nil)
                let asked = self.stopping.remove(key) != nil
                set(asked || proc.terminationStatus == 0
                    ? .stopped
                    : .failed(T("退出码 \(proc.terminationStatus)，详见日志", "exit code \(proc.terminationStatus), see the log")))
                if self.procs.isEmpty { self.launched = nil }
            }
        }
        do {
            try p.run()
            procs[key] = p
            writePid(key, p.processIdentifier)
            set(.starting)
        } catch {
            set(.failed(error.localizedDescription))
        }
    }

    // MARK: watching

    private func poll() {
        let s = store.s
        probe("http://127.0.0.1:\(s.port)/v1/status") { [weak self] json in
            guard let self else { return }
            let was = self.character
            self.reap()
            if let json {
                self.character = self.mine("lunamoth") ? .running : .external
                self.name = json["name"] as? String ?? ""
                self.speaking = (json["speaking"] as? String) != nil
                if !was.isUp {
                    // Up (or found running from an earlier run): make sure it has today's settings.
                    self.lastLive = [:]
                    self.applyLive()
                    self.onCharacterUp?()
                }
            } else {
                self.speaking = false
                if was.isUp { self.character = self.mine("lunamoth") ? .starting : .stopped }
            }
        }
        probe("http://127.0.0.1:\(s.brainPort)/") { [weak self] json in
            // The brain speaks WebSocket only; any HTTP answer at all means it is listening.
            guard let self else { return }
            if json != nil {
                self.brain = self.mine("freefall") ? .running : .external
            } else if self.brain.isUp || self.brain == .stopped || self.brain == .needsKey {
                if self.mine("freefall") { self.brain = .starting }
                else { self.brain = self.store.plannerKeyMissing ? .needsKey : .stopped }
            }
        }
    }

    /// Forget adopted services that have exited.
    private func reap() {
        for (key, pid) in adopted where kill(pid, 0) != 0 {
            adopted[key] = nil
            writePid(key, nil)
        }
        if procs.isEmpty && adopted.isEmpty { launched = nil }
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

    // MARK: talking to the character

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
            ? "[joy] 你好呀，\(name.isEmpty ? "我在这儿" : "我是\(name)")。现在听得到吗？"
            : "[joy] Hi, \(name.isEmpty ? "it's me" : "I'm \(name)"). Can you hear me?"
        post("/v1/say", ["text": line, "interrupt": true])
    }
}
