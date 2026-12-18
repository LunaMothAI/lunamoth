# LunaMoth V1

> 住在 macOS 桌面上的 Freefall。你说一句，她去点、去打字；她想跟你说话时，不再把字打在屏幕上，而是站在桌面角落里开口说，头顶冒出气泡，嘴型跟着声音动；你一插话，她就停下。

LunaMoth 是 [Freefall](https://github.com/walidboulanouar/freefall)（OpenAI Skydive 的开源替代，MIT）的分支，在它上面加了三样东西：

1. **桌宠**（`pet/`）：一个透明、置顶、没有 Dock 图标的小窗口，里面是 Live2D 角色和说话气泡。它同时是整个 LunaMoth 的入口：负责启动、停止后台服务，也有设置窗口
2. **声音**：Freefall 的每句 `say` 都交给 TTS 念出来，嘴型跟着实际音量动；你开口或任务停止时立刻打断
3. **最简 harness**：给模型的 prompt 依次是：角色卡 → 你在设置里写的附加 Prompt（可留空）→ Freefall 自己的 prompt（只把 “You are Freefall” 换成角色名）。没有别的指令

设计见 [docs/lunamoth/ARCHITECTURE.md](docs/lunamoth/ARCHITECTURE.md)，计划见 [docs/lunamoth/ROADMAP.md](docs/lunamoth/ROADMAP.md)。

## 跑起来（不需要模型）

```bash
git clone https://github.com/LunaMothAI/lunamoth && cd lunamoth
git switch character/scaffold
uv venv --python 3.13 .venv && uv pip install -e ".[dev]" --python .venv/bin/python

make pet                                   # 编译并打开桌宠：第一次会下载 Hiyori 模型，然后启动角色服务
.venv/bin/python scripts/lunamoth_demo.py  # 回放一段 Freefall 事件：她会说话、换表情、被打断
LUNAMOTH_CARD=card.json .venv/bin/python scripts/lunamoth_brain_smoke.py "打开系统设置"
                                           # 真实的 Freefall brain + 脚本模型，dry-run
```

编译桌宠只需要 Command Line Tools（`xcode-select --install`），不需要 Xcode。没有 Live2D 模型时，桌宠会换成一只内置的小飞蛾。

## 默认角色和形象

- **角色**：**小荧 / Vesper**，被屏幕微光吸引来、住在你桌面上的小生物。反应快、嘴有点欠、带点小得意，但干活靠谱、不编结果，危险操作先问你；每句话都很短，方便念出来。人设刻意写得简单：没有世界书，没有复杂背景。`cards/vesper/` 里有中文 `vesper.zh.json` 和英文 `vesper.en.json` 两张卡，都是标准的 Character Card V2 格式（兼容 SillyTavern）。默认用哪张看系统语言；在设置里可以换成任何一张 .json 或 .png 卡。切换界面语言不会更换角色卡
- **从卡片里读什么**：人设字段（system_prompt、description、personality、scenario、mes_example、post_history_instructions）、开场白、世界书里常驻（`constant`）的条目（最多 1500 字），以及 `extensions.chara.user_name`（卡片怎么称呼你）。不读 `alternate_greetings`，也不按关键词触发世界书条目，不做酒馆那一套 harness
- **形象**：Live2D 官方的免费样例模型，目录里只有两个：默认下载的 **Hiyori（桃濑日和）**，也就是 Neuro-sama 早期用的那个模型；以及 **Mao（真绪）**，在设置 → 形象里点一下就能下载。也可以导入你自己的 Cubism 3/4/5 模型（带 `.model3.json` 的文件夹）
- 模型和 Live2D Cubism Core 都是在你自己的机器上从 Live2D 官方下载的，遵循 Live2D 的许可，不放进本仓库。命令行同样能用：

```bash
.venv/bin/lunamoth live2d list
.venv/bin/lunamoth live2d download mao
.venv/bin/lunamoth live2d import ~/Downloads/MyModel
```

## 桌宠怎么用

- **菜单栏的飞蛾**（单色模板图标，和 OpenChara 同一只）：实心表示服务在运行，变淡表示已停止。菜单里能看到角色和大脑的状态，可以启动或停止 LunaMoth、显示或隐藏桌宠、打开日志、打开设置（⌘,）、退出
- **桌宠本身**：拖动可以移动，双击可以打字给她；右键菜单里有：跟她说话、让她安静、大小（小 / 中 / 大）、保持在最前、回到右下角、更换形象、启动或停止、设置、隐藏
- **设置窗口**（四个标签页，中英文界面，默认跟随系统语言）
  - 通用：服务状态，启动、停止、重启，界面语言，打开 LunaMoth 时自动启动服务，登录时打开，端口，版本号
  - 角色：角色卡（默认、小荧、Vesper，或其他卡片），会显示名字、一句话介绍和开场白；你的称呼；附加 Prompt
  - 形象：选择 Live2D 模型、下载、导入、移除
  - 模型与语音，分三块：
    - 大脑：OpenRouter API Key（存在钥匙串里）、规划模型（推荐的几个直接选，也能填别的 OpenRouter 模型）、安全检查（本地规则 / 用规划模型判断 / 自定义）
    - 她的声音：macOS 朗读（可选音色，默认自动：中文句子用中文音色）、在线语音（OpenAI 的模型和音色直接选，或者填其他兼容接口）、占位音、静音，以及试听按钮
    - 听你说话：语音识别（关闭 / OpenAI 快速 / OpenAI 高精度 / 自定义）、OpenAI Key、你说的语言。OpenAI 的 Key 和在线语音共用一个
- 设置改了会自动保存，大多数立即生效、不用重启：
  - 角色卡、你的称呼、附加 Prompt：大脑每一步都会重新读 `.lunamoth/persona.json`，从她的下一步开始用新的人设（Live 模式从下一次对话开始）
  - 形象、语音、界面语言：桌宠当场换模型、换声音、换语言
  - 只有端口、规划模型、安全检查、语音识别这几项要重启大脑，设置窗口顶部会提示“重启”
  - 填进 OpenRouter Key 后，大脑会自动启动
- 桌宠只在角色本身和气泡上接收点击；窗口里空白的地方，点击会落到后面的窗口
- macOS 朗读：句子里有中文时，自动换成中文音色（优先 Tingting），不然英文系统的默认音色会把中文全部跳过
- 退出桌宠时，它启动的服务也会一起停掉。桌宠崩溃后重新打开，会接管上次留下的服务
- 设置保存在 `.lunamoth/settings.json`（不进 git），日志在 `.lunamoth/logs/`。设置文件里的 `env` 字段可以给两个服务额外加环境变量

## 接上真正的 Freefall

1. 打开桌宠的设置 → 模型，填 OpenRouter API Key 和规划模型；在角色页选好卡片
2. 大脑会自动启动，监听 8765 端口，并且已经接到桌宠上
3. 打开 Freefall 的 App（`app/build/Freefall.app`，或者从 Freefall 官网安装）。它发现大脑已经在跑，会直接连上去
4. 在 Freefall 的设置里把 **Speak replies** 关掉，不然同一句话会说两遍

想手动跑（不用桌宠启动）也可以：

```bash
FREEFALL_CHARACTER_TAP=ws://127.0.0.1:12393/v1/tap LUNAMOTH_CARD=~/cards/lunamoth.png \
  .venv/bin/freefall serve --provider openrouter:<规划模型>
```

## 给其他 agent 用（MCP）

```bash
claude mcp add freefall -- freefall mcp      # 操控电脑
claude mcp add lunamoth -- lunamoth mcp      # 让桌宠说话、换表情
```

## 配置（环境变量）

| 变量 | 默认值 | 说明 |
|---|---|---|
| `LUNAMOTH_CARD` | 不设置 | SillyTavern 卡（.json / .png）。不设置时 prompt 和上游完全一样 |
| `LUNAMOTH_USER` | `the user` | 卡片里 `{{user}}` 替换成什么（桌宠默认填 `你`） |
| `LUNAMOTH_PROMPT` | 不设置 | 附加 Prompt，放在角色卡之后、Freefall 的 prompt 之前 |
| `LUNAMOTH_TTS` | `fake` | `fake`（几乎无声的占位音，嘴会动）· `silent` · `macos-say` · `openai-compat` |
| `LUNAMOTH_TTS_BASE_URL` / `_MODEL` / `_VOICE` / `_API_KEY` | | openai-compat 用 |
| `LUNAMOTH_HOME` | `~/Library/Application Support/LunaMoth`（桌宠用 `.lunamoth/`） | Live2D 模型和 Cubism Core 的存放目录 |
| `LUNAMOTH_LIVE2D_MODEL` | `hiyori` | `lunamoth live2d list` 里的模型 id |
| `LUNAMOTH_UI_LANG` | 跟随系统 | 桌宠页面的语言，`zh` 或 `en` |
| `LUNAMOTH_OLV_DIR` | | 可选：Open-LLM-VTuber 仓库，用它的模型和网页前端 |
| `LUNAMOTH_ACKS` | `0` | 设为 1 时，任务开始和结束会说一句固定的应答 |
| `LUNAMOTH_PORT` | `12393` | |
| `LUNAMOTH_TOKEN` | | 控制 API 和 tap 的 Bearer token |
| `FREEFALL_CHARACTER_TAP` | 关闭 | 在 Freefall 的 brain 那边设置 |

## 测试

```bash
make lunamoth-test     # 44 项：tap、角色卡 prompt、Director、Speaker、桌宠协议、brain → 桌宠端到端
```

## 许可

代码：MIT（与 Freefall 相同，见 LICENSE）。`src/lunamoth/pet_web/vendor` 里的 pixi.js 和 pixi-live2d-display 是 MIT。`cards/vesper` 是为本项目写的（MIT）；`pet/Assets` 来自 OpenChara，Apache-2.0。Live2D Cubism Core 和样例模型遵循 Live2D 自己的许可（Proprietary Software License、Free Material License），在你的机器上从 Live2D 官方下载，不放进本仓库。
