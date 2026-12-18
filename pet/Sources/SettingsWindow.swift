// The Settings window: toolbar tabs (General, Character, Appearance, Model, Voice)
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
        tab("模型", "Model", "cpu", ModelPane())
        tab("语音", "Voice", "waveform", VoicePane())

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
                    Text(T("更改会在重启服务后生效", "Restart the services to apply your changes"))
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
            RestartNotice()
            Section {
                Picker(T("角色卡", "Card"), selection: choice) {
                    Text(T("默认（跟随系统语言）", "Default (system language)")).tag("")
                    Divider()
                    Text("小Q").tag("builtin:zh")
                    Text("Quinn").tag("builtin:en")
                    Divider()
                    Text(choice.wrappedValue == "custom" ? (store.s.cardPath as NSString).lastPathComponent : T("其他卡片…", "Other card…"))
                        .tag("custom")
                }
                if let card {
                    HStack(spacing: 12) {
                        if let a = card.avatar, let img = NSImage(contentsOfFile: a) {
                            Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                                .frame(width: 44, height: 44).clipShape(Circle())
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(card.name + (card.version.isEmpty ? "" : "  ·  \(card.version)")).font(.headline)
                            if !card.tagline.isEmpty { Text(card.tagline).foregroundStyle(.secondary) }
                        }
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
                Footnote(T("给模型的提示词依次是：角色卡 → 这里的内容 → Freefall 自己的提示词。可以留空。",
                           "The model sees: the card → this text → Freefall's own prompt. Can be empty."))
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
            RestartNotice()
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

// MARK: Model

struct ModelPane: View {
    @EnvironmentObject var store: SettingsStore
    var planners: [(String, String)] {
        [("anthropic/claude-haiku-5.5", T("Freefall 实测最稳", "most reliable in Freefall's tests")),
         ("google/gemini-3.1-flash-lite", T("更便宜", "cheaper"))]
    }
    var body: some View {
        Form {
            RestartNotice()
            Section {
                SecureField("API Key", text: $store.openRouterKey, prompt: Text("sk-or-…"))
            } header: {
                Text("OpenRouter")
            } footer: {
                HStack(spacing: 4) {
                    Footnote(T("保存在钥匙串里。没有 Key 时只启动角色，不启动大脑。",
                               "Kept in the Keychain. Without a key only the character starts, not the brain."))
                    Link(T("获取 Key", "Get a key"), destination: URL(string: "https://openrouter.ai/keys")!).font(.footnote)
                }
            }
            Section {
                LabeledContent(T("规划模型", "Planner")) {
                    HStack(spacing: 4) {
                        TextField("", text: $store.s.plannerModel).labelsHidden()
                        Menu {
                            ForEach(planners, id: \.0) { id, note in
                                Button("\(id)  —  \(note)") { store.s.plannerModel = id }
                            }
                        } label: { Image(systemName: "chevron.up.chevron.down") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    }
                }
                TextField(T("安全检查", "Safety check"), text: $store.s.decider, prompt: Text("local"))
            } header: {
                Text(T("大脑", "Brain"))
            } footer: {
                Footnote(T("规划模型负责看屏幕、决定点哪里，也决定她怎么说话；填 OpenRouter 上的模型 ID。安全检查默认用本地规则（local），也可以填 structured:openrouter:<模型>。",
                           "The planner looks at the screen, decides where to click, and how she talks: an OpenRouter model id. The safety check uses local rules by default, or structured:openrouter:<model>."))
            }
            Section {
                TextField(T("语音识别", "Speech to text"), text: $store.s.stt, prompt: Text("off"))
                Picker(T("语言", "Language"), selection: $store.s.sttLanguage) {
                    Text("中文").tag("zh")
                    Text("English").tag("en")
                    Text("日本語").tag("ja")
                    Text(T("自动", "Auto")).tag("auto")
                }
            } header: {
                Text(T("听你说话", "Listening"))
            } footer: {
                Footnote(T("对着 Freefall 说话时用的语音识别，off 为关闭。例如 openai:gpt-4o-mini-transcribe（需要 OpenAI Key，可写在设置文件的 env 里）。",
                           "Speech to text when you talk to Freefall; off turns it off. For example openai:gpt-4o-mini-transcribe (needs an OpenAI key, which can go in the settings file's env)."))
            }
        }
        .pane()
    }
}

// MARK: Voice

struct VoicePane: View {
    @EnvironmentObject var store: SettingsStore
    @EnvironmentObject var services: Services
    var body: some View {
        Form {
            RestartNotice()
            Section {
                Picker(T("引擎", "Engine"), selection: $store.s.ttsEngine) {
                    Text(T("占位音（只动嘴）", "Placeholder (mouth only)")).tag("fake")
                    Text(T("静音", "Silent")).tag("silent")
                    Text(T("macOS 朗读", "macOS speech")).tag("macos-say")
                    Text(T("OpenAI 兼容接口", "OpenAI-compatible API")).tag("openai-compat")
                }
                if store.s.ttsEngine == "openai-compat" {
                    TextField(T("接口地址", "Endpoint"), text: $store.s.ttsBaseURL, prompt: Text("https://…/v1"))
                    TextField(T("模型", "Model"), text: $store.s.ttsModel, prompt: Text("gpt-4o-mini-tts"))
                    TextField(T("音色", "Voice"), text: $store.s.ttsVoice, prompt: Text("alloy"))
                    SecureField("API Key", text: $store.ttsKey)
                }
            } header: {
                Text(T("把她的话念出来", "Her voice"))
            } footer: {
                Footnote(store.s.ttsEngine == "openai-compat"
                    ? T("任何兼容 POST /audio/speech 的服务都可以。Key 保存在钥匙串里。",
                        "Any service with POST /audio/speech works. The key is kept in the Keychain.")
                    : T("占位音不发出真正的声音，只让嘴型和气泡动起来，适合先试流程。",
                        "The placeholder makes no real sound: only the mouth and bubble move. Good for trying things out."))
            }
            Section {
                HStack {
                    Text(services.character.isUp ? T("让她说一句话试试。", "Have her say something.")
                                                 : T("角色服务没在运行。", "The character is not running."))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(T("试听", "Preview")) { services.preview() }.disabled(!services.character.isUp)
                }
            }
        }
        .pane()
    }
}
