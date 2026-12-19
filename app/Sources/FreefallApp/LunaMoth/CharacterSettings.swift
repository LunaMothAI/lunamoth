// LunaMoth inside Freefall: the character layer. Freefall does the work (screen,
// actions, models, keys, speech recognition, Live); LunaMoth adds a character
// card to the prompt, a Live2D pet with a speech bubble, and the voice that
// reads Freefall's `say` lines.
//
// Its settings live in <checkout>/.lunamoth/settings.json (git-ignored). The
// custom TTS endpoint's key is in the Keychain; the OpenAI key is Freefall's own.

import Foundation
import FreefallClient
import FreefallCore
import Security

let lunaMothVersion = "V1"

// MARK: interface language (the LunaMoth panes and the pet)

enum Lang: String { case zh, en }

/// The system's language, the default for the interface and for the built-in card.
var systemLang: Lang {
    (Locale.preferredLanguages.first ?? "en").lowercased().hasPrefix("zh") ? .zh : .en
}

/// The interface language right now (kept in step by CharacterStore).
var uiLang: Lang = systemLang

/// Pick the string for the interface language.
func L(_ zh: String, _ en: String) -> String { uiLang == .zh ? zh : en }

struct CharacterSettings: Codable, Equatable {
    var uiLanguage = "system"  // system | zh | en
    var port = 12393  // the LunaMoth service
    var olvDir = ""  // optional: an Open-LLM-VTuber checkout, for its models
    // Character card: "builtin:zh" / "builtin:en" or a file. "" (first launch) becomes the
    // built-in card in the system language.
    var cardPath = ""
    var userName = ""  // "" = the card's user_name
    var extraPrompt = ""
    var live2dModel = "hiyori"
    // Speech synthesis: fake | silent | macos-say | openai-compat
    var ttsEngine = "macos-say"
    var macVoice = ""  // "" = automatic (a Chinese voice for Chinese lines)
    var ttsService = "openai"  // openai-compat: openai | custom
    var openaiTTSModel = "gpt-4o-mini-tts"
    var openaiTTSVoice = "coral"
    var ttsBaseURL = ""
    var ttsModel = ""
    var ttsVoice = ""
    // The pet window
    var petVisible = true
    var petScale = "medium"
    var pinned = true
    var petX: Double? = nil
    var petY: Double? = nil
    /// Extra environment for the LunaMoth service.
    var env: [String: String] = [:]

    static var scales: [(id: String, label: String, factor: CGFloat)] {
        [("small", L("小", "Small"), 0.75), ("medium", L("中", "Medium"), 1.0), ("large", L("大", "Large"), 1.3)]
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

/// The custom TTS endpoint's key (Freefall keeps the provider keys).
enum LunaKeychain {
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

/// Where LunaMoth runs from: the checkout that holds this app (app/build/LunaMoth.app)
/// and its .venv, and the data folder <checkout>/.lunamoth.
enum LunaHome {
    static let repo: URL? = {
        var u = Bundle.main.bundleURL
        for _ in 0..<5 {
            u = u.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: u.appendingPathComponent(".venv/bin/lunamoth").path) { return u }
        }
        if let env = ProcessInfo.processInfo.environment["LUNAMOTH_REPO"] { return URL(fileURLWithPath: env) }
        return nil
    }()

    static let dir: URL = {
        let d = repo?.appendingPathComponent(".lunamoth")
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LunaMoth")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    static var logs: URL { dir.appendingPathComponent("logs") }
    static var personaFile: URL { dir.appendingPathComponent("persona.json") }

    static func bin(_ name: String) -> URL? {
        guard let repo else { return nil }
        let u = repo.appendingPathComponent(".venv/bin/\(name)")
        return FileManager.default.isExecutableFile(atPath: u.path) ? u : nil
    }

    /// Before anything else starts: Freefall's files go to .lunamoth/freefall, and the
    /// brain Freefall starts gets the character (LUNAMOTH_PERSONA) and the tap
    /// (FREEFALL_CHARACTER_TAP) through the environment it inherits.
    static func boot() {
        AppHome.root = dir.appendingPathComponent("freefall")
        try? FileManager.default.createDirectory(at: AppHome.logs, withIntermediateDirectories: true)
        let port = CharacterStore.load(dir.appendingPathComponent("settings.json")).port
        var env = AppHome.brainEnvironment
        env["LUNAMOTH_PERSONA"] = personaFile.path
        env["FREEFALL_CHARACTER_TAP"] = "ws://127.0.0.1:\(port)/v1/tap"
        for (k, v) in env { setenv(k, v, 1) }
    }
}

final class CharacterStore: ObservableObject {
    static let shared = CharacterStore()

    let dir = LunaHome.dir
    private var file: URL { dir.appendingPathComponent("settings.json") }

    @Published var s: CharacterSettings {
        didSet {
            uiLang = s.lang
            if s != oldValue { save() }
        }
    }
    /// The key of a custom OpenAI-compatible TTS endpoint.
    @Published var ttsKey: String { didSet { if ttsKey != oldValue { LunaKeychain.set("tts", ttsKey) } } }

    private init() {
        s = CharacterStore.load(LunaHome.dir.appendingPathComponent("settings.json"))
        ttsKey = LunaKeychain.get("tts")
        uiLang = s.lang
        // The card is always a named one: on first launch, the built-in card in the system language.
        if s.cardPath.isEmpty { s.cardPath = systemLang == .zh ? "builtin:zh" : "builtin:en" }
        try? FileManager.default.createDirectory(at: cardsDir, withIntermediateDirectories: true)
    }

    var repo: URL? { LunaHome.repo }
    var logs: URL { LunaHome.logs }
    func bin(_ name: String) -> URL? { LunaHome.bin(name) }

    /// Imported and edited cards.
    var cardsDir: URL { dir.appendingPathComponent("cards") }

    /// What the LunaMoth service is told about the voice, whichever engine is chosen.
    var tts: (engine: String, base: String, model: String, voice: String, key: String) {
        switch s.ttsEngine {
        case "macos-say":
            return ("macos-say", "", "", s.macVoice, "")
        case "openai-compat" where s.ttsService == "openai":
            return ("openai-compat", "https://api.openai.com/v1", s.openaiTTSModel, s.openaiTTSVoice,
                    KeychainStore.read(account: "OPENAI_API_KEY") ?? "")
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

    /// Environment for the checkout's tools.
    var toolEnv: [String: String] { s.env }

    /// Unknown or missing keys fall back to the defaults, so old files keep working.
    static func load(_ url: URL) -> CharacterSettings {
        let defaults = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(CharacterSettings()))) as? [String: Any] ?? [:]
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return CharacterSettings() }
        let merged = defaults.merging(saved) { _, new in new }
        guard let json = try? JSONSerialization.data(withJSONObject: merged) else { return CharacterSettings() }
        return (try? JSONDecoder().decode(CharacterSettings.self, from: json)) ?? CharacterSettings()
    }

    private func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(s) { try? data.write(to: file, options: .atomic) }
    }
}

/// Just enough of a character card to show who it is in Settings.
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
