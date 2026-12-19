// LunaMoth's panes in Freefall's Settings window: Character, Live2D and LunaMoth,
// plus the speech synthesis section of the Voice pane. Freefall's own panes keep
// the models, API keys, speech recognition, Live mode, safety and shortcuts.
// Strings follow the LunaMoth interface language (L(zh, en)).

import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct Footnote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

struct StateLabel: View {
    let state: ServiceState
    var color: Color {
        switch state {
        case .running, .external: return .green
        case .starting, .downloading: return .yellow
        case .failed: return .orange
        case .stopped: return Color.secondary.opacity(0.5)
        }
    }
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(state.label).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
        }
    }
}

func choosePath(directory: Bool, types: [UTType] = [], near: String = "", prompt: String? = nil) -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = directory
    panel.canChooseFiles = !directory
    if !types.isEmpty { panel.allowedContentTypes = types }
    if let prompt { panel.message = prompt }
    if !near.isEmpty { panel.directoryURL = URL(fileURLWithPath: near).deletingLastPathComponent() }
    NSApp.activate(ignoringOtherApps: true)
    return panel.runModal() == .OK ? panel.url : nil
}

// MARK: Character

struct CharacterPane: View {
    @ObservedObject var store = CharacterStore.shared
    @StateObject var cards = CardLibrary(store: .shared)
    @State private var editing: CardEntry?
    @State private var creating = false
    @State private var confirmDelete: CardEntry?

    var body: some View {
        let card = CardPreview.read(store.cardFile)
        Form {
            Section {
                Picker(L("角色卡", "Card"), selection: $store.s.cardPath) {
                    ForEach(cards.entries.filter(\.builtin)) { e in Text(e.name).tag(e.id) }
                    let own = cards.entries.filter { !$0.builtin }
                    if !own.isEmpty {
                        Divider()
                        ForEach(own) { e in Text(e.name).tag(e.id) }
                    }
                }
                if let card {
                    if !card.tagline.isEmpty { LabeledContent(L("简介", "Tagline"), value: card.tagline) }
                    if !card.greeting.isEmpty {
                        LabeledContent(L("开场白", "First message")) {
                            Text(card.greeting).foregroundStyle(.secondary).lineLimit(3).multilineTextAlignment(.trailing)
                        }
                    }
                } else {
                    Footnote(L("无法读取所选角色卡。", "Cannot read the selected card.")).foregroundStyle(.orange)
                }
                HStack {
                    Button(L("编辑…", "Edit…")) { editing = cards.current }.disabled(cards.current == nil)
                    Button(L("新建…", "New…")) { creating = true }
                    Button(L("导入…", "Import…")) {
                        if let url = choosePath(directory: false, types: [.json, .png],
                                                prompt: L("选择角色卡（.json 或 .png）", "Choose a character card (.json or .png)")) {
                            cards.importCard(from: url)
                        }
                    }
                    Spacer()
                    Menu {
                        Button(L("在 Finder 中显示", "Show in Finder")) {
                            if let c = cards.current { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: c.path)]) }
                        }
                        Button(L("删除…", "Delete…"), role: .destructive) { confirmDelete = cards.current }
                            .disabled(cards.current?.builtin != false)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
                if !cards.error.isEmpty { Footnote(cards.error).foregroundStyle(.orange) }
            } header: {
                Text(L("角色卡", "Character card"))
            } footer: {
                Footnote(L("格式：Character Card V2 JSON。导入时接受 V1/V2/V3 JSON 与 PNG，保存为 V2 JSON。读取字段：description、personality、scenario、first_mes、mes_example、system_prompt、post_history_instructions，以及常驻（constant）世界书条目。",
                           "Format: Character Card V2 JSON. Import accepts V1/V2/V3 JSON and PNG, saved as V2 JSON. Fields used: description, personality, scenario, first_mes, mes_example, system_prompt, post_history_instructions, and constant world book entries."))
            }
            Section {
                TextField(L("用户称呼", "User name"), text: $store.s.userName,
                          prompt: Text(card?.userName.isEmpty == false ? card!.userName : "{{user}}"))
            } footer: {
                Footnote(L("替换卡片中的 {{user}}。留空时使用卡片的 user_name。", "Replaces {{user}} in the card. Empty: the card's user_name."))
            }
            Section {
                TextEditor(text: $store.s.extraPrompt)
                    .font(.body)
                    .frame(minHeight: 90)
                    .scrollContentBackground(.hidden)
            } header: {
                Text(L("附加提示词", "Additional prompt"))
            } footer: {
                Footnote(L("提示词顺序：角色卡 → 附加提示词 → Freefall 系统提示词。更改在下一次模型调用时生效。",
                           "Prompt order: card → additional prompt → Freefall's system prompt. Changes apply from the next model call."))
            }
        }
        .sheet(item: $editing) { e in CardEditor(entry: e).environmentObject(cards) }
        .sheet(isPresented: $creating) { CardEditor(entry: nil).environmentObject(cards) }
        .confirmationDialog(L("删除这张角色卡？", "Delete this card?"), isPresented: Binding(
            get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button(L("移到废纸篓", "Move to Trash"), role: .destructive) {
                if let e = confirmDelete { cards.delete(e) }
                confirmDelete = nil
            }
        } message: {
            Text(confirmDelete?.name ?? "")
        }
        .onAppear { cards.refresh() }
    }
}

// MARK: Live2D

struct Live2DPane: View {
    @ObservedObject var store = CharacterStore.shared
    @ObservedObject var models = CharacterService.shared.models
    @State private var confirmRemove: String?

    var body: some View {
        Form {
            Section {
                ForEach(models.rows) { row in ModelRowView(row: row, confirmRemove: $confirmRemove, store: store, models: models) }
            } header: {
                Text(L("Live2D 模型", "Live2D model"))
            } footer: {
                HStack(spacing: 4) {
                    Footnote(L("样例模型按需从 Live2D 官方下载。", "Sample models are downloaded from Live2D on demand."))
                    Link(L("Live2D 免费素材许可", "Free Material License"),
                         destination: URL(string: "https://www.live2d.com/eula/live2d-free-material-license-agreement_en.html")!)
                        .font(.footnote)
                }
            }
            Section {
                HStack {
                    Button(L("导入模型…", "Import Model…")) {
                        if let url = choosePath(directory: true,
                                                prompt: L("选择包含 .model3.json 的模型文件夹", "Choose the folder with the .model3.json")) {
                            models.importFolder(url) { id in if let id { store.s.live2dModel = id } }
                        }
                    }
                    Spacer()
                    Button(L("在 Finder 中显示", "Show in Finder")) {
                        let dir = store.dir.appendingPathComponent("live2d-models")
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(dir)
                    }
                }
                if !models.error.isEmpty { Footnote(models.error).foregroundStyle(.orange) }
            } footer: {
                Footnote(L("支持 Cubism 3/4/5 模型（包含 .model3.json 的文件夹），导入时复制该文件夹。",
                           "Cubism 3/4/5 models (a folder with a .model3.json). Importing copies the folder."))
            }
        }
        .onAppear { models.refresh() }
        .confirmationDialog(L("移除这个模型？", "Remove this model?"), isPresented: Binding(
            get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } })) {
            Button(L("移除", "Remove"), role: .destructive) {
                if let id = confirmRemove { models.remove(id) }
                confirmRemove = nil
            }
        } message: {
            Text(L("将删除本机上的模型文件。样例模型可重新下载。", "The model's files are deleted. Samples can be downloaded again."))
        }
    }
}

struct ModelRowView: View {
    let row: ModelRow
    @Binding var confirmRemove: String?
    @ObservedObject var store: CharacterStore
    @ObservedObject var models: ModelStore

    var selected: Bool { store.s.live2dModel == row.id }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(row.installed ? 0.8 : 0.3))
                .font(.title3)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.displayTitle)
                Text((row.sample ? L("Live2D 样例", "Live2D sample") : L("已导入", "Imported"))
                     + (row.mb > 0 ? "  ·  " + String(format: "%.1f MB", row.mb) : ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let p = models.progress[row.id] {
                ProgressView(value: p).frame(width: 80)
            } else if !row.installed {
                Button(L("下载", "Download")) { models.download(row.id) }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if row.installed { store.s.live2dModel = row.id }
            else { models.download(row.id) { ok in if ok { store.s.live2dModel = row.id } } }
        }
        .contextMenu {
            if row.installed {
                Button(L("使用此模型", "Use This Model")) { store.s.live2dModel = row.id }
                Button(L("移除…", "Remove…"), role: .destructive) { confirmRemove = row.id }.disabled(selected)
            } else {
                Button(L("下载", "Download")) { models.download(row.id) }
            }
        }
    }
}

// MARK: Speech synthesis (in Freefall's Voice pane)

struct CharacterVoiceSection: View {
    @ObservedObject var store = CharacterStore.shared
    @ObservedObject var service = CharacterService.shared
    let openAIKeySet: Bool

    static let openaiVoices = ["alloy", "ash", "ballad", "coral", "echo", "fable", "nova", "onyx", "sage", "shimmer", "verse"]
    static let openaiTTSModels = ["gpt-4o-mini-tts", "tts-1", "tts-1-hd"]

    var body: some View {
        Section {
            Picker(L("引擎", "Engine"), selection: $store.s.ttsEngine) {
                Text(L("macOS 语音（say）", "macOS speech (say)")).tag("macos-say")
                Text(L("OpenAI 兼容接口", "OpenAI-compatible API")).tag("openai-compat")
                Divider()
                Text(L("占位音", "Placeholder tone")).tag("fake")
                Text(L("无声音", "None")).tag("silent")
            }
            switch store.s.ttsEngine {
            case "macos-say":
                Picker(L("音色", "Voice"), selection: $store.s.macVoice) {
                    Text(L("自动", "Automatic")).tag("")
                    Section(L("中文", "Chinese")) {
                        ForEach(MacVoices.of("zh"), id: \.self) { v in Text("\(v.name)  (\(v.locale))").tag(v.name) }
                    }
                    Section(L("英文", "English")) {
                        ForEach(MacVoices.of("en"), id: \.self) { v in Text("\(v.name)  (\(v.locale))").tag(v.name) }
                    }
                }
                Footnote(L("自动：含中文的句子使用中文音色，其余使用系统默认音色。", "Automatic: lines with Chinese use a Chinese voice, others the system voice."))
            case "openai-compat":
                Picker(L("服务", "Service"), selection: $store.s.ttsService) {
                    Text("OpenAI").tag("openai")
                    Text(L("自定义地址", "Custom endpoint")).tag("custom")
                }
                if store.s.ttsService == "openai" {
                    Picker(L("模型", "Model"), selection: $store.s.openaiTTSModel) {
                        ForEach(Self.openaiTTSModels, id: \.self) { Text($0).tag($0) }
                    }
                    Picker(L("音色", "Voice"), selection: $store.s.openaiTTSVoice) {
                        ForEach(Self.openaiVoices, id: \.self) { Text($0).tag($0) }
                    }
                    if !openAIKeySet {
                        Footnote(L("需要 OpenAI API 密钥（设置 > Models）。", "Needs an OpenAI API key (Settings > Models).")).foregroundStyle(.orange)
                    }
                } else {
                    TextField(L("接口地址", "Base URL"), text: $store.s.ttsBaseURL, prompt: Text("https://…/v1"))
                    TextField(L("模型", "Model"), text: $store.s.ttsModel)
                    TextField(L("音色", "Voice"), text: $store.s.ttsVoice)
                    SecureField(L("API 密钥", "API key"), text: $store.ttsKey, prompt: Text(L("可选", "Optional")))
                    Footnote(L("需要实现 POST /audio/speech。", "Must implement POST /audio/speech."))
                }
            case "fake":
                Footnote(L("不调用语音服务，按文字长度生成提示音并驱动口型。", "Calls no speech service; plays a tone sized to the text and drives lip sync."))
            default:
                EmptyView()
            }
            LabeledContent(L("试听", "Test")) {
                Button(L("播放一句", "Play a Line")) { service.preview() }.disabled(!service.state.isUp)
            }
        } header: {
            Text(L("语音合成（角色）", "Speech synthesis (character)"))
        } footer: {
            Footnote(L("角色用这里的声音朗读 Freefall 的回复，并驱动口型。更改立即生效。Live 模式下由实时模型发声。",
                       "The character reads Freefall's replies in this voice and moves her mouth with it. Changes apply at once. In Live mode the realtime model speaks."))
        }
    }
}

// MARK: LunaMoth (service, language, files)

struct LunaMothPane: View {
    @ObservedObject var store = CharacterStore.shared
    @ObservedObject var service = CharacterService.shared
    @State private var envText = ""

    var body: some View {
        Form {
            Section {
                LabeledContent(L("LunaMoth 服务", "LunaMoth service")) { StateLabel(state: service.state) }
                HStack {
                    Button(L("打开日志", "Open Logs")) { NSWorkspace.shared.open(store.logs) }
                    Spacer()
                    if service.state.isUp || service.state == .starting {
                        Button(L("重启", "Restart")) { service.restart() }.disabled(!service.ours)
                        Button(L("停止", "Stop")) { service.stop() }.disabled(!service.ours)
                    } else {
                        Button(L("启动", "Start")) { service.start() }
                    }
                }
            } header: {
                Text(L("服务", "Service"))
            } footer: {
                Footnote(L("提供桌宠页面、Live2D 与语音合成（lunamoth serve，端口 \(store.s.port)）。",
                           "Serves the pet's page, Live2D and speech synthesis (lunamoth serve, port \(store.s.port))."))
            }
            Section {
                Picker(L("界面语言", "Language"), selection: $store.s.uiLanguage) {
                    Text(L("跟随系统", "System")).tag("system")
                    Text("中文").tag("zh")
                    Text("English").tag("en")
                }
            } footer: {
                Footnote(L("用于 LunaMoth 的设置页和桌宠。", "Used by LunaMoth's settings panes and the pet."))
            }
            Section(L("高级", "Advanced")) {
                LabeledContent(L("端口", "Port")) {
                    TextField("", value: $store.s.port, format: .number.grouping(.never)).frame(width: 80)
                }
                if service.needsRestart {
                    HStack {
                        Footnote(L("端口更改在重启服务后生效，Freefall 下次启动 Agent 时使用新端口。",
                                   "A new port applies after a service restart; Freefall's next Agent start uses it."))
                        Spacer()
                        Button(L("重启", "Restart")) { service.restart() }
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("环境变量", "Environment variables"))
                    TextEditor(text: $envText)
                        .font(.body.monospaced())
                        .frame(minHeight: 50)
                        .scrollContentBackground(.hidden)
                        .onChange(of: envText) { _, t in store.s.env = Self.parse(t) }
                    Footnote(L("每行一个 NAME=value，传给 LunaMoth 服务。", "One NAME=value per line, passed to the LunaMoth service."))
                }
                LabeledContent(L("数据目录", "Data folder")) {
                    Button(L("在 Finder 中显示", "Show in Finder")) { NSWorkspace.shared.open(store.dir) }
                }
                LabeledContent(L("版本", "Version"), value: "LunaMoth \(lunaMothVersion)")
            }
        }
        .onAppear { envText = store.s.env.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n") }
    }

    static func parse(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let l = line.trimmingCharacters(in: .whitespaces)
            guard !l.hasPrefix("#"), let eq = l.firstIndex(of: "="), eq != l.startIndex else { continue }
            out[String(l[..<eq]).trimmingCharacters(in: .whitespaces)] = String(l[l.index(after: eq)...])
        }
        return out
    }
}
