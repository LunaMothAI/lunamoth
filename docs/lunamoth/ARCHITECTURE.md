# LunaMoth 架构

LunaMoth = **Freefall（动手）+ 一个角色（开口、有脸）**。

Freefall 是 OpenAI Skydive 的开源替代：听你说话、看屏幕、替你点和打字。它想跟你说话时，原本只会把文字写在屏幕上的气泡里。LunaMoth 把这些话交给 TTS 念出来，配上 Live2D 形象的口型和表情；你一开口，她就闭嘴。角色是谁由一张 SillyTavern 角色卡决定，默认是 OpenChara 的 LunaMoth 月蛾。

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
        Director --> Stage["Stage<br/>OLV 协议 /client-ws"]
        Card["SillyTavern 卡<br/>extensions.lunamoth"] --> Director
    end
    Stage -->|ws| Front["Open-LLM-VTuber 前端<br/>Live2D · 口型 · 字幕"]
    Agent["Claude Code / Codex / Cursor"] -->|MCP| MCP
    Agent -->|MCP| FFMCP["freefall mcp"] --> Brain
```

一个端口（默认 12393，沿用 Open-LLM-VTuber 前端的默认值）承载所有东西：前端静态文件、Live2D 模型、前端 WebSocket、Freefall 的 tap、控制 API。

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
| `task.updated` active（用户发起） | 思考表情 + 一句应答（“嗯，我来。”），每个任务只说一次 |
| `task.updated` done / stopped | 开心表情 + “好了。” / 打断 + “停下了。” |
| `computer.label.updated` Working | 思考表情 |
| `computer.commands` 带坐标 | `Look(x, y)`，留给以后的视线跟随 |
| `live.activity` 用户开口 | **立刻打断**（插话） |
| `live.state` on | Live 模式：实时模型自带声音，`say` 只显示字幕不念，避免说两遍 |
| `error` | 难过表情 + 字幕 + 一句话 |

台词、表情映射、音色都可以写在角色卡的 `data.extensions.lunamoth` 里（见 `persona/card.py`），一张卡同时决定人设和桌面角色的行为。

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
src/lunamoth/
  config.py                       LUNAMOTH_* 环境变量
  persona/  card.py __init__.py   SillyTavern V1/V2/V3、PNG 卡；默认人设和台词
  emotion.py                      标签、关键词、表情编号映射
  director.py                     事件 → 动作
  speech/   audio.py tts.py speaker.py
  stage/    __init__.py olv.py    Stage 接口、记录用 Stage、OLV 前端
  runtime.py                      Character：把上面几块接起来
  app.py                          Starlette 应用（全部路由）
  mcp_server.py                   lunamoth mcp
  cli.py                          serve · mcp · say · card · doctor
scripts/lunamoth_demo.py          回放一段 brain 事件，不需要模型
tests/test_character_tap.py tests/test_lunamoth_*.py
```
