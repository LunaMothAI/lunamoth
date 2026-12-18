// What the user sets in the Settings window. Plain settings live in a JSON file
// next to the checkout (<repo>/.lunamoth/settings.json, git-ignored); API keys
// live in the login Keychain, never in that file.

import Foundation
import Security

struct PetSettings: Codable, Equatable {
    // General
    var autoStart = true
    var olvDir = ""
    var port = 12393
    var brainPort = 8765
    // Character
    var cardPath = ""
    var userName = "你"
    var extraPrompt = ""
    var live2dModel = "mao_pro"
    // Models
    var plannerModel = "anthropic/claude-haiku-5.5"
    var decider = "local"
    var stt = "off"
    var sttLanguage = "zh"
    // Voice
    var ttsEngine = "fake"
    var ttsBaseURL = ""
    var ttsModel = ""
    var ttsVoice = ""
    // The pet window
    var petScale = "medium"
    var pinned = true
    var petX: Double? = nil
    var petY: Double? = nil
    /// Extra environment for both services (not in the UI; edit the JSON).
    var env: [String: String] = [:]

    static let scales: [(id: String, label: String, factor: CGFloat)] = [
        ("small", "小", 0.75), ("medium", "中", 1.0), ("large", "大", 1.3),
    ]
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

    @Published var s: PetSettings { didSet { if s != oldValue { save() } } }
    @Published var openRouterKey: String { didSet { if openRouterKey != oldValue { Keychain.set("openrouter", openRouterKey) } } }
    @Published var ttsKey: String { didSet { if ttsKey != oldValue { Keychain.set("tts", ttsKey) } } }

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
        openRouterKey = Keychain.get("openrouter")
        ttsKey = Keychain.get("tts")
        if s.olvDir.isEmpty, let repo {
            let guess = repo.deletingLastPathComponent().appendingPathComponent("upstream/Open-LLM-VTuber")
            if FileManager.default.fileExists(atPath: guess.path) { s.olvDir = guess.path }
        }
    }

    var logs: URL { dir.appendingPathComponent("logs") }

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
    var spec: String
    var greeting: String

    static func read(_ path: String) -> CardPreview? {
        guard !path.isEmpty, let data = FileManager.default.contents(atPath: path) else { return nil }
        let json: Data? = path.lowercased().hasSuffix(".png") ? pngCard(data) : data
        guard let json, let obj = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return nil }
        let d = obj["data"] as? [String: Any] ?? obj
        let spec = (obj["spec"] as? String).map { $0.replacingOccurrences(of: "chara_card_", with: "").uppercased() } ?? "V1"
        return CardPreview(
            name: d["name"] as? String ?? "?", spec: spec,
            greeting: (d["first_mes"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The base64 JSON in a PNG's `ccv3` or `chara` tEXt chunk.
    private static func pngCard(_ data: Data) -> Data? {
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
