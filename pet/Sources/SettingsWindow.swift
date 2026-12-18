// The Settings window: toolbar tabs (General, Character, Live2D, Models & Speech,
// API Keys, Advanced) with grouped forms, like System Settings panes. Changes
// save as you type. Most apply at once; Agent settings that Freefall reads at
// start show a restart line. Every string is in Chinese and English (T(zh, en)).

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
        let cards = CardLibrary(store: store)
        let catalog = ModelCatalog(store: store)
        let speech = SpeechModels(store: store)
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.canPropagateSelectedChildViewControllerTitle = true
        var titles: [(String, String)] = []
        func tab<V: View>(_ zh: String, _ en: String, _ symbol: String, _ view: V) {
            let host = NSHostingController(
                rootView: view.environmentObject(store).environmentObject(services).environmentObject(models)
                    .environmentObject(cards).environmentObject(catalog).environmentObject(speech))
            host.sizingOptions = .preferredContentSize
            let item = NSTabViewItem(viewController: host)
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: en)
            tabs.addTabViewItem(item)
            titles.append((zh, en))
        }
        tab("通用", "General", "gearshape", GeneralPane())
        tab("角色", "Character", "person.crop.square", CharacterPane())
        tab("Live2D", "Live2D", "figure.stand", AppearancePane())
        tab("模型与语音", "Models & Speech", "waveform.and.mic", ModelVoicePane())
        tab("API 密钥", "API Keys", "key", KeysPane())
        tab("高级", "Advanced", "slider.horizontal.3", AdvancedPane())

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
        // A pane can ask for another tab (e.g. "Set Key…" opens API Keys).
        NotificationCenter.default.addObserver(forName: .showSettingsTab, object: nil, queue: .main) { [weak self] n in
            if let i = n.object as? Int { self?.show(tab: i) }
        }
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

private let paneWidth: CGFloat = 560

extension Notification.Name { static let showSettingsTab = Notification.Name("LunaMothShowSettingsTab") }

enum SettingsTab { static let keys = 4 }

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
                    Text(T("以下更改在重启 Freefall Agent 后生效：端口、模型、语音识别。", "Restart Freefall Agent to apply changes to ports, models or speech recognition."))
                    Spacer()
                    Button(T("重启", "Restart")) { services.restart() }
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
                LabeledContent(T("LunaMoth 服务", "LunaMoth service")) { StateLabel(state: services.character) }
                LabeledContent("Freefall Agent") { StateLabel(state: services.brain) }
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
                Picker(T("界面语言", "Language"), selection: $store.s.uiLanguage) {
                    Text(T("跟随系统", "System")).tag("system")
                    Text("中文").tag("zh")
                    Text("English").tag("en")
                }
                Toggle(T("打开 LunaMoth 时启动服务", "Start services when LunaMoth opens"), isOn: $store.s.autoStart)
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
            }
        }
        .pane()
    }
}

// MARK: Character

struct CharacterPane: View {
    @EnvironmentObject var store: SettingsStore
    @EnvironmentObject var cards: CardLibrary
    @State private var editing: CardEntry?
    @State private var creating = false
    @State private var confirmDelete: CardEntry?

    var body: some View {
        let card = CardPreview.read(store.cardFile)
        Form {
            Section {
                Picker(T("角色卡", "Card"), selection: $store.s.cardPath) {
                    ForEach(cards.entries.filter(\.builtin)) { e in Text(e.name).tag(e.id) }
                    let own = cards.entries.filter { !$0.builtin }
                    if !own.isEmpty {
                        Divider()
                        ForEach(own) { e in Text(e.name).tag(e.id) }
                    }
                }
                if let card {
                    if !card.tagline.isEmpty { LabeledContent(T("简介", "Tagline"), value: card.tagline) }
                    if !card.greeting.isEmpty {
                        LabeledContent(T("开场白", "First message")) {
                            Text(card.greeting).foregroundStyle(.secondary).lineLimit(3).multilineTextAlignment(.trailing)
                        }
                    }
                } else {
                    Footnote(T("无法读取所选角色卡。", "Cannot read the selected card.")).foregroundStyle(.orange)
                }
                HStack {
                    Button(T("编辑…", "Edit…")) { editing = cards.current }.disabled(cards.current == nil)
                    Button(T("新建…", "New…")) { creating = true }
                    Button(T("导入…", "Import…")) {
                        if let url = choosePath(directory: false, types: [.json, .png],
                                                prompt: T("选择角色卡（.json 或 .png）", "Choose a character card (.json or .png)")) {
                            cards.importCard(from: url)
                        }
                    }
                    Spacer()
                    Menu {
                        Button(T("在 Finder 中显示", "Show in Finder")) {
                            if let c = cards.current { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: c.path)]) }
                        }
                        Button(T("删除…", "Delete…"), role: .destructive) { confirmDelete = cards.current }
                            .disabled(cards.current?.builtin != false)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
                if !cards.error.isEmpty { Footnote(cards.error).foregroundStyle(.orange) }
            } header: {
                Text(T("角色卡", "Character card"))
            } footer: {
                Footnote(T("格式：Character Card V2 JSON。导入时接受 V1/V2/V3 JSON 与 PNG，保存为 V2 JSON。读取字段：description、personality、scenario、first_mes、mes_example、system_prompt、post_history_instructions，以及常驻（constant）世界书条目。",
                           "Format: Character Card V2 JSON. Import accepts V1/V2/V3 JSON and PNG, saved as V2 JSON. Fields used: description, personality, scenario, first_mes, mes_example, system_prompt, post_history_instructions, and constant world book entries."))
            }
            Section {
                TextField(T("用户称呼", "User name"), text: $store.s.userName,
                          prompt: Text(card?.userName.isEmpty == false ? card!.userName : "{{user}}"))
            } footer: {
                Footnote(T("替换卡片中的 {{user}}。留空时使用卡片的 user_name。", "Replaces {{user}} in the card. Empty: the card's user_name."))
            }
            Section {
                TextEditor(text: $store.s.extraPrompt)
                    .font(.body)
                    .frame(minHeight: 100)
                    .scrollContentBackground(.hidden)
            } header: {
                Text(T("附加提示词", "Additional prompt"))
            } footer: {
                Footnote(T("提示词顺序：角色卡 → 附加提示词 → Freefall 系统提示词。更改在下一次模型调用时生效。",
                           "Prompt order: card → additional prompt → Freefall's system prompt. Changes apply from the next model call."))
            }
        }
        .pane()
        .sheet(item: $editing) { e in CardEditor(entry: e).environmentObject(cards) }
        .sheet(isPresented: $creating) { CardEditor(entry: nil).environmentObject(cards) }
        .confirmationDialog(T("删除这张角色卡？", "Delete this card?"), isPresented: Binding(
            get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button(T("移到废纸篓", "Move to Trash"), role: .destructive) {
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
                HStack(spacing: 4) {
                    Footnote(T("样例模型按需从 Live2D 官方下载。", "Sample models are downloaded from Live2D on demand."))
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
                Footnote(T("支持 Cubism 3/4/5 模型（包含 .model3.json 的文件夹），导入时复制该文件夹。",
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
            Text(T("将删除本机上的模型文件。样例模型可重新下载。", "The model's files are deleted. Samples can be downloaded again."))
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
                Text((row.sample ? T("Live2D 样例", "Live2D sample") : T("已导入", "Imported"))
                     + (row.mb > 0 ? "  ·  " + String(format: "%.1f MB", row.mb) : ""))
                    .font(.caption).foregroundStyle(.secondary)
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
                Button(T("使用此模型", "Use This Model")) { store.s.live2dModel = row.id }
                Button(T("移除…", "Remove…"), role: .destructive) { confirmRemove = row.id }.disabled(selected)
            } else {
                Button(T("下载", "Download")) { models.download(row.id) }
            }
        }
    }
}

// MARK: Models & speech

/// A line that the provider's key is missing, with a button to the API Keys tab.
struct MissingKey: View {
    let provider: String
    var optional = false
    @EnvironmentObject var store: SettingsStore
    var body: some View {
        if let p = Provider.byID[provider], store.key(provider).isEmpty {
            HStack {
                Label(T("未设置 \(p.title) API 密钥", "No \(p.title) API key"),
                      systemImage: optional ? "key" : "exclamationmark.triangle.fill")
                    .foregroundStyle(optional ? Color.secondary : Color.orange)
                Spacer()
                Button(T("设置密钥…", "Set Key…")) { NotificationCenter.default.post(name: .showSettingsTab, object: SettingsTab.keys) }
            }
        }
    }
}

struct ModelVoicePane: View {
    @EnvironmentObject var store: SettingsStore
    @EnvironmentObject var services: Services
    @EnvironmentObject var catalog: ModelCatalog
    @EnvironmentObject var speech: SpeechModels

    static let openaiVoices = ["alloy", "ash", "ballad", "coral", "echo", "fable", "nova", "onyx", "sage", "shimmer", "verse"]
    static let openaiTTSModels = ["gpt-4o-mini-tts", "tts-1", "tts-1-hd"]
    static let localSpeech = [("parakeet:v3", "Parakeet TDT 0.6B v3"), ("whisper:turbo", "Whisper large-v3-turbo"),
                              ("whisper:small", "Whisper small"), ("canary:180m-flash", "Canary 180M Flash")]

    var body: some View {
        Form {
            RestartNotice()
            agentSection
            deciderSection
            liveSection
            sttSection
            ttsSection
        }
        .pane()
        .onAppear {
            if store.s.plannerProvider == "openrouter" && catalog.entries.isEmpty { catalog.load() }
            if store.s.stt.contains(":") && Self.localSpeech.contains(where: { $0.0 == store.s.stt }) || speech.status.isEmpty { speech.refresh() }
        }
    }

    // -- Agent model

    @ViewBuilder var agentSection: some View {
        Section {
            Picker(T("服务商", "Provider"), selection: $store.s.plannerProvider) {
                ForEach(AgentProviders.all, id: \.id) { Text($0.title).tag($0.id) }
            }
            .onChange(of: store.s.plannerProvider) { _, v in if v == "openrouter" && catalog.entries.isEmpty { catalog.load() } }
            HStack {
                TextField(T("模型", "Model"), text: $store.s.plannerModel, prompt: Text(AgentProviders.placeholder(store.s.plannerProvider)))
                if store.s.plannerProvider == "openrouter" {
                    Menu {
                        let tested = catalog.entries.filter(\.tested)
                        if !tested.isEmpty {
                            Section(T("已通过 Freefall 测试", "Tested with Freefall")) {
                                ForEach(tested) { m in Button(m.id) { store.s.plannerModel = m.id } }
                            }
                        }
                        Section(T("支持图像与工具调用（\(catalog.entries.count)）", "Images and tool calls (\(catalog.entries.count))")) {
                            ForEach(catalog.entries) { m in Button(m.id) { store.s.plannerModel = m.id } }
                        }
                        Divider()
                        Button(T("刷新列表", "Refresh List")) { catalog.load(refresh: true) }
                    } label: {
                        if catalog.loading { ProgressView().controlSize(.small) } else { Text(T("列表", "List")) }
                    }
                    .fixedSize()
                }
            }
            if store.s.plannerProvider == "openai-compatible" {
                TextField(T("接口地址", "Base URL"), text: $store.s.compatBaseURL, prompt: Text("http://localhost:8000/v1"))
            }
            if !catalog.error.isEmpty && store.s.plannerProvider == "openrouter" { Footnote(catalog.error).foregroundStyle(.orange) }
            MissingKey(provider: store.s.plannerProvider)
        } header: {
            Text(T("Agent 模型", "Agent model"))
        } footer: {
            Footnote(T("Freefall Agent 的规划模型：读取屏幕截图，输出操作与 say 回复。需要支持图像输入和工具调用。",
                       "Freefall Agent's planner: reads screenshots and outputs actions and say replies. It must accept images and call tools."))
        }
    }

    // -- safety check

    private var deciderChoice: Binding<String> {
        Binding(
            get: {
                switch store.s.decider {
                case "local": return "local"
                case "structured:\(store.plannerSpec)": return "planner"
                default: return "custom"
                }
            },
            set: { v in
                switch v {
                case "local": store.s.decider = "local"
                case "planner": store.s.decider = "structured:\(store.plannerSpec)"
                default: if store.s.decider == "local" { store.s.decider = "structured:" }
                }
            })
    }

    @ViewBuilder var deciderSection: some View {
        Section {
            Picker(T("审核方式", "Checker"), selection: deciderChoice) {
                Text(T("本地规则", "Local rules")).tag("local")
                Text(T("Agent 模型", "Agent model")).tag("planner")
                Divider()
                Text(T("自定义…", "Custom…")).tag("custom")
            }
            if deciderChoice.wrappedValue == "custom" {
                TextField(T("规格", "Spec"), text: $store.s.decider, prompt: Text("structured:<provider>:<model>"))
            }
        } header: {
            Text(T("操作审核", "Action review"))
        } footer: {
            Footnote(T("在执行有风险的操作（发送、删除、付款等）前进行判断。本地规则不调用模型。",
                       "Reviews risky actions (send, delete, pay, …) before they run. Local rules call no model."))
        }
    }

    // -- Live mode

    @ViewBuilder var liveSection: some View {
        Section {
            Picker(T("实时模型", "Realtime model"), selection: $store.s.liveProvider) {
                ForEach(LiveOption.all) { o in
                    Text(o.title + (o.duplex ? T("（全双工）", " (full duplex)") : "")).tag(o.id)
                }
            }
            if let o = LiveOption.byID[store.s.liveProvider] { MissingKey(provider: o.provider, optional: true) }
        } header: {
            Text(T("Live 模式", "Live mode"))
        } footer: {
            Footnote(T("Live 模式由 Freefall App 开启：实时模型持续接收麦克风音频与屏幕画面，直接输出语音并调用工具，复杂任务交给 Agent 模型。此时语音由实时模型输出，LunaMoth 只显示字幕。全双工模型可在输出语音的同时继续接收输入；其他模型在检测到用户说话时停止输出。",
                       "Live mode is started from the Freefall app: a realtime model receives the microphone and screen continuously, speaks and calls tools itself, and hands longer tasks to the Agent model. Its own voice is used; LunaMoth shows captions only. A full-duplex model keeps listening while it speaks; the others stop when the user starts talking."))
        }
    }

    // -- speech recognition

    /// The engine a spec belongs to.
    private var sttEngine: Binding<String> {
        Binding(
            get: {
                let s = store.s.stt
                if s == "off" { return "apple" }
                if Self.localSpeech.contains(where: { $0.0 == s }) { return "local" }
                if s.hasPrefix("whisper-local") { return "whisper-server" }
                for v in ["openai", "gemini", "deepseek"] where s.hasPrefix(v + ":") { return v }
                return "custom"
            },
            set: { v in
                switch v {
                case "apple": store.s.stt = "off"
                case "local": store.s.stt = "parakeet:v3"; speech.refresh()
                case "whisper-server": store.s.stt = "whisper-local"
                case "openai": store.s.stt = "openai:gpt-4o-mini-transcribe"
                case "gemini": store.s.stt = "gemini:gemini-3.5-flash-lite"
                case "deepseek": store.s.stt = "deepseek:asr"
                default: store.s.stt = "openai-compatible:"
                }
            })
    }

    @ViewBuilder var sttSection: some View {
        Section {
            Picker(T("引擎", "Engine"), selection: sttEngine) {
                Text(T("macOS 系统语音识别", "macOS speech recognition")).tag("apple")
                Text(T("本机模型（Freefall）", "On-device model (Freefall)")).tag("local")
                Text(T("Whisper 本地服务器", "Local Whisper server")).tag("whisper-server")
                Divider()
                Text("OpenAI").tag("openai")
                Text("Google Gemini").tag("gemini")
                Text("DeepSeek").tag("deepseek")
                Divider()
                Text(T("自定义…", "Custom…")).tag("custom")
            }
            switch sttEngine.wrappedValue {
            case "apple":
                Footnote(T("由 Freefall App 调用 Apple 的本机语音识别，音频不离开本机。",
                           "The Freefall app uses Apple's on-device speech recognition. Audio stays on this Mac."))
            case "local":
                Picker(T("模型", "Model"), selection: $store.s.stt) {
                    ForEach(Self.localSpeech, id: \.0) { m in
                        Text(m.1 + (speech.status[m.0] == "ready" ? "" : T("（未下载）", " (not downloaded)"))).tag(m.0)
                    }
                }
                localModelStatus
            case "whisper-server":
                TextField(T("服务器地址", "Server URL"), text: $store.s.whisperServerURL, prompt: Text("http://127.0.0.1:8178/v1"))
                Footnote(T("whisper.cpp 或 faster-whisper 的 OpenAI 兼容服务器（/audio/transcriptions），只接受本机地址。",
                           "An OpenAI-compatible whisper.cpp or faster-whisper server (/audio/transcriptions). Loopback addresses only."))
            case "openai":
                Picker(T("模型", "Model"), selection: $store.s.stt) {
                    Text("gpt-4o-mini-transcribe").tag("openai:gpt-4o-mini-transcribe")
                    Text("gpt-4o-transcribe").tag("openai:gpt-4o-transcribe")
                    Text("whisper-1").tag("openai:whisper-1")
                }
                MissingKey(provider: "openai")
            case "gemini":
                TextField(T("规格", "Spec"), text: $store.s.stt, prompt: Text("gemini:<model>"))
                MissingKey(provider: "gemini")
            case "deepseek":
                MissingKey(provider: "deepseek")
            default:
                TextField(T("规格", "Spec"), text: $store.s.stt, prompt: Text("openai-compatible:<model>"))
                Footnote(T("格式：<服务>:<模型>，服务可为 openai、groq、gemini、openai-compatible、whisper-local。",
                           "Format: <service>:<model>; service is openai, groq, gemini, openai-compatible or whisper-local."))
            }
            Picker(T("识别语言", "Language"), selection: $store.s.sttLanguage) {
                Text("中文").tag("zh")
                Text("English").tag("en")
                Text("日本語").tag("ja")
                Text(T("自动检测", "Detect")).tag("")
            }
        } header: {
            Text(T("语音识别（STT）", "Speech recognition (STT)"))
        } footer: {
            Footnote(T("用于 Freefall App 的按住说话。", "Used by push to talk in the Freefall app."))
        }
    }

    @ViewBuilder var localModelStatus: some View {
        switch speech.note {
        case "unavailable":
            Footnote(T("需要 Python 3.12 或 3.13。", "Needs Python 3.12 or 3.13.")).foregroundStyle(.orange)
        case "needs-runtime":
            VStack(alignment: .leading, spacing: 4) {
                Footnote(T("缺少本机语音运行库（onnx-asr、onnxruntime）。在仓库目录运行：",
                           "The on-device speech runtime (onnx-asr, onnxruntime) is missing. In the checkout, run:"))
                    .foregroundStyle(.orange)
                Text("uv pip install -e '.[local-stt]'").font(.caption.monospaced()).textSelection(.enabled)
            }
        default:
            HStack {
                if let s = speech.installing {
                    Text(s).foregroundStyle(.secondary)
                    ProgressView(value: speech.progress).frame(width: 120)
                } else if speech.status[store.s.stt] == "ready" {
                    Label(T("已下载", "Downloaded"), systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
                } else {
                    Text(T("未下载", "Not downloaded")).foregroundStyle(.secondary)
                    Spacer()
                    Button(T("下载", "Download")) { speech.install(store.s.stt) }
                }
            }
            if !speech.error.isEmpty { Footnote(speech.error).foregroundStyle(.orange) }
        }
    }

    // -- speech synthesis

    @ViewBuilder var ttsSection: some View {
        Section {
            Picker(T("引擎", "Engine"), selection: $store.s.ttsEngine) {
                Text(T("macOS 语音（say）", "macOS speech (say)")).tag("macos-say")
                Text(T("OpenAI 兼容接口", "OpenAI-compatible API")).tag("openai-compat")
                Divider()
                Text(T("占位音", "Placeholder tone")).tag("fake")
                Text(T("无声音", "None")).tag("silent")
            }
            switch store.s.ttsEngine {
            case "macos-say":
                Picker(T("音色", "Voice"), selection: $store.s.macVoice) {
                    Text(T("自动", "Automatic")).tag("")
                    Section(T("中文", "Chinese")) {
                        ForEach(MacVoices.of("zh"), id: \.self) { v in Text("\(v.name)  (\(v.locale))").tag(v.name) }
                    }
                    Section(T("英文", "English")) {
                        ForEach(MacVoices.of("en"), id: \.self) { v in Text("\(v.name)  (\(v.locale))").tag(v.name) }
                    }
                }
                Footnote(T("自动：含中文的句子使用中文音色，其余使用系统默认音色。", "Automatic: lines with Chinese use a Chinese voice, others the system voice."))
            case "openai-compat":
                Picker(T("服务", "Service"), selection: $store.s.ttsService) {
                    Text("OpenAI").tag("openai")
                    Text(T("自定义地址", "Custom endpoint")).tag("custom")
                }
                if store.s.ttsService == "openai" {
                    Picker(T("模型", "Model"), selection: $store.s.openaiTTSModel) {
                        ForEach(Self.openaiTTSModels, id: \.self) { Text($0).tag($0) }
                    }
                    Picker(T("音色", "Voice"), selection: $store.s.openaiTTSVoice) {
                        ForEach(Self.openaiVoices, id: \.self) { Text($0).tag($0) }
                    }
                    MissingKey(provider: "openai")
                } else {
                    TextField(T("接口地址", "Base URL"), text: $store.s.ttsBaseURL, prompt: Text("https://…/v1"))
                    TextField(T("模型", "Model"), text: $store.s.ttsModel)
                    TextField(T("音色", "Voice"), text: $store.s.ttsVoice)
                    SecureField(T("API 密钥", "API key"), text: $store.ttsKey, prompt: Text(T("可选", "Optional")))
                    Footnote(T("需要实现 POST /audio/speech。", "Must implement POST /audio/speech."))
                }
            case "fake":
                Footnote(T("不调用语音服务，按文字长度生成提示音并驱动口型。", "Calls no speech service; plays a tone sized to the text and drives lip sync."))
            default:
                EmptyView()
            }
            HStack {
                Spacer()
                Button(T("试听", "Preview")) { services.preview() }.disabled(!services.character.isUp)
            }
        } header: {
            Text(T("语音合成（TTS）", "Speech synthesis (TTS)"))
        } footer: {
            Footnote(T("朗读 Agent 的 say 回复。更改立即生效。", "Reads the Agent's say replies aloud. Changes apply at once."))
        }
    }
}

// MARK: API keys

struct KeysPane: View {
    @EnvironmentObject var store: SettingsStore

    var body: some View {
        Form {
            Section {
                ForEach(Provider.all) { p in KeyRow(provider: p) }
            } header: {
                Text(T("API 密钥", "API keys"))
            } footer: {
                Footnote(T("密钥保存在 macOS 钥匙串（服务名 ai.lunamoth.pet），启动时以环境变量传给 Freefall Agent 和 LunaMoth 服务。",
                           "Keys are kept in the macOS Keychain (service ai.lunamoth.pet) and passed to Freefall Agent and the LunaMoth service as environment variables."))
            }
        }
        .pane()
    }
}

struct KeyRow: View {
    let provider: Provider
    @EnvironmentObject var store: SettingsStore
    @State private var editing = false
    @State private var draft = ""
    @State private var checking = false
    @State private var result: String?  // nil: not checked; "" valid; else the reason

    var saved: String { store.key(provider.id) }
    var needs: [(provider: Provider, use: String, required: Bool)] { store.neededKeys.filter { $0.provider.id == provider.id } }
    var uses: [String] { needs.map(\.use) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.title)
                    Text(provider.env + (uses.isEmpty ? "" : "  ·  " + T("用于 ", "Used for ") + uses.joined(separator: T("、", ", "))))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if !editing {
                    if saved.isEmpty {
                        Text(T("未设置", "Not set")).foregroundStyle(needs.contains(where: \.required) ? Color.orange : Color.secondary)
                    } else {
                        Text("•••• " + String(saved.suffix(4))).font(.body.monospaced()).foregroundStyle(.secondary)
                        checkMark
                    }
                    Menu {
                        Button(saved.isEmpty ? T("设置…", "Set…") : T("更换…", "Replace…")) { startEditing() }
                        if !saved.isEmpty {
                            Button(T("验证", "Verify")) { verify(saved) }
                            Button(T("删除", "Delete"), role: .destructive) {
                                store.setKey(provider.id, "")
                                result = nil
                            }
                        }
                        Divider()
                        Link(T("获取密钥", "Get a Key"), destination: URL(string: provider.keysPage)!)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
            }
            if editing {
                HStack {
                    SecureField(provider.env, text: $draft, prompt: Text(provider.prefix + "…"))
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(save)
                    Button(T("粘贴", "Paste")) { draft = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
                    Button(T("取消", "Cancel")) { editing = false; draft = "" }
                    Button(T("保存", "Save"), action: save).keyboardShortcut(.defaultAction).disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Link(T("在 \(provider.title) 获取密钥", "Get a key from \(provider.title)"), destination: URL(string: provider.keysPage)!).font(.footnote)
            }
            if let r = result, !r.isEmpty, !editing { Footnote(r).foregroundStyle(.orange) }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder var checkMark: some View {
        if checking {
            ProgressView().controlSize(.small)
        } else if result == "" {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).help(T("已验证", "Verified"))
        } else if result != nil {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.orange)
        }
    }

    func startEditing() {
        draft = ""
        result = nil
        editing = true
    }

    func save() {
        let v = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        store.setKey(provider.id, v)
        editing = false
        draft = ""
        verify(v)
    }

    func verify(_ key: String) {
        checking = true
        provider.check(key) { why in
            checking = false
            result = why ?? ""
        }
    }
}

// MARK: Advanced

struct AdvancedPane: View {
    @EnvironmentObject var store: SettingsStore
    @State private var envText = ""

    var body: some View {
        Form {
            RestartNotice()
            Section(T("端口", "Ports")) {
                TextField(T("LunaMoth 服务", "LunaMoth service"), value: $store.s.port, format: .number.grouping(.never))
                TextField("Freefall Agent", value: $store.s.brainPort, format: .number.grouping(.never))
            }
            Section {
                TextEditor(text: $envText)
                    .font(.body.monospaced())
                    .frame(minHeight: 80)
                    .scrollContentBackground(.hidden)
                    .onChange(of: envText) { _, t in store.s.env = Self.parse(t) }
            } header: {
                Text(T("环境变量", "Environment variables"))
            } footer: {
                Footnote(T("每行一个 NAME=value，传给两个服务。密钥请在「API 密钥」中设置。",
                           "One NAME=value per line, passed to both services. Set keys under API Keys."))
            }
            Section(T("文件", "Files")) {
                LabeledContent(T("数据目录", "Data folder")) {
                    Button(T("在 Finder 中显示", "Show in Finder")) { NSWorkspace.shared.open(store.dir) }
                }
                LabeledContent(T("日志", "Logs")) {
                    Button(T("在 Finder 中显示", "Show in Finder")) { NSWorkspace.shared.open(store.logs) }
                }
                PathField(title: "Open-LLM-VTuber", path: $store.s.olvDir, directory: true)
            }
            Section {
                LabeledContent(T("版本", "Version"), value: "LunaMoth \(appVersion)")
                if let repo = store.repo {
                    LabeledContent(T("仓库", "Checkout"), value: (repo.path as NSString).abbreviatingWithTildeInPath)
                }
            }
        }
        .pane()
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
