// Character cards: the built-in pair (cards/vesper in the checkout) and the
// user's own in .lunamoth/cards. Imported cards are stored as Character Card V2
// JSON, whatever they came as (V2/V3 JSON, a spec-less OpenChara export, a flat
// V1 card, or a PNG with the card in its tEXt chunk), so they can be edited.
// Built-in cards are never changed: editing one saves a copy.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct CardEntry: Identifiable, Hashable {
    let id: String  // the value of PetSettings.cardPath
    let path: String
    let name: String
    let builtin: Bool
}

/// The fields the editor shows. Everything else in a card is kept as it was.
struct CardDraft: Equatable {
    var name = ""
    var tagline = ""
    var userName = ""
    var description = ""
    var personality = ""
    var scenario = ""
    var firstMes = ""
    var mesExample = ""
    var systemPrompt = ""
    var postHistory = ""

    init() {}

    init(data d: [String: Any]) {
        let chara = (d["extensions"] as? [String: Any])?["chara"] as? [String: Any] ?? [:]
        name = d["name"] as? String ?? ""
        tagline = chara["tagline"] as? String ?? ""
        userName = chara["user_name"] as? String ?? ""
        description = d["description"] as? String ?? ""
        personality = d["personality"] as? String ?? ""
        scenario = d["scenario"] as? String ?? ""
        firstMes = d["first_mes"] as? String ?? ""
        mesExample = d["mes_example"] as? String ?? ""
        systemPrompt = d["system_prompt"] as? String ?? ""
        postHistory = d["post_history_instructions"] as? String ?? ""
    }

    func apply(to data: [String: Any]) -> [String: Any] {
        var d = data
        d["name"] = name.trimmingCharacters(in: .whitespacesAndNewlines)
        d["description"] = description
        d["personality"] = personality
        d["scenario"] = scenario
        d["first_mes"] = firstMes
        d["mes_example"] = mesExample
        d["system_prompt"] = systemPrompt
        d["post_history_instructions"] = postHistory
        var ext = d["extensions"] as? [String: Any] ?? [:]
        var chara = ext["chara"] as? [String: Any] ?? [:]
        chara["tagline"] = tagline
        chara["user_name"] = userName
        ext["chara"] = chara
        d["extensions"] = ext
        return d
    }
}

final class CardLibrary: ObservableObject {
    @Published private(set) var entries: [CardEntry] = []
    @Published var error = ""
    let store: CharacterStore

    init(store: CharacterStore) {
        self.store = store
        refresh()
    }

    func refresh() {
        var out = [
            CardEntry(id: "builtin:zh", path: store.builtinCard(.zh), name: Self.name(store.builtinCard(.zh)) ?? "小荧", builtin: true),
            CardEntry(id: "builtin:en", path: store.builtinCard(.en), name: Self.name(store.builtinCard(.en)) ?? "Vesper", builtin: true),
        ]
        let files = (try? FileManager.default.contentsOfDirectory(at: store.cardsDir, includingPropertiesForKeys: nil)) ?? []
        for f in files.filter({ ["json", "png"].contains($0.pathExtension.lowercased()) })
            .sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending })
        {
            out.append(CardEntry(id: f.path, path: f.path, name: Self.name(f.path) ?? f.deletingPathExtension().lastPathComponent, builtin: false))
        }
        // A card chosen from elsewhere on disk (older settings) stays listed.
        let chosen = store.s.cardPath
        if !chosen.isEmpty, !out.contains(where: { $0.id == chosen }), FileManager.default.fileExists(atPath: chosen) {
            out.append(CardEntry(id: chosen, path: chosen, name: Self.name(chosen) ?? (chosen as NSString).lastPathComponent, builtin: false))
        }
        entries = out
    }

    var current: CardEntry? { entries.first { $0.id == store.s.cardPath } }

    // MARK: reading

    /// The whole card as V2: {"spec", "spec_version", "data"}.
    static func readV2(_ path: String) -> [String: Any]? {
        guard let raw = FileManager.default.contents(atPath: path) else { return nil }
        let json = path.lowercased().hasSuffix(".png") ? CardPreview.pngCard(raw) : raw
        guard let json, let obj = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return nil }
        return normalize(obj)
    }

    static func normalize(_ obj: [String: Any]) -> [String: Any]? {
        var data: [String: Any]
        if let d = obj["data"] as? [String: Any] {
            data = d  // V2, V3, or OpenChara's export without spec
        } else if obj["name"] != nil {
            data = obj  // V1: the fields at the top
        } else {
            return nil
        }
        guard let name = data["name"] as? String, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        for key in ["description", "personality", "scenario", "first_mes", "mes_example", "system_prompt", "post_history_instructions",
                    "creator_notes", "creator", "character_version"] where data[key] == nil
        {
            data[key] = ""
        }
        if data["alternate_greetings"] == nil { data["alternate_greetings"] = [String]() }
        if data["tags"] == nil { data["tags"] = [String]() }
        if data["extensions"] == nil { data["extensions"] = [String: Any]() }
        return ["spec": "chara_card_v2", "spec_version": "2.0", "data": data]
    }

    static func name(_ path: String) -> String? {
        (readV2(path)?["data"] as? [String: Any])?["name"] as? String
    }

    // MARK: writing

    /// A new file in .lunamoth/cards named after the card.
    private func newFile(for name: String) -> URL {
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        let base = safe.isEmpty ? "card" : safe
        var url = store.cardsDir.appendingPathComponent("\(base).json")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = store.cardsDir.appendingPathComponent("\(base) \(n).json")
            n += 1
        }
        return url
    }

    private func write(_ card: [String: Any], to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: card, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try FileManager.default.createDirectory(at: store.cardsDir, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    /// Copies a card file into the library as V2 JSON and selects it.
    func importCard(from url: URL) {
        error = ""
        guard let card = Self.readV2(url.path), let name = (card["data"] as? [String: Any])?["name"] as? String else {
            error = L("无法读取这张角色卡：需要 Character Card V1/V2/V3 的 JSON，或内嵌卡片数据的 PNG。",
                      "Cannot read this card: it must be Character Card V1/V2/V3 JSON, or a PNG with card data.")
            return
        }
        do {
            let dest = newFile(for: name)
            try write(card, to: dest)
            refresh()
            store.s.cardPath = dest.path
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Saves an edited card. Built-in cards (and a new card) go to a new file; returns its cardPath.
    @discardableResult
    func save(_ draft: CardDraft, editing entry: CardEntry?) -> Bool {
        error = ""
        guard !draft.name.trimmingCharacters(in: .whitespaces).isEmpty else {
            error = L("名称不能为空。", "The name is required.")
            return false
        }
        var card = entry.flatMap { Self.readV2($0.path) } ?? Self.normalize(["name": draft.name])!
        card["data"] = draft.apply(to: card["data"] as? [String: Any] ?? [:])
        do {
            let inPlace = entry.map { !$0.builtin && $0.path.hasPrefix(store.cardsDir.path) && $0.path.hasSuffix(".json") } ?? false
            let dest = inPlace ? URL(fileURLWithPath: entry!.path) : newFile(for: draft.name)
            try write(card, to: dest)
            refresh()
            store.s.cardPath = dest.path
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func delete(_ entry: CardEntry) {
        guard !entry.builtin, entry.path.hasPrefix(store.cardsDir.path) else { return }
        try? FileManager.default.trashItem(at: URL(fileURLWithPath: entry.path), resultingItemURL: nil)
        if store.s.cardPath == entry.id { store.s.cardPath = systemLang == .zh ? "builtin:zh" : "builtin:en" }
        refresh()
    }
}

// MARK: the editor

struct CardEditor: View {
    let entry: CardEntry?  // nil: a new card
    @EnvironmentObject var library: CardLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var draft = CardDraft()

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField(L("名称", "Name"), text: $draft.name)
                    TextField(L("简介", "Tagline"), text: $draft.tagline)
                    TextField(L("用户称呼", "User name"), text: $draft.userName, prompt: Text("{{user}}"))
                } footer: {
                    if entry?.builtin == true {
                        Footnote(L("内置角色卡不会被修改，保存后作为新角色卡添加到列表。",
                                   "Built-in cards are not changed: saving adds a new card to the list."))
                    }
                }
                field(L("开场白", "First message"), "first_mes", $draft.firstMes, 50)
                field(L("描述", "Description"), "description", $draft.description, 90)
                field(L("性格", "Personality"), "personality", $draft.personality, 40)
                field(L("场景", "Scenario"), "scenario", $draft.scenario, 40)
                field(L("系统提示词", "System prompt"), "system_prompt", $draft.systemPrompt, 90)
                field(L("对话示例", "Example dialogue"), "mes_example", $draft.mesExample, 90)
                field(L("历史后指令", "Post-history instructions"), "post_history_instructions", $draft.postHistory, 40)
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if !library.error.isEmpty { Text(library.error).foregroundStyle(.red).font(.callout) }
                Spacer()
                Button(L("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("保存", "Save")) { if library.save(draft, editing: entry) { dismiss() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(12)
        }
        .frame(width: 560, height: 640)
        .onAppear {
            library.error = ""
            if let entry, let d = CardLibrary.readV2(entry.path)?["data"] as? [String: Any] { draft = CardDraft(data: d) }
        }
    }

    private func field(_ title: String, _ key: String, _ text: Binding<String>, _ height: CGFloat) -> some View {
        Section {
            TextEditor(text: text).font(.body).frame(minHeight: height).scrollContentBackground(.hidden)
        } header: {
            HStack {
                Text(title)
                Spacer()
                Text(key).font(.caption.monospaced()).foregroundStyle(.tertiary)
            }
        }
    }
}
