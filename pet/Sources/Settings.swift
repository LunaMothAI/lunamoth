// What the user sets in the Settings window. Plain settings live in a JSON file
// next to the checkout (<repo>/.lunamoth/settings.json, git-ignored); API keys
// live in the login Keychain, never in that file.

import Foundation
import Security

let appVersion = "V1"

// MARK: interface language

enum Lang: String { case zh, en }

/// The system's language, the default for both the interface and the built-in card.
var systemLang: Lang {
    (Locale.preferredLanguages.first ?? "en").lowercased().hasPrefix("zh") ? .zh : .en
}

/// The interface language right now (kept in step with the settings by SettingsStore).
var uiLang: Lang = systemLang

/// Pick the string for the interface language.
func T(_ zh: String, _ en: String) -> String { uiLang == .zh ? zh : en }

struct PetSettings: Codable, Equatable {
    // General
    var uiLanguage = "system"  // system | zh | en
    var autoStart = true
    var olvDir = ""  // optional: an Open-LLM-VTuber checkout, for its models (not in the UI)
    var port = 12393
    var brainPort = 8765
    // Character card: "builtin:zh" / "builtin:en" or a file. "" (first launch) becomes the
    // built-in card in the system language.
    var cardPath = ""
    var userName = ""  // "" = the card's user_name
    var extraPrompt = ""
    var live2dModel = "hiyori"
    // Agent model: <plannerProvider>:<plannerModel>
    var plannerProvider = "openrouter"
    var plannerModel = "anthropic/claude-haiku-5.5"
    var compatBaseURL = "http://localhost:8000/v1"  // plannerProvider == openai-compatible
    var decider = "local"
    // Live mode (realtime speech model), passed as FREEFALL_LIVE_PROVIDER
    var liveProvider = "gemini-live:gemini-live-1"
    // Speech to text: off = the Freefall app's macOS on-device recognition
    var stt = "off"
    var sttLanguage = "zh"
    var whisperServerURL = "http://127.0.0.1:8178/v1"
    // Voice: fake | silent | macos-say | openai-compat
    var ttsEngine = "fake"
    var macVoice = ""  // "" = automatic (a Chinese voice for Chinese lines)
    var ttsService = "openai"  // openai-compat: openai | custom
    var openaiTTSModel = "gpt-4o-mini-tts"
    var openaiTTSVoice = "coral"
    // a custom OpenAI-compatible endpoint
    var ttsBaseURL = ""
    var ttsModel = ""
    var ttsVoice = ""
    // The pet window
    var petScale = "medium"
    var pinned = true
    var petX: Double? = nil
    var petY: Double? = nil
    /// Extra environment for both services (Settings > Advanced).
    var env: [String: String] = [:]

    static var scales: [(id: String, label: String, factor: CGFloat)] {
        [("small", T("小", "Small"), 0.75), ("medium", T("中", "Medium"), 1.0), ("large", T("大", "Large"), 1.3)]
    }

    var lang: Lang {
        switch uiLanguage {
        case "zh": return .zh
        case "en": return .en
        default: return systemLang
        }
    }
    var scaleFactor: CGFloat { Self.scales.first { $0.id == petScale }?.factor ?? 1 }
}

enum Keychain {
    static let service = "ai.lunamoth.pet"

    static func get(_ account: String) -> String {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: account, kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func set(_ account: String, _ value: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrLabel as String] = "LunaMoth · \(account)"
        SecItemAdd(add as CFDictionary, nil)
    }
}

final class SettingsStore: ObservableObject {
    /// The checkout this app was built from (pet/build/LunaMothPet.app sits inside it).
    let repo: URL?
    let dir: URL
    private var file: URL { dir.appendingPathComponent("settings.json") }

    @Published var s: PetSettings {
        didSet {
            uiLang = s.lang
            if s != oldValue { save() }
        }
    }
    /// API keys by provider id (Provider.all), kept in the Keychain.
    @Published private(set) var keys: [String: String] = [:]
    /// The key of a custom OpenAI-compatible TTS endpoint.
    @Published var ttsKey: String { didSet { if ttsKey != oldValue { Keychain.set("tts", ttsKey) } } }

    func key(_ provider: String) -> String { keys[provider] ?? "" }

    func setKey(_ provider: String, _ value: String) {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.set(provider, v)
        keys[provider] = v.isEmpty ? nil : v
    }

    init() {
        repo = SettingsStore.findRepo()
        if let repo {
            dir = repo.appendingPathComponent(".lunamoth")
        } else {
            dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("LunaMoth")
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        s = SettingsStore.load(dir.appendingPathComponent("settings.json"))
        ttsKey = Keychain.get("tts")
        for p in Provider.all {
            let v = Keychain.get(p.id)
            if !v.isEmpty { keys[p.id] = v }
        }
        uiLang = s.lang
        // The card is always a named one: on first launch, the built-in card in the system language.
        if s.cardPath.isEmpty { s.cardPath = systemLang == .zh ? "builtin:zh" : "builtin:en" }
        try? FileManager.default.createDirectory(at: cardsDir, withIntermediateDirectories: true)
    }

    /// Environment for the checkout's tools: the user's extra variables, and Freefall's
    /// on-device speech models kept in the data folder (not in ~/Library).
    var toolEnv: [String: String] {
        var e = s.env
        e["FREEFALL_MODELS_DIR"] = dir.appendingPathComponent("speech-models").path
        return e
    }

    /// Imported and edited cards.
    var cardsDir: URL { dir.appendingPathComponent("cards") }

    /// <provider>:<model>, as Freefall's --provider takes it.
    var plannerSpec: String { "\(s.plannerProvider):\(s.plannerModel.trimmingCharacters(in: .whitespaces))" }

    /// Providers whose key the current settings need, with what for.
    var neededKeys: [(provider: Provider, use: String, required: Bool)] {
        var out: [(Provider, String, Bool)] = []
        func need(_ id: String, _ use: String, required: Bool = true) {
            if let p = Provider.byID[id], !out.contains(where: { $0.0.id == id && $0.1 == use }) { out.append((p, use, required)) }
        }
        need(s.plannerProvider, T("Agent 模型", "Agent model"))
        if let v = LiveOption.byID[s.liveProvider]?.provider { need(v, T("Live 模式（可选）", "Live mode (optional)"), required: false) }
        if s.stt.hasPrefix("openai:") { need("openai", T("语音识别", "Speech recognition")) }
        if s.stt.hasPrefix("gemini:") { need("gemini", T("语音识别", "Speech recognition")) }
        if s.ttsEngine == "openai-compat" && s.ttsService == "openai" { need("openai", T("语音合成", "Speech synthesis")) }
        return out
    }

    /// The Agent cannot start without its model's key (a local OpenAI-compatible server needs none).
    var plannerKeyMissing: Bool { Provider.byID[s.plannerProvider] != nil && key(s.plannerProvider).isEmpty }

    var logs: URL { dir.appendingPathComponent("logs") }

    /// What the character service is told about her voice, whichever engine is chosen.
    var tts: (engine: String, base: String, model: String, voice: String, key: String) {
        switch s.ttsEngine {
        case "macos-say":
            return ("macos-say", "", "", s.macVoice, "")
        case "openai-compat" where s.ttsService == "openai":
            return ("openai-compat", "https://api.openai.com/v1", s.openaiTTSModel, s.openaiTTSVoice, key("openai"))
        case "openai-compat":
            return ("openai-compat", s.ttsBaseURL, s.ttsModel, s.ttsVoice, ttsKey)
        default:
            return (s.ttsEngine, "", "", "", "")
        }
    }

    /// The built-in card for a language: 小荧 / Vesper (cards/vesper/vesper.<lang>.json in the checkout).
    func builtinCard(_ lang: Lang) -> String {
        repo?.appendingPathComponent("cards/vesper/vesper.\(lang.rawValue).json").path ?? ""
    }

    /// The card file the services get.
    var cardFile: String {
        switch s.cardPath {
        case "", "builtin:zh": return builtinCard(.zh)
        case "builtin:en": return builtinCard(.en)
        default: return s.cardPath
        }
    }

    func bin(_ name: String) -> URL? {
        guard let repo else { return nil }
        let u = repo.appendingPathComponent(".venv/bin/\(name)")
        return FileManager.default.isExecutableFile(atPath: u.path) ? u : nil
    }

    private static func findRepo() -> URL? {
        var u = Bundle.main.bundleURL
        for _ in 0..<4 {
            u = u.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: u.appendingPathComponent(".venv/bin/lunamoth").path) { return u }
        }
        if let env = ProcessInfo.processInfo.environment["LUNAMOTH_REPO"] { return URL(fileURLWithPath: env) }
        return nil
    }

    /// Unknown or missing keys fall back to the defaults, so old files keep working.
    private static func load(_ url: URL) -> PetSettings {
        let defaults = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(PetSettings()))) as? [String: Any] ?? [:]
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return PetSettings() }
        let merged = defaults.merging(saved) { _, new in new }
        guard let json = try? JSONSerialization.data(withJSONObject: merged) else { return PetSettings() }
        return (try? JSONDecoder().decode(PetSettings.self, from: json)) ?? PetSettings()
    }

    private func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(s) { try? data.write(to: file, options: .atomic) }
    }
}

/// Just enough of a SillyTavern card to show who it is in Settings.
struct CardPreview {
    var name: String
    var tagline: String
    var greeting: String
    var userName: String

    static func read(_ path: String) -> CardPreview? {
        guard !path.isEmpty, let data = FileManager.default.contents(atPath: path) else { return nil }
        let json: Data? = path.lowercased().hasSuffix(".png") ? pngCard(data) : data
        guard let json, let obj = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return nil }
        let d = obj["data"] as? [String: Any] ?? obj
        let ext = d["extensions"] as? [String: Any] ?? [:]
        let chara = ext["chara"] as? [String: Any] ?? [:]
        let greeting = (d["first_mes"] as? String ?? "")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { line in
                let t = line.trimmingCharacters(in: .whitespaces)
                return !((t.hasPrefix("(") || t.hasPrefix("（")) && (t.hasSuffix(")") || t.hasSuffix("）")))
            }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return CardPreview(
            name: d["name"] as? String ?? "?",
            tagline: chara["tagline"] as? String ?? "",
            greeting: greeting,
            userName: chara["user_name"] as? String ?? "")
    }

    /// The base64 JSON in a PNG's `ccv3` or `chara` tEXt chunk.
    static func pngCard(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count > 8 else { return nil }
        var i = 8
        var found: [String: String] = [:]
        while i + 8 <= bytes.count {
            let len = Int(bytes[i]) << 24 | Int(bytes[i + 1]) << 16 | Int(bytes[i + 2]) << 8 | Int(bytes[i + 3])
            let type = String(bytes: bytes[(i + 4)..<(i + 8)], encoding: .ascii) ?? ""
            let start = i + 8, end = start + len
            guard end <= bytes.count else { break }
            if type == "tEXt", let zero = bytes[start..<end].firstIndex(of: 0) {
                let key = String(bytes: bytes[start..<zero], encoding: .isoLatin1) ?? ""
                found[key] = String(bytes: bytes[(zero + 1)..<end], encoding: .isoLatin1)
            }
            if type == "IEND" { break }
            i = end + 4
        }
        guard let b64 = found["ccv3"] ?? found["chara"] else { return nil }
        return Data(base64Encoded: b64)
    }
}

// MARK: macOS voices

/// The voices `say` has (name and locale), read once.
enum MacVoices {
    struct Voice: Hashable { let name: String; let locale: String }

    static let all: [Voice] = {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        p.arguments = ["-v", "?"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        let re = try! NSRegularExpression(pattern: #"^(.+?)\s+([a-z]{2,3}_[A-Za-z0-9]+)\s+#"#)
        return text.split(separator: "\n").compactMap { line in
            let l = String(line)
            guard let m = re.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)),
                  let n = Range(m.range(at: 1), in: l), let c = Range(m.range(at: 2), in: l)
            else { return nil }
            return Voice(name: l[n].trimmingCharacters(in: .whitespaces), locale: String(l[c]))
        }
    }()

    static func of(_ prefix: String) -> [Voice] { all.filter { $0.locale.hasPrefix(prefix) } }
}

// MARK: providers and their keys

struct Provider: Identifiable, Hashable {
    let id: String  // Keychain account and Freefall vendor name
    let title: String
    let env: String  // the variable Freefall and LunaMoth read
    let keysPage: String
    let prefix: String  // what a key usually starts with, as a placeholder

    static var all: [Provider] { [
        Provider(id: "openrouter", title: "OpenRouter", env: "OPENROUTER_API_KEY",
                 keysPage: "https://openrouter.ai/keys", prefix: "sk-or-"),
        Provider(id: "openai", title: "OpenAI", env: "OPENAI_API_KEY",
                 keysPage: "https://platform.openai.com/api-keys", prefix: "sk-"),
        Provider(id: "anthropic", title: "Anthropic", env: "ANTHROPIC_API_KEY",
                 keysPage: "https://console.anthropic.com/settings/keys", prefix: "sk-ant-"),
        Provider(id: "gemini", title: "Google Gemini", env: "GEMINI_API_KEY",
                 keysPage: "https://aistudio.google.com/apikey", prefix: "AIza"),
        Provider(id: "deepseek", title: "DeepSeek", env: "DEEPSEEK_API_KEY",
                 keysPage: "https://platform.deepseek.com/api_keys", prefix: "sk-"),
        Provider(id: "dashscope", title: T("阿里云百炼（DashScope）", "Alibaba Model Studio (DashScope)"),
                 env: "DASHSCOPE_API_KEY", keysPage: "https://bailian.console.aliyun.com/?apiKey=1", prefix: "sk-"),
    ] }
    static var byID: [String: Provider] { Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) }) }

    /// A request that succeeds only with a valid key, and costs nothing (a model list or key info).
    func checkRequest(_ key: String) -> URLRequest {
        var r: URLRequest
        switch id {
        case "openrouter": r = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/key")!)
        case "openai": r = URLRequest(url: URL(string: "https://api.openai.com/v1/models")!)
        case "anthropic":
            r = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models")!)
            r.setValue(key, forHTTPHeaderField: "x-api-key")
            r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            return r
        case "gemini":
            r = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models")!)
            r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            return r
        case "deepseek": r = URLRequest(url: URL(string: "https://api.deepseek.com/models")!)
        default: r = URLRequest(url: URL(string: "https://dashscope.aliyuncs.com/compatible-mode/v1/models")!)
        }
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return r
    }

    /// Checks a key with the provider. Calls back on the main queue: nil = valid, else the reason.
    func check(_ key: String, done: @escaping (String?) -> Void) {
        var req = checkRequest(key)
        req.timeoutInterval = 15
        URLSession(configuration: .ephemeral).dataTask(with: req) { _, resp, err in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let why: String? =
                err != nil ? T("无法连接：", "Cannot connect: ") + (err?.localizedDescription ?? "")
                : (200..<300).contains(code) ? nil
                : code == 401 || code == 403 ? T("密钥无效（HTTP \(code)）", "Invalid key (HTTP \(code))")
                : T("服务返回 HTTP \(code)", "The service returned HTTP \(code)")
            DispatchQueue.main.async { done(why) }
        }.resume()
    }
}

/// Agent model providers: the Keychain providers plus a local or self-hosted server.
enum AgentProviders {
    static var all: [(id: String, title: String)] {
        [("openrouter", "OpenRouter"), ("openai", "OpenAI"), ("anthropic", "Anthropic"), ("gemini", "Google Gemini"),
         ("deepseek", "DeepSeek"), ("openai-compatible", T("OpenAI 兼容接口（本地或自建）", "OpenAI-compatible (local or self-hosted)"))]
    }
    /// A model id to show as the field's placeholder.
    static func placeholder(_ id: String) -> String {
        switch id {
        case "openrouter": return "anthropic/claude-haiku-5.5"
        case "openai": return "gpt-6-luna"
        default: return T("模型 ID", "Model id")
        }
    }
}

/// Live mode's realtime models (Freefall's live backends).
struct LiveOption: Identifiable {
    let id: String  // the FREEFALL_LIVE_PROVIDER spec
    let title: String
    let provider: String
    let duplex: Bool  // listens while it speaks

    static let all: [LiveOption] = [
        LiveOption(id: "gemini-live:gemini-live-1", title: "Gemini Live", provider: "gemini", duplex: false),
        LiveOption(id: "gemini-duplex:gemini-live-duplex-1", title: "Gemini Live Duplex", provider: "gemini", duplex: true),
        LiveOption(id: "openai-realtime:gpt-realtime-2.1", title: "OpenAI Realtime (gpt-realtime-2.1)", provider: "openai", duplex: false),
        LiveOption(id: "qwen:qwen3.8-omni-flash-realtime", title: "Qwen Omni Realtime", provider: "dashscope", duplex: false),
    ]
    static var byID: [String: LiveOption] { Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) }) }
}
