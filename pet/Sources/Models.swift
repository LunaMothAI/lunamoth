// Live2D models in Settings: the catalog of Live2D's free samples and imported
// models, by way of `lunamoth live2d ... --json` (so the Python side owns the
// files and the app only shows them).

import Foundation

struct ModelRow: Identifiable, Equatable {
    let id: String
    let title: String
    let titleZh: String
    let note: String
    let noteZh: String
    let mb: Double
    let sample: Bool
    var installed: Bool

    var displayTitle: String { uiLang == .zh && titleZh != title ? "\(titleZh) \(title)" : title }
    var displayNote: String { T(noteZh, note) }
}

final class ModelStore: ObservableObject {
    @Published var rows: [ModelRow] = []
    /// id -> fraction done, while downloading
    @Published var progress: [String: Double] = [:]
    @Published var error = ""

    let store: SettingsStore
    init(store: SettingsStore) {
        self.store = store
        refresh()
    }

    func isInstalled(_ id: String) -> Bool { rows.first { $0.id == id }?.installed ?? false }

    func refresh(then: (() -> Void)? = nil) {
        run(["list"]) { [weak self] lines, _ in
            guard let self, let first = lines.first, let data = first.data(using: .utf8),
                  let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
            else { then?(); return }
            self.rows = list.map {
                ModelRow(
                    id: $0["id"] as? String ?? "?", title: $0["title"] as? String ?? "?",
                    titleZh: $0["title_zh"] as? String ?? "", note: $0["note"] as? String ?? "",
                    noteZh: $0["note_zh"] as? String ?? "", mb: $0["mb"] as? Double ?? 0,
                    sample: $0["sample"] as? Bool ?? false, installed: $0["installed"] as? Bool ?? false)
            }
            then?()
        }
    }

    func download(_ id: String, done: ((Bool) -> Void)? = nil) {
        guard progress[id] == nil else { return }
        progress[id] = 0
        error = ""
        run(["download", id], line: { [weak self] obj in
            if let d = obj["done"] as? Double, let n = obj["total"] as? Double, n > 0 { self?.progress[id] = d / n }
        }) { [weak self] lines, ok in
            guard let self else { return }
            self.progress[id] = nil
            if !ok { self.error = Self.message(lines) ?? T("下载失败", "Download failed") }
            self.refresh { done?(ok) }
        }
    }

    func importFolder(_ url: URL, done: ((String?) -> Void)? = nil) {
        error = ""
        run(["import", url.path]) { [weak self] lines, ok in
            guard let self else { return }
            let id = lines.compactMap { Self.json($0) }.first { $0["event"] as? String == "done" }?["id"] as? String
            if !ok { self.error = Self.message(lines) ?? T("导入失败", "Import failed") }
            self.refresh { done?(ok ? id : nil) }
        }
    }

    func remove(_ id: String) {
        run(["remove", id]) { [weak self] _, _ in self?.refresh() }
    }

    // MARK: running the CLI

    private static func json(_ line: String) -> [String: Any]? {
        line.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    private static func message(_ lines: [String]) -> String? {
        lines.compactMap { json($0) }.first { $0["event"] as? String == "error" }?["message"] as? String
    }

    private func run(_ args: [String], line: (([String: Any]) -> Void)? = nil,
                     done: @escaping ([String], Bool) -> Void) {
        guard let exe = store.bin("lunamoth") else {
            error = T("找不到 .venv/bin/lunamoth", "Cannot find .venv/bin/lunamoth")
            done([], false)
            return
        }
        runTool(exe, ["live2d"] + args + ["--json", "--home", store.dir.path], env: store.toolEnv,
                line: { text in if let obj = Self.json(text) { line?(obj) } }) { lines, status in done(lines, status == 0) }
    }
}

// MARK: running the command-line tools

/// Runs one of the checkout's tools with the settings' extra environment; calls back on the main queue
/// with each output line as it comes, then all lines and the exit status.
func runTool(_ exe: URL, _ args: [String], env extra: [String: String],
             line: ((String) -> Void)? = nil, done: @escaping ([String], Int32) -> Void) {
    let p = Process()
    p.executableURL = exe
    p.arguments = args
    p.environment = ProcessInfo.processInfo.environment.merging(extra) { _, new in new }
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    var buffer = Data()
    var lines: [String] = []
    out.fileHandleForReading.readabilityHandler = { h in
        let chunk = h.availableData
        guard !chunk.isEmpty else { return }
        buffer.append(chunk)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let text = String(decoding: buffer[..<nl], as: UTF8.self)
            buffer.removeSubrange(...nl)
            DispatchQueue.main.async {
                lines.append(text)
                line?(text)
            }
        }
    }
    p.terminationHandler = { proc in
        out.fileHandleForReading.readabilityHandler = nil
        let rest = String(decoding: buffer + out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        DispatchQueue.main.async {
            lines += rest.split(separator: "\n").map(String.init)
            done(lines, proc.terminationStatus)
        }
    }
    do { try p.run() } catch { DispatchQueue.main.async { done([], -1) } }
}

/// OpenRouter's public model list, filtered to models that take images and call tools
/// (`freefall models`; no key is sent).
final class ModelCatalog: ObservableObject {
    struct Entry: Identifiable, Hashable { let id: String; let name: String; let tested: Bool }
    @Published var entries: [Entry] = []
    @Published var loading = false
    @Published var error = ""
    @Published var fetched = ""
    let store: SettingsStore
    init(store: SettingsStore) { self.store = store }

    func load(refresh: Bool = false) {
        guard !loading, let exe = store.bin("freefall") else { return }
        loading = true
        error = ""
        var args = ["models", "--provider", "openrouter", "--vision", "--tools", "--json"]
        if refresh { args.append("--refresh") }
        runTool(exe, args, env: store.toolEnv) { [weak self] lines, status in
            guard let self else { return }
            self.loading = false
            let text = lines.joined(separator: "\n")
            guard status == 0, let obj = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  let models = obj["models"] as? [[String: Any]]
            else {
                self.error = T("无法获取模型列表", "Could not load the model list")
                return
            }
            self.fetched = obj["fetched_at"] as? String ?? ""
            self.entries = models.compactMap { m in
                guard let id = m["id"] as? String else { return nil }
                return Entry(id: id, name: m["name"] as? String ?? id, tested: m["tested"] as? Bool ?? false)
            }
        }
    }
}

/// Freefall's on-device speech models (`freefall speech-model status|install`).
final class SpeechModels: ObservableObject {
    @Published var status: [String: String] = [:]  // spec -> ready | missing
    @Published var note = ""  // unavailable | needs-runtime | ""
    @Published var installing: String?
    @Published var progress = 0.0
    @Published var error = ""
    let store: SettingsStore
    init(store: SettingsStore) { self.store = store }

    func refresh() {
        guard let exe = store.bin("freefall") else { return }
        runTool(exe, ["speech-model", "status"], env: store.toolEnv) { [weak self] lines, _ in
            guard let self else { return }
            var got: [String: String] = [:]
            self.note = ""
            for l in lines {
                let parts = l.split(separator: " ").map(String.init)
                if parts.count == 2 { got[parts[0]] = parts[1] } else if parts.count == 1 { self.note = parts[0] }
            }
            self.status = got
        }
    }

    func install(_ spec: String) {
        guard installing == nil, let exe = store.bin("freefall") else { return }
        installing = spec
        progress = 0
        error = ""
        runTool(exe, ["speech-model", "install", spec], env: store.toolEnv, line: { [weak self] l in
            if l.hasPrefix("progress "), let v = Double(l.dropFirst(9)) { self?.progress = v }
            if l.hasPrefix("error ") { self?.error = String(l.dropFirst(6)) }
        }) { [weak self] _, _ in
            self?.installing = nil
            self?.refresh()
        }
    }
}
