// The Settings window: toolbar tabs (General, Character, Model, Voice) with grouped
// forms, like System Settings panes. Changes save as you type; if the services
// are running, a line at the top offers to restart them so the change applies.

import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

final class SettingsWindowController: NSWindowController {
    convenience init(store: SettingsStore, services: Services) {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.canPropagateSelectedChildViewControllerTitle = true
        func tab<V: View>(_ title: String, _ symbol: String, _ view: V) {
            let host = NSHostingController(rootView: view.environmentObject(store).environmentObject(services))
            host.sizingOptions = .preferredContentSize
            host.title = title
            let item = NSTabViewItem(viewController: host)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            tabs.addTabViewItem(item)
        }
        tab("通用", "gearshape", GeneralPane())
        tab("角色", "person.crop.square", CharacterPane())
        tab("模型", "cpu", ModelPane())
        tab("语音", "waveform", VoicePane())

        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.center()
        self.init(window: window)
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        // Open with nothing selected, like System Settings (SwiftUI would focus the first field).
        DispatchQueue.main.async { self.window?.makeFirstResponder(nil) }
    }
}

// MARK: shared bits

private let paneWidth: CGFloat = 500

struct RestartNotice: View {
    @EnvironmentObject var services: Services
    var body: some View {
        if services.needsRestart {
            Section {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.clockwise.circle.fill").foregroundStyle(.secondary).font(.title3)
                    Text("更改会在重启服务后生效")
                    Spacer()
                    Button("重启服务") { services.restart() }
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
        case .starting: return .yellow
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
                    Text("未选择").foregroundStyle(.tertiary)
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
                Button("选择…") { choose() }
                if !path.isEmpty {
                    Button { path = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless).foregroundStyle(.tertiary).help("清除")
                }
            }
        }
    }
    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = directory
        panel.canChooseFiles = !directory
        if !types.isEmpty { panel.allowedContentTypes = types }
        if !path.isEmpty { panel.directoryURL = URL(fileURLWithPath: path).deletingLastPathComponent() }
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { path = url.path }
    }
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
            Section("服务") {
                LabeledContent("角色服务") { StateLabel(state: services.character) }
                LabeledContent("Freefall 大脑") { StateLabel(state: services.brain) }
                HStack {
                    Button("打开日志") { NSWorkspace.shared.open(store.logs) }
                    Spacer()
                    if services.anyUp {
                        Button("重启") { services.restart() }.disabled(!services.ours)
                        Button("停止") { services.stop() }.disabled(!services.ours)
                    } else {
                        Button("启动") { services.start() }.keyboardShortcut(.defaultAction)
                    }
                }
            }
            Section {
                Toggle("打开 LunaMoth 时自动启动服务", isOn: $store.s.autoStart)
                Toggle("登录时打开 LunaMoth", isOn: $loginItem)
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
            Section {
                PathField(title: "Live2D 模型来源", path: $store.s.olvDir, directory: true)
                TextField("角色服务端口", value: $store.s.port, format: .number.grouping(.never))
                TextField("大脑端口", value: $store.s.brainPort, format: .number.grouping(.never))
            } header: {
                Text("高级")
            } footer: {
                Footnote("Live2D 模型和 Cubism Core 从 Open-LLM-VTuber 的仓库读取。\(store.repo.map { "\n代码目录：" + ($0.path as NSString).abbreviatingWithTildeInPath } ?? "")")
            }
        }
        .formStyle(.grouped)
        .frame(width: paneWidth)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: Character

struct CharacterPane: View {
    @EnvironmentObject var store: SettingsStore
    var body: some View {
        let card = CardPreview.read(store.s.cardPath)
        Form {
            RestartNotice()
            Section {
                PathField(title: "角色卡", path: $store.s.cardPath, types: [.json, .png])
                if let card {
                    LabeledContent("名字") { Text("\(card.name)  ·  \(card.spec)").foregroundStyle(.secondary) }
                    if !card.greeting.isEmpty {
                        LabeledContent("开场白") {
                            Text(card.greeting).foregroundStyle(.secondary).lineLimit(3).multilineTextAlignment(.trailing)
                        }
                    }
                } else if !store.s.cardPath.isEmpty {
                    Footnote("读不出这张卡。支持 SillyTavern 的 .json 和 .png 卡。")
                }
                TextField("你的称呼", text: $store.s.userName, prompt: Text("你"))
            } header: {
                Text("角色卡")
            } footer: {
                Footnote("SillyTavern 角色卡（V1 / V2 / V3，.json 或 .png）。卡片里的 {{user}} 会换成你的称呼。")
            }
            Section {
                TextEditor(text: $store.s.extraPrompt)
                    .font(.body)
                    .frame(minHeight: 110)
                    .scrollContentBackground(.hidden)
                    .overlay(alignment: .topLeading) {
                        if store.s.extraPrompt.isEmpty {
                            Text("例如：回答尽量简短；做事前先用一句话告诉我你打算怎么做。")
                                .foregroundStyle(.tertiary).padding(.leading, 5).allowsHitTesting(false)
                        }
                    }
            } header: {
                Text("附加 Prompt")
            } footer: {
                Footnote("给模型的提示词依次是：角色卡 → 这里的内容 → Freefall 自己的提示词。可以留空。")
            }
            Section("形象") {
                TextField("Live2D 模型", text: $store.s.live2dModel, prompt: Text("mao_pro"))
            }
        }
        .formStyle(.grouped)
        .frame(width: paneWidth)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: Model

struct ModelPane: View {
    @EnvironmentObject var store: SettingsStore
    let planners = [
        ("anthropic/claude-haiku-5.5", "Freefall 实测最稳"),
        ("google/gemini-3.1-flash-lite", "更便宜"),
    ]
    var body: some View {
        Form {
            RestartNotice()
            Section {
                SecureField("API Key", text: $store.openRouterKey, prompt: Text("sk-or-…"))
            } header: {
                Text("OpenRouter")
            } footer: {
                HStack(spacing: 4) {
                    Footnote("保存在钥匙串里。没有 Key 时只启动角色，不启动大脑。")
                    Link("获取 Key", destination: URL(string: "https://openrouter.ai/keys")!).font(.footnote)
                }
            }
            Section {
                LabeledContent("规划模型") {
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
                TextField("安全检查", text: $store.s.decider, prompt: Text("local"))
            } header: {
                Text("大脑")
            } footer: {
                Footnote("规划模型负责看屏幕、决定点哪里，也决定她怎么说话；填 OpenRouter 上的模型 ID。安全检查默认用本地规则（local），也可以填 structured:openrouter:<模型>。")
            }
            Section {
                TextField("语音识别", text: $store.s.stt, prompt: Text("off"))
                Picker("语言", selection: $store.s.sttLanguage) {
                    Text("中文").tag("zh")
                    Text("English").tag("en")
                    Text("日本語").tag("ja")
                    Text("自动").tag("auto")
                }
            } header: {
                Text("听你说话")
            } footer: {
                Footnote("对着 Freefall 说话时用的语音识别，off 为关闭。例如 openai:gpt-4o-mini-transcribe（需要 OpenAI Key，可写在设置文件的 env 里）。")
            }
        }
        .formStyle(.grouped)
        .frame(width: paneWidth)
        .fixedSize(horizontal: false, vertical: true)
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
                Picker("引擎", selection: $store.s.ttsEngine) {
                    Text("占位音（只动嘴）").tag("fake")
                    Text("静音").tag("silent")
                    Text("macOS 朗读").tag("macos-say")
                    Text("OpenAI 兼容接口").tag("openai-compat")
                }
                if store.s.ttsEngine == "openai-compat" {
                    TextField("接口地址", text: $store.s.ttsBaseURL, prompt: Text("https://…/v1"))
                    TextField("模型", text: $store.s.ttsModel, prompt: Text("gpt-4o-mini-tts"))
                    TextField("音色", text: $store.s.ttsVoice, prompt: Text("alloy"))
                    SecureField("API Key", text: $store.ttsKey)
                }
            } header: {
                Text("把她的话念出来")
            } footer: {
                Footnote(store.s.ttsEngine == "openai-compat"
                    ? "任何兼容 POST /audio/speech 的服务都可以。Key 保存在钥匙串里。"
                    : "占位音不发出真正的声音，只让嘴型和气泡动起来，适合先试流程。")
            }
            Section {
                HStack {
                    Text(services.character.isUp ? "让她说一句话试试。" : "角色服务没在运行。").foregroundStyle(.secondary)
                    Spacer()
                    Button("试听") { services.preview() }.disabled(!services.character.isUp)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: paneWidth)
        .fixedSize(horizontal: false, vertical: true)
    }
}
