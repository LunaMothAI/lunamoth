# LunaMoth 架构

LunaMoth = **Freefall（动手）+ 一个住在桌面上的角色（开口、有脸）**。

Freefall 是 OpenAI Skydive 的开源替代：听你说话、看屏幕、替你点和打字。它想跟你说话时，原本只会把文字写在屏幕上的气泡里。LunaMoth 把这些话交给 TTS 念出来，由桌面角落的 Live2D 桌宠配上口型、表情和说话气泡；你一开口，她就闭嘴。

角色是谁只由一张 SillyTavern 角色卡决定，**harness 尽量少**：卡片内容放在 Freefall prompt 的最前面，后面原样接 Freefall 自己的 prompt。

## 最简 harness（`src/freefall/persona.py`）

```
# {name}
{system_prompt}
{description}
Personality: {personality}
Scenario: {scenario}
Example dialogue: {mes_example}
{post_history_instructions}

{LUNAMOTH_PROMPT}          ← 设置里的附加 Prompt，可留空

---

You are {name}, an agent that operates a macOS computer ...   ← Freefall 自己的 prompt，原样
```

- 只在设置了 `LUNAMOTH_CARD` 时生效；不设置时 prompt 和上游逐字相同
- 空字段直接省略；`{{char}}`、`{{user}}` 会被替换
- 规划（planner）模式、讲解（Guide）模式和 Live 模式的 prompt 都用同一个开头
- 卡片坏了或者找不到：记一条警告，继续用上游的 prompt，不会让 brain 崩掉
- 卡片的 `first_mes` 是开场白：第一个桌宠连上时说一次

## 桌宠（`pet/` + `src/lunamoth/pet_web`）

- **外壳**：`pet/Sources/*.swift`，用 Command Line Tools 编译（`pet/build.sh`），不需要 Xcode
  - `PetApp.swift`：窗口是透明、无边框、置顶的 NSPanel，所有桌面空间都显示，不抢焦点；拖动可以移动，双击可以打字，右键打开她的菜单。WebView 的数据只放在内存里
  - `MothIcon.swift`：菜单栏图标，用 OpenChara 的 `trayTemplate.svg` 轮廓在代码里画成模板图，所以颜色跟着系统菜单栏走；服务停止时画成半透明
  - `Services.swift`：从 `.venv` 启动或停止 `lunamoth serve` 和 `freefall serve`，每 2 秒探测一次状态。设置写进环境变量，Key 从钥匙串读出来，只通过环境变量交给子进程。pid 文件放在 `.lunamoth/run/`，桌宠崩溃后再打开能接管上次的服务；别处启动的服务只显示状态，不去停它
  - `Settings.swift`、`SettingsWindow.swift`：设置存在 `.lunamoth/settings.json`，Key 存在钥匙串（服务名 `ai.lunamoth.pet`）。设置窗口是工具栏标签页加 SwiftUI 分组表单
  - `Debug.swift`：开发用的自检。收到分布式通知 `ai.lunamoth.pet.debug` 后，把自己的窗口截图、菜单结构、服务状态写进 `.lunamoth/debug/`，不需要屏幕录制权限
- **内容**：lunamoth 在 `/pet/` 提供的页面，用 pixi.js 6 加 pixi-live2d-display 0.4 渲染 Live2D。音频走 WebAudio，嘴型（`ParamMouthOpenY`）每一帧跟着实际 RMS 动。气泡在头顶，说完几秒后淡出
- **协议**：`/v1/pet`（`stage/pet.py`）
  - 服务端 → 桌宠：`hello`（名字、模型、开场白）、`speak`（文本、WAV、表情编号）、`emote`、`bubble`、`interrupt`
  - 桌宠 → 服务端：`played`、`text`（打给她的字）、`state`（Live2D 是否加载、音频是否解锁、窗口大小，`/v1/status` 里能看到，用来远程诊断）
- **兜底**：没有 Cubism Core 或模型时，换成一只 CSS 画的小飞蛾，嘴照样会动
- **模型**（`src/lunamoth/live2d.py`）：Live2D 官方免费样例模型的目录（只有 Hiyori 和 Mao），固定在 Live2D/CubismWebSamples 的一个提交上。`lunamoth live2d list / download / import / remove` 管理 `LUNAMOTH_HOME/live2d-models/`；Cubism Core 从 Live2D 官网下载到 `LUNAMOTH_HOME/live2d/`。服务在 `/models/` 和 `/libs/` 提供这些文件。选模型的顺序：已下载或导入的 → Open-LLM-VTuber 的（如果配置了）→ 任何一个已安装的 → 小飞蛾
- **运行中改设置**：桌宠 App 把角色卡、称呼、附加 Prompt 写进 `.lunamoth/persona.json`，大脑（`LUNAMOTH_PERSONA`）每次拼 prompt 都会按修改时间重读它；LunaMoth 服务的 `POST /v1/config` 接收卡片、称呼、语言、Live2D 模型和 TTS，当场换掉，并给桌宠页面发一条 `config` 消息，页面不重连就换模型
- **点击穿透**：页面每 250 毫秒把画面缩成 40 列的透明度网格（加上气泡和输入框的位置）发给 App，App 每秒 30 次看鼠标落在哪一格，空白处就让窗口忽略鼠标
- **默认角色**：`cards/vesper/vesper.{zh,en}.json`（小荧 / Vesper，一张很短的 V2 卡）。桌宠按系统语言选默认卡，界面语言单独设置

## 一张图

```mermaid
flowchart LR
    subgraph Freefall["Freefall（上游，几乎不改）"]
        App["Freefall.app<br/>麦克风 · 屏幕 · 执行"] <-->|ws :8765 协议 v1| Brain["brain<br/>planner · decider · safety gate"]
        Brain --> Emit["Session.emit()"]
    end
    Emit -->|"character_tap<br/>白名单 + 脱敏<br/>ws :12393/v1/tap"| Tap
    subgraph LunaMoth["LunaMoth（新增，src/lunamoth）"]
        Tap["/v1/tap"] --> Director["Director<br/>事件 → 台词/表情/打断"]
        API["/v1/say · emote · interrupt<br/>（控制 API）"] --> Director
        MCP["lunamoth mcp<br/>MCP 工具"] -->|HTTP| API
        Director --> Speaker["Speaker<br/>排队 · 预合成 · 可打断"]
        Speaker --> TTS["TTS 适配器<br/>fake · macos-say · openai-compat · (OpenRouter)"]
        Speaker --> Stage
        Director --> Stage["Stage<br/>桌宠 /v1/pet + OLV /client-ws"]
        Card["SillyTavern 卡<br/>extensions.lunamoth"] --> Director
    end
    Stage -->|ws| Pet["macOS 桌宠<br/>透明置顶窗口 · Live2D · 气泡"]
    Stage -.->|ws，可选| Front["Open-LLM-VTuber 网页前端"]
    Agent["Claude Code / Codex / Cursor"] -->|MCP| MCP
    Agent -->|MCP| FFMCP["freefall mcp"] --> Brain
```

一个端口（默认 12393，沿用 Open-LLM-VTuber 前端的默认值）承载所有东西：桌宠页面和它的 socket、浏览器前端、Live2D 模型、Freefall 的 tap、控制 API。桌宠和浏览器前端同时连着时，每句话两边都会收到（`CompositeStage`）。

## 各部分

### 1. Character tap（对 Freefall 的唯一改动）

`src/freefall/character_tap.py` 加上 `server/session.py` 里的一行。brain 发给 App 的每个事件都经过 `Session.emit`，tap 在这里旁路复制一份。

- **默认关闭。** 只有设置了 `FREEFALL_CHARACTER_TAP=ws://127.0.0.1:12393/v1/tap` 才会工作。
- **只连回环地址。** 其他主机一律拒绝，和 brain 自己的规矩一样。
- **白名单。** 只转发 `say`、`task.updated`、`computer.label.updated`、`live.*` 和 `error`，每种事件也只保留列出的字段。`computer.commands` 只留动词和目标坐标，打的字、元素表、截图、无障碍树、确认框一律不出 brain。
- **永远不阻塞 brain。** 队列有上限（256 条），满了丢掉最旧的一条；对面没人监听就静默重连。

这样跟上游合并时，冲突只可能落在一行上。

### 2. Director（`director.py`）

纯函数、同步，规则全部有单测。它负责把事件变成动作：

| Freefall 事件 | 角色动作 |
|---|---|
| `say` | 念出来（`[joy]` 这类标签决定表情；没有标签时按关键词猜）；3 秒内重复的话去掉 |
| `task.updated` active | 思考表情（`LUNAMOTH_ACKS=1` 时再加一句固定应答） |
| `task.updated` done / stopped | 开心表情 / 打断 |
| `computer.label.updated` Working | 思考表情 |
| `computer.commands` 带坐标 | `Look(x, y)`，留给以后的视线跟随 |
| `live.activity` 用户开口 | **立刻打断**（插话） |
| `live.state` on | Live 模式：实时模型自带声音，`say` 只显示字幕不念，避免说两遍 |
| `error` | 难过表情 + 气泡 |

默认她只说模型让她说的话（Freefall 的 `say`），人设全部来自卡片。表情映射和音色可以选填在卡片的 `data.extensions.lunamoth` 里。

### 3. Speaker（`speech/speaker.py`）

一次只说一句。说这句的同时预合成下一句；`interrupt()` 会清空队列、取消正在播的、通知 Stage 停下。打断后迟到的合成结果按代号（generation）丢弃。

### 4. TTS（`speech/tts.py`）

| 后端 | 用途 |
|---|---|
| `fake`（默认） | 几乎听不见的低语，按音节起伏，嘴会动；无模型、不联网 |
| `silent` | 纯静音，测试用 |
| `macos-say` | 系统自带的 `say` |
| `openai-compat` | `POST {base}/audio/speech`，兼容 OpenAI 接口的服务都能用 |
| OpenRouter | 等拿到 key 再接（ROADMAP） |

### 5. Stage（`stage/olv.py`）

Open-LLM-VTuber 的前端是预编译好的 React + Live2D，本来要配它自己的后端（ASR、LLM、TTS 一整套）。LunaMoth **只实现前端需要的那部分协议**，所以前端原样可用，OLV 的后端完全不需要：

```
连接  → full-text, set-model-and-conf（Live2D 模型）
一句  → control conversation-chain-start
      → audio {audio: wav base64, volumes: 每 20ms 的响度, display_text, actions.expressions}
      → backend-synth-complete … 等 frontend-playback-complete …
      → force-new-message, control conversation-chain-end
打断  → interrupt-signal
```

麦克风归 Freefall 管：不发 `start-mic`，前端传来的音频一律忽略。前端输入框里打的字交给 `on_user_text`（现在只显示成字幕，以后转给 Freefall 当任务）。

### 6. 控制 API 和 MCP

- `POST /v1/say {text, emotion?, interrupt?}`、`/v1/emote`、`/v1/interrupt`、`/v1/event`（开发用：注入一个和 brain 格式相同的事件）、`GET /v1/status`
- 只接受回环地址的连接；设置了 `LUNAMOTH_TOKEN` 时还要带 Bearer token
- `lunamoth mcp`（stdio）提供 `lunamoth_say`、`lunamoth_emote`、`lunamoth_interrupt`、`lunamoth_status` 四个工具。**任何 agent 都能一边通过 `freefall mcp` 操控电脑，一边通过 `lunamoth mcp` 用这个角色说话**，不用再把话打在屏幕上。

## 为什么这样搭

- **旁路，不当中间人。** 也可以在 App 和 brain 之间做一个 WebSocket 代理，完全不改 Freefall。但 App 发现 8765 端口有人应答，就不会再自己启动 brain，还得处理 owner HMAC，比加一行旁路复杂得多。
- **Director 是纯函数。** 角色“该不该说话”的规则会被反复调整，纯函数加单测改起来最放心。
- **复用 OLV 前端，不复用 OLV 后端。** 形象渲染、口型、字幕都是现成的；对话、听写、思考都已经在 Freefall 里，不需要第二套。
- **一个端口。** 前端默认连 12393，用户什么都不用配。

## 目录

```
src/freefall/character_tap.py     tap（Freefall 侧）
src/freefall/persona.py           角色卡 → prompt 最前面（Freefall 侧）
pet/                              macOS 桌宠：Sources/*.swift、Assets/（OpenChara 的图标）、build.sh、Info.plist
src/lunamoth/
  config.py                       LUNAMOTH_* 环境变量
  persona/  card.py __init__.py   SillyTavern V1/V2/V3、PNG 卡；默认人设和台词
  emotion.py                      标签、关键词、表情编号映射
  director.py                     事件 → 动作
  speech/   audio.py tts.py speaker.py
  stage/    __init__.py olv.py pet.py   Stage 接口、OLV 网页前端、桌宠、CompositeStage
  pet_web/  index.html pet.js pet.css vendor/   桌宠页面
  runtime.py                      Character：把上面几块接起来
  app.py                          Starlette 应用（全部路由）
  mcp_server.py                   lunamoth mcp
  cli.py                          serve · mcp · say · card · doctor
scripts/lunamoth_demo.py          回放一段 brain 事件，不需要模型
scripts/lunamoth_brain_smoke.py   真实 brain + fake:demo 脚本模型 → tap → 桌宠
scripts/lunamoth_up.sh            make pet：编译并打开桌宠（由桌宠启动服务）
tests/test_character_tap.py tests/test_lunamoth_*.py
```
