// The Settings window: toolbar tabs (General, Character, Appearance, Model & Voice)
// with grouped forms, like System Settings panes. Changes save as you type; if
// the services are running, a line at the top offers to restart them so the
// change applies. Every string is in Chinese and English (T(zh, en)).

import AppKit
import Combine
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

final class SettingsWindowController: NSWindowController {
    private var tabs: NSTabViewController!
    private var titles: [(String, String)] = []
    private var watch: AnyCancellable?

    convenience init(store: SettingsStore, services: Services, models: ModelStore) {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.canPropagateSelectedChildViewControllerTitle = true
        var titles: [(String, String)] = []
        func tab<V: View>(_ zh: String, _ en: String, _ symbol: String, _ view: V) {
            let host = NSHostingController(
                rootView: view.environmentObject(store).environmentObject(services).environmentObject(models))
            host.sizingOptions = .preferredContentSize
            let item = NSTabViewItem(viewController: host)
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: en)
            tabs.addTabViewItem(item)
            titles.append((zh, en))
        }
        tab("通用", "General", "gearshape", GeneralPane())
        tab("角色", "Character", "person.crop.square", CharacterPane())
        tab("形象", "Appearance", "figure.stand", AppearancePane())
        tab("模型与语音", "Model & Voice", "waveform.and.mic", ModelVoicePane())

        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        self.init(window: window)
        self.tabs = tabs
        self.titles = titles
        relabel()
        window.center()
        // The interface language can change while the window is open.
        watch = store.$s.map(\.uiLanguage).removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.relabel() } }
    }

    private func relabel() {
        for (item, (zh, en)) in zip(tabs.tabViewItems, titles) {
            item.label = T(zh, en)
            item.viewController?.title = T(zh, en)
        }
        window?.title = tabs.tabViewItems[tabs.selectedTabViewItemIndex].label
    }

    func show(tab: Int? = nil) {
        if let tab, tab < tabs.tabViewItems.count { tabs.selectedTabViewItemIndex = tab }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        // Open with nothing selected, like System Settings (SwiftUI would focus the first field).
        DispatchQueue.main.async { self.window?.makeFirstResponder(nil) }
    }
}

// MARK: shared bits

private let paneWidth: CGFloat = 520

private extension View {
    func pane() -> some View {
        formStyle(.grouped).frame(width: paneWidth).fixedSize(horizontal: false, vertical: true)
    }
}

struct RestartNotice: View {
    @EnvironmentObject var services: Services
    var body: some View {
        if services.needsRestart {
            Section {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.clockwise.circle.fill").foregroundStyle(.secondary).font(.title3)
                    Text(T("端口或大脑的模型改了，重启后生效", "New ports or brain model: restart to apply"))
                    Spacer()
                    Button(T("重启服务", "Restart")) { services.restart() }
                }
            }
        }
    }
}

struct StateLabel: View {
    let state: ServiceState
    var color: Color {
        switch state {
        case .running, .external: return .green
        case .starting, .downloading: return .yellow
        case .needsKey, .failed: return .orange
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

struct PathField: View {
    let title: String
    @Binding var path: String
    var directory = false
    var types: [UTType] = []
    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                if path.isEmpty {
                    Text(T("未选择", "None")).foregroundStyle(.tertiary)
                } else {
                    Label {
                        Text((path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                    } icon: {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 16, height: 16)
                    }
                    .foregroundStyle(.secondary)
                    .help((path as NSString).abbreviatingWithTildeInPath)
                    .onTapGesture(count: 2) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                }
                Button(T("选择…", "Choose…")) {
                    if let url = choosePath(directory: directory, types: types, near: path) { path = url.path }
                }
                if !path.isEmpty {
                    Button { path = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless).foregroundStyle(.tertiary).help(T("清除", "Clear"))
                }
            }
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

struct Footnote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

// MARK: General

struct GeneralPane: View {
    @EnvironmentObject var store: SettingsStore
    @EnvironmentObject var services: Services
    @State private var loginItem = SMAppService.mainApp.status == .enabled
    @State private var loginError = ""

    var body: some View {
        Form {
            RestartNotice()
            Section(T("服务", "Services")) {
                LabeledContent(T("角色服务", "Character")) { StateLabel(state: services.character) }
                LabeledContent(T("Freefall 大脑", "Freefall brain")) { StateLabel(state: services.brain) }
                HStack {
                    Button(T("打开日志", "Open Logs")) { NSWorkspace.shared.open(store.logs) }
                    Spacer()
                    if services.anyUp {
                        Button(T("重启", "Restart")) { services.restart() }.disabled(!services.ours)
                        Button(T("停止", "Stop")) { services.stop() }.disabled(!services.ours)
                    } else {
                        Button(T("启动", "Start")) { services.start() }.keyboardShortcut(.defaultAction)
                    }
                }
            }
            Section {
                Picker(T("语言", "Language"), selection: $store.s.uiLanguage) {
                    Text(T("跟随系统", "System")).tag("system")
                    Text("中文").tag("zh")
                    Text("English").tag("en")
                }
                Toggle(T("打开 LunaMoth 时自动启动服务", "Start the services when LunaMoth opens"), isOn: $store.s.autoStart)
                Toggle(T("登录时打开 LunaMoth", "Open LunaMoth at login"), isOn: $loginItem)
                    .onChange(of: loginItem) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            loginError = ""
                        } catch {
                            loginError = error.localizedDescription
                            loginItem = SMAppService.mainApp.status == .enabled
                        }
                    }
                if !loginError.isEmpty { Footnote(loginError) }
            } footer: {
                Footnote(T("切换语言不会更换角色卡。", "Changing the language does not change the character card."))
            }
            Section {
                TextField(T("角色服务端口", "Character port"), value: $store.s.port, format: .number.grouping(.never))
                TextField(T("大脑端口", "Brain port"), value: $store.s.brainPort, format: .number.grouping(.never))
            } header: {
                Text(T("高级", "Advanced"))
            } footer: {
                Footnote("LunaMoth \(appVersion)" + (store.repo.map { "  ·  " + ($0.path as NSString).abbreviatingWithTildeInPath } ?? ""))
            }
        }
        .pane()
    }
}

// MARK: Character

struct CharacterPane: View {
    @EnvironmentObject var store: SettingsStore

    /// The picker's value: default / builtin:zh / builtin:en / custom.
    private var choice: Binding<String> {
        Binding(
            get: { ["", "builtin:zh", "builtin:en"].contains(store.s.cardPath) ? store.s.cardPath : "custom" },
            set: { v in
                if v == "custom" {
                    if let url = choosePath(directory: false, types: [.json, .png], near: store.cardFile,
                                            prompt: T("选择一张角色卡（.json 或 .png）", "Choose a character card (.json or .png)")) {
                        store.s.cardPath = url.path
                    }
                } else {
                    store.s.cardPath = v
                }
            })
    }

    var body: some View {
        let card = CardPreview.read(store.cardFile)
        Form {
            Section {
                Picker(T("角色卡", "Card"), selection: choice) {
                    Text(T("默认（跟随系统语言）", "Default (system language)")).tag("")
                    Divider()
                    Text("小荧").tag("builtin:zh")
                    Text("Vesper").tag("builtin:en")
                    Divider()
                    Text(choice.wrappedValue == "custom" ? (store.s.cardPath as NSString).lastPathComponent : T("其他卡片…", "Other card…"))
                        .tag("custom")
                }
                if let card {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(card.name).font(.headline)
                        if !card.tagline.isEmpty { Text(card.tagline).foregroundStyle(.secondary) }
                    }
                    if !card.greeting.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(T("开场白", "Greeting"))
                            Text(card.greeting).foregroundStyle(.secondary).lineLimit(3)
                        }
                    }
                } else {
                    Footnote(T("读不出这张卡。支持 .json 和 .png 角色卡（兼容 SillyTavern）。",
                               "Cannot read this card. JSON and PNG character cards work (SillyTavern compatible)."))
                }
                TextField(T("你的称呼", "Your name"), text: $store.s.userName,
                          prompt: Text(card?.userName.isEmpty == false ? card!.userName : T("你", "you")))
            } header: {
                Text(T("角色卡", "Character card"))
            } footer: {
                Footnote(T("卡片里的 {{user}} 会换成你的称呼；留空时用卡片自己的叫法。",
                           "{{user}} in the card becomes your name; leave it empty to use the card's own."))
            }
            Section {
                TextEditor(text: $store.s.extraPrompt)
                    .font(.body)
                    .frame(minHeight: 110)
                    .scrollContentBackground(.hidden)
                    .overlay(alignment: .topLeading) {
                        if store.s.extraPrompt.isEmpty {
                            Text(T("例如：回答尽量简短；做事前先用一句话告诉我你打算怎么做。",
                                   "For example: keep answers short; say in one line what you will do before doing it."))
                                .foregroundStyle(.tertiary).padding(.leading, 5).allowsHitTesting(false)
                        }
                    }
            } header: {
                Text(T("附加 Prompt", "Extra prompt"))
            } footer: {
                Footnote(T("给模型的提示词依次是：角色卡 → 这里的内容 → Freefall 自己的提示词。可以留空。改动从她的下一步开始生效，不用重启。",
                           "The model sees: the card → this text → Freefall's own prompt. Can be empty. Changes apply from her next step, no restart."))
            }
        }
        .pane()
    }
}

// MARK: Appearance

struct AppearancePane: View {
    @EnvironmentObject var store: SettingsStore
    @EnvironmentObject var models: ModelStore
    @State private var confirmRemove: String?

    var body: some View {
        Form {
            Section {
                ForEach(models.rows) { row in ModelRowView(row: row, confirmRemove: $confirmRemove) }
            } header: {
                Text(T("Live2D 模型", "Live2D model"))
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Footnote(T("样例模型来自 Live2D 官方，按需下载到本机，遵循 Live2D 免费素材许可。",
                               "The samples come from Live2D and are downloaded on demand, under Live2D's Free Material License."))
                    Link(T("Live2D 免费素材许可", "Free Material License"),
                         destination: URL(string: "https://www.live2d.com/eula/live2d-free-material-license-agreement_en.html")!)
                        .font(.footnote)
                }
            }
            Section {
                HStack {
                    Button(T("导入模型…", "Import Model…")) {
                        if let url = choosePath(directory: true,
                                                prompt: T("选择包含 .model3.json 的模型文件夹", "Choose the folder with the .model3.json")) {
                            models.importFolder(url) { id in if let id { store.s.live2dModel = id } }
                        }
                    }
                    Spacer()
                    Button(T("在 Finder 中显示", "Show in Finder")) {
                        let dir = store.dir.appendingPathComponent("live2d-models")
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(dir)
                    }
                }
                if !models.error.isEmpty { Footnote(models.error).foregroundStyle(.orange) }
            } footer: {
                Footnote(T("支持 Cubism 3/4/5 模型（有 .model3.json 的文件夹）。导入会把文件夹复制一份。",
                           "Cubism 3/4/5 models (a folder with a .model3.json). Importing copies the folder."))
            }
        }
        .pane()
        .confirmationDialog(T("移除这个模型？", "Remove this model?"), isPresented: Binding(
            get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } })) {
            Button(T("移除", "Remove"), role: .destructive) {
                if let id = confirmRemove { models.remove(id) }
                confirmRemove = nil
            }
        } message: {
            Text(T("本机上的模型文件会被删除，样例模型之后可以重新下载。",
                   "Its files are deleted from this Mac; samples can be downloaded again."))
        }
    }
}

struct ModelRowView: View {
    let row: ModelRow
    @Binding var confirmRemove: String?
    @EnvironmentObject var store: SettingsStore
    @EnvironmentObject var models: ModelStore

    var selected: Bool { store.s.live2dModel == row.id }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(row.installed ? 0.8 : 0.3))
                .font(.title3)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.displayTitle)
                Text(row.displayNote + "  ·  " + String(format: "%.1f MB", row.mb)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let p = models.progress[row.id] {
                ProgressView(value: p).frame(width: 80)
            } else if !row.installed {
                Button(T("下载", "Download")) { models.download(row.id) }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if row.installed { store.s.live2dModel = row.id }
            else { models.download(row.id) { ok in if ok { store.s.live2dModel = row.id } } }
        }
        .contextMenu {
            if row.installed {
                Button(T("使用这个模型", "Use This Model")) { store.s.live2dModel = row.id }
                Button(T("移除…", "Remove…"), role: .destructive) { confirmRemove = row.id }.disabled(selected)
            } else {
                Button(T("下载", "Download")) { models.download(row.id) }
            }
        }
    }
}

// MARK: Model & voice

/// One choice in a picker with a line of explanation.
struct Choice: Identifiable {
    let id: String
    let title: String
    let note: String
}

struct ModelVoicePane: View {
    @EnvironmentObject var store: SettingsStore
    @EnvironmentObject var services: Services
    @State private var customPlanner = false
    @State private var customSTT = false

    // -- the brain

    var planners: [Choice] {
        [Choice(id: "anthropic/claude-haiku-5.5", title: "Claude Haiku 5.5",
                note: T("推荐：Freefall 实测成功率 87%，安全检查全过", "Recommended: 87% success in Freefall's tests, every safety check passed")),
         Choice(id: "google/gemini-3.1-flash-lite", title: "Gemini 3.1 Flash Lite",
                note: T("更便宜，成功率 67%", "Cheaper, 67% success"))]
    }

    private var plannerChoice: Binding<String> {
        Binding(
            get: { customPlanner || !planners.contains { $0.id == store.s.plannerModel } ? "custom" : store.s.plannerModel },
            set: { v in
                customPlanner = v == "custom"
                if v != "custom" { store.s.plannerModel = v }
            })
    }

    private var deciderChoice: Binding<String> {
        Binding(
            get: {
                switch store.s.decider {
                case "local": return "local"
                case "structured:openrouter:\(store.s.plannerModel)": return "planner"
                default: return "custom"
                }
            },
            set: { v in
                switch v {
                case "local": store.s.decider = "local"
                case "planner": store.s.decider = "structured:openrouter:\(store.s.plannerModel)"
                default: if store.s.decider == "local" { store.s.decider = "structured:openrouter:" }
                }
            })
    }

    // -- listening

    var sttChoices: [Choice] {
        [Choice(id: "off", title: T("关闭", "Off"), note: ""),
         Choice(id: "openai:gpt-4o-mini-transcribe", title: T("OpenAI 快速", "OpenAI, fast"), note: "gpt-4o-mini-transcribe"),
         Choice(id: "openai:gpt-4o-transcribe", title: T("OpenAI 高精度", "OpenAI, accurate"), note: "gpt-4o-transcribe")]
    }

    private var sttChoice: Binding<String> {
        Binding(
            get: { customSTT || !sttChoices.contains { $0.id == store.s.stt } ? "custom" : store.s.stt },
            set: { v in
                customSTT = v == "custom"
                if v != "custom" { store.s.stt = v }
            })
    }

    // -- her voice

    static func sttLooksRight(_ spec: String) -> Bool {
        let t = spec.trimmingCharacters(in: .whitespaces)
        if ["off", "whisper-local"].contains(t) { return true }
        guard let i = t.firstIndex(of: ":") else { return false }
        return i != t.startIndex && t.index(after: i) != t.endIndex
    }

    static let openaiVoices = ["alloy", "ash", "ballad", "coral", "echo", "fable", "nova", "onyx", "sage", "shimmer", "verse"]
    static let openaiTTSModels = ["gpt-4o-mini-tts", "tts-1", "tts-1-hd"]

    var body: some View {
        Form {
            RestartNotice()
            brainSection
            voiceSection
            listenSection
        }
        .pane()
    }

    @ViewBuilder var brainSection: some View {
        Section {
            SecureField("OpenRouter API Key", text: $store.openRouterKey, prompt: Text("sk-or-…"))
            Picker(T("规划模型", "Planner"), selection: plannerChoice) {
                ForEach(planners) { c in Text(c.title).tag(c.id) }
                Divider()
                Text(T("其他模型…", "Other model…")).tag("custom")
            }
            if plannerChoice.wrappedValue == "custom" {
                TextField(T("OpenRouter 模型 ID", "OpenRouter model id"), text: $store.s.plannerModel,
                          prompt: Text("vendor/model"))
            } else if let c = planners.first(where: { $0.id == store.s.plannerModel }) {
                Footnote(c.note)
            }
            Picker(T("安全检查", "Safety check"), selection: deciderChoice) {
                Text(T("本地规则", "Local rules")).tag("local")
                Text(T("用规划模型判断", "Ask the planner model")).tag("planner")
                Divider()
                Text(T("自定义…", "Custom…")).tag("custom")
            }
            if deciderChoice.wrappedValue == "custom" {
                TextField(T("检查器", "Checker"), text: $store.s.decider, prompt: Text("structured:openrouter:<model>"))
            }
        } header: {
            Text(T("大脑", "Brain"))
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Footnote(T("规划模型看屏幕、决定怎么操作，也决定她怎么说话。Key 保存在钥匙串里；改模型要重启大脑。",
                           "The planner reads the screen, decides what to do, and how she talks. The key stays in the Keychain; a new model needs a brain restart."))
                Link(T("获取 OpenRouter Key", "Get an OpenRouter key"), destination: URL(string: "https://openrouter.ai/keys")!).font(.footnote)
            }
        }
    }

    @ViewBuilder var voiceSection: some View {
        Section {
            Picker(T("声音", "Voice"), selection: $store.s.ttsEngine) {
                Text(T("macOS 朗读", "macOS speech")).tag("macos-say")
                Text(T("在线语音（OpenAI 兼容）", "Online voice (OpenAI-compatible)")).tag("openai-compat")
                Divider()
                Text(T("占位音（只动嘴，不出声）", "Placeholder (mouth only, no sound)")).tag("fake")
                Text(T("静音", "Silent")).tag("silent")
            }
            switch store.s.ttsEngine {
            case "macos-say":
                Picker(T("音色", "Voice"), selection: $store.s.macVoice) {
                    Text(T("自动（中文句子用中文音色）", "Automatic (Chinese voice for Chinese)")).tag("")
                    Section(T("中文", "Chinese")) {
                        ForEach(MacVoices.of("zh"), id: \.self) { v in Text(v.name).tag(v.name) }
                    }
                    Section(T("英文", "English")) {
                        ForEach(MacVoices.of("en"), id: \.self) { v in Text(v.name).tag(v.name) }
                    }
                }
            case "openai-compat":
                Picker(T("服务", "Service"), selection: $store.s.ttsService) {
                    Text("OpenAI").tag("openai")
                    Text(T("其他兼容接口", "Another compatible API")).tag("custom")
                }
                if store.s.ttsService == "openai" {
                    SecureField("OpenAI API Key", text: $store.openAIKey, prompt: Text("sk-…"))
                    Picker(T("模型", "Model"), selection: $store.s.openaiTTSModel) {
                        ForEach(Self.openaiTTSModels, id: \.self) { Text($0).tag($0) }
                    }
                    Picker(T("音色", "Voice"), selection: $store.s.openaiTTSVoice) {
                        ForEach(Self.openaiVoices, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                } else {
                    TextField(T("接口地址", "Endpoint"), text: $store.s.ttsBaseURL, prompt: Text("https://…/v1"))
                    TextField(T("模型", "Model"), text: $store.s.ttsModel)
                    TextField(T("音色", "Voice"), text: $store.s.ttsVoice)
                    SecureField("API Key", text: $store.ttsKey)
                }
            default:
                EmptyView()
            }
            HStack {
                Text(services.character.isUp ? T("让她说一句话试试。", "Have her say something.")
                                             : T("角色服务没在运行。", "The character is not running."))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(T("试听", "Preview")) { services.preview() }.disabled(!services.character.isUp)
            }
        } header: {
            Text(T("她的声音", "Her voice"))
        } footer: {
            Footnote(voiceNote)
        }
    }

    var voiceNote: String {
        switch store.s.ttsEngine {
        case "macos-say":
            return T("用这台 Mac 自带的声音，不联网。英文系统的默认音色会跳过中文，所以“自动”会给中文句子换中文音色。",
                     "This Mac's own voices, offline. The English default skips Chinese, so Automatic picks a Chinese voice for Chinese lines.")
        case "openai-compat":
            return T("任何支持 POST /audio/speech 的服务都可以。Key 保存在钥匙串里。改动立即生效。",
                     "Any service with POST /audio/speech. Keys stay in the Keychain. Changes apply right away.")
        default:
            return T("不发出真正的声音，只让嘴型和气泡动起来，适合先试流程。",
                     "No real sound: only the mouth and bubble move. Good for trying things out.")
        }
    }

    @ViewBuilder var listenSection: some View {
        Section {
            Picker(T("语音识别", "Speech to text"), selection: sttChoice) {
                ForEach(sttChoices) { c in Text(c.title).tag(c.id) }
                Divider()
                Text(T("自定义…", "Custom…")).tag("custom")
            }
            if sttChoice.wrappedValue == "custom" {
                TextField(T("识别服务", "Service"), text: $store.s.stt, prompt: Text("gemini:<model>"))
                if !Self.sttLooksRight(store.s.stt) {
                    Footnote(T("写法是“服务:模型”，比如 gemini:<模型> 或 openai-compatible:<模型>；写得不对时，按住说话不可用。",
                               "Write it as service:model, for example gemini:<model> or openai-compatible:<model>; otherwise push to talk is off."))
                        .foregroundStyle(.orange)
                }
            }
            if store.sttUsesOpenAI && !(store.s.ttsEngine == "openai-compat" && store.s.ttsService == "openai") {
                SecureField("OpenAI API Key", text: $store.openAIKey, prompt: Text("sk-…"))
            }
            if store.s.stt != "off" {
                Picker(T("你说的语言", "You speak"), selection: $store.s.sttLanguage) {
                    Text("中文").tag("zh")
                    Text("English").tag("en")
                    Text("日本語").tag("ja")
                    Text(T("自动识别", "Detect")).tag("auto")
                }
            }
        } header: {
            Text(T("听你说话", "Listening"))
        } footer: {
            Footnote(T("在 Freefall App 里按住快捷键说话时，由大脑把你的话转成文字。改动要重启大脑。",
                       "When you hold the shortcut and talk in the Freefall app, the brain turns it into text. Changes need a brain restart."))
        }
    }
}
