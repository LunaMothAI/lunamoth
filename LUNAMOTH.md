# LunaMoth 月蛾

> 住在 macOS 桌面上的 Freefall。你说一句，她去点、去打字；她想跟你说话时，不再把字打在屏幕上，而是站在桌面角落里开口说，头顶冒出气泡，嘴型跟着声音动；你一插话，她就停下。

LunaMoth 是 [Freefall](https://github.com/walidboulanouar/freefall)（OpenAI Skydive 的开源替代，MIT）的分支，在它上面加了三样东西：

1. **桌宠**（`pet/`）：一个透明、置顶、没有 Dock 图标的小窗口，里面是 Live2D 角色和说话气泡。可以拖到任何地方，双击可以打字给她，菜单栏的 🦋 用来显示/隐藏、取消置顶、退出
2. **声音**：Freefall 的每句 `say` 都交给 TTS 念出来，嘴型跟着实际音量动；你开口或任务停止时立刻打断
3. **最简 harness**：设置 `LUNAMOTH_CARD` 指向一张 SillyTavern 角色卡，卡片内容就放在 Freefall prompt 的最前面，后面原样接 Freefall 自己的 prompt（只把 “You are Freefall” 换成角色名）。没有别的指令

设计见 [docs/lunamoth/ARCHITECTURE.md](docs/lunamoth/ARCHITECTURE.md)，计划见 [docs/lunamoth/ROADMAP.md](docs/lunamoth/ROADMAP.md)。

## 跑起来（不需要模型）

```bash
git clone https://github.com/LunaMothAI/lunamoth && cd lunamoth
git switch character/scaffold
uv venv --python 3.13 .venv && uv pip install -e ".[dev]" --python .venv/bin/python

# Live2D 模型和 Cubism Core 从 Open-LLM-VTuber 的仓库读取（不放进本仓库）
git clone --depth 1 --recurse-submodules --shallow-submodules \
  https://github.com/Open-LLM-VTuber/Open-LLM-VTuber.git ../upstream/Open-LLM-VTuber

make pet                                   # 编译桌宠 → 启动 lunamoth → 打开桌宠
.venv/bin/python scripts/lunamoth_demo.py  # 回放一段 Freefall 事件：她会说话、换表情、被打断
LUNAMOTH_CARD=card.json .venv/bin/python scripts/lunamoth_brain_smoke.py "打开系统设置"
                                           # 真实的 Freefall brain + 脚本模型，dry-run
```

编译桌宠只需要 Command Line Tools（`xcode-select --install`），不需要 Xcode。没有 Live2D 模型时，桌宠会换成一只内置的小飞蛾。

## 接上真正的 Freefall

```bash
make pet
FREEFALL_CHARACTER_TAP=ws://127.0.0.1:12393/v1/tap LUNAMOTH_CARD=~/cards/lunamoth.png \
  .venv/bin/freefall serve --provider openrouter:<规划模型>
open app/build/Freefall.app     # Freefall 的 App 发现 brain 已经在跑，会直接连上去
```

- `LUNAMOTH_CARD` 只需设置一次：lunamoth 用它决定名字和开场白（`first_mes`），brain 用它组 prompt。两边都要能读到它，所以 `make pet` 和 `freefall serve` 都从同一个 shell 启动
- 在 Freefall 的设置里把 **Speak replies** 关掉，不然同一句话会说两遍

## 给其他 agent 用（MCP）

```bash
claude mcp add freefall -- freefall mcp      # 操控电脑
claude mcp add lunamoth -- lunamoth mcp      # 让桌宠说话、换表情
```

## 配置（环境变量）

| 变量 | 默认值 | 说明 |
|---|---|---|
| `LUNAMOTH_CARD` | 不设置 | SillyTavern 卡（.json / .png）。不设置时 prompt 和上游完全一样 |
| `LUNAMOTH_USER` | `the user` | 卡片里 `{{user}}` 替换成什么（中文卡建议填 `你`） |
| `LUNAMOTH_TTS` | `fake` | `fake`（几乎无声的占位音，嘴会动）· `silent` · `macos-say` · `openai-compat` |
| `LUNAMOTH_TTS_BASE_URL` / `_MODEL` / `_VOICE` / `_API_KEY` | | openai-compat 用 |
| `LUNAMOTH_OLV_DIR` | | Open-LLM-VTuber 仓库所在目录（Live2D 模型、Cubism Core） |
| `LUNAMOTH_LIVE2D_MODEL` | `mao_pro` | model_dict.json 里的模型名 |
| `LUNAMOTH_ACKS` | `0` | 设为 1 时，任务开始和结束会说一句固定的应答 |
| `LUNAMOTH_PORT` | `12393` | |
| `LUNAMOTH_TOKEN` | | 控制 API 和 tap 的 Bearer token |
| `FREEFALL_CHARACTER_TAP` | 关闭 | 在 Freefall 的 brain 那边设置 |

## 测试

```bash
make lunamoth-test     # 44 项：tap、角色卡 prompt、Director、Speaker、桌宠协议、brain → 桌宠端到端
```

## 许可

代码：MIT（与 Freefall 相同，见 LICENSE）。`src/lunamoth/pet_web/vendor` 里的 pixi.js 和 pixi-live2d-display 是 MIT。Live2D Cubism Core 和示例模型遵循 Live2D 自己的许可，运行时从 Open-LLM-VTuber 的仓库读取，不放进本仓库。
