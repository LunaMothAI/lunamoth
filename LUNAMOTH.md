# LunaMoth 月蛾

> 会说话、有脸的 Freefall。你说一句，她去点；她要跟你说话时，不再把字打在屏幕上，而是开口说出来，Live2D 形象跟着对口型、换表情；你一插话，她就停下。

LunaMoth 是 [Freefall](https://github.com/walidboulanouar/freefall)（OpenAI Skydive 的开源替代，MIT）的分支，加上一个角色层：

- **说出来**：Freefall 的每句 `say` 都交给 TTS 念，而不只是显示在气泡里
- **有形象**：直接使用 [Open-LLM-VTuber](https://github.com/Open-LLM-VTuber/Open-LLM-VTuber) 的 Live2D 网页前端，口型、表情、字幕都有
- **能打断**：你一开口她就停，任务停止时她也停
- **角色卡**：读 SillyTavern V1/V2/V3 卡（JSON 或 PNG），默认是 [OpenChara](https://github.com/OpenChara/OpenCharaAgent) 的 LunaMoth 月蛾
- **MCP**：`lunamoth mcp` 让任何 agent 都能用这个角色说话

设计见 [docs/lunamoth/ARCHITECTURE.md](docs/lunamoth/ARCHITECTURE.md)，计划见 [docs/lunamoth/ROADMAP.md](docs/lunamoth/ROADMAP.md)。

## 快速开始（不需要模型）

```bash
git clone https://github.com/LunaMothAI/lunamoth && cd lunamoth
git switch character/scaffold
uv venv --python 3.13 .venv && uv pip install -e ".[dev]" --python .venv/bin/python

# 形象前端：Open-LLM-VTuber（只用它的前端和 Live2D 模型，不需要它的后端）
git clone --depth 1 --recurse-submodules --shallow-submodules \
  https://github.com/Open-LLM-VTuber/Open-LLM-VTuber.git ../Open-LLM-VTuber

.venv/bin/lunamoth doctor --olv-dir ../Open-LLM-VTuber
.venv/bin/lunamoth serve  --olv-dir ../Open-LLM-VTuber      # http://127.0.0.1:12393
.venv/bin/python scripts/lunamoth_demo.py                    # 回放一段 Freefall 事件
```

## 接上 Freefall

```bash
lunamoth serve --olv-dir ../Open-LLM-VTuber &
FREEFALL_CHARACTER_TAP=ws://127.0.0.1:12393/v1/tap freefall serve
```

在 Freefall 的设置里把 **Speak replies** 关掉，免得同一句话说两遍。

## 给其他 agent 用（MCP）

```bash
claude mcp add freefall -- freefall mcp      # 操控电脑
claude mcp add lunamoth -- lunamoth mcp      # 用角色说话
```

## 配置（环境变量）

| 变量 | 默认值 | 说明 |
|---|---|---|
| `LUNAMOTH_CARD` | 内置人设 | SillyTavern 卡（.json / .png） |
| `LUNAMOTH_TTS` | `fake` | `fake` · `silent` · `macos-say` · `openai-compat` |
| `LUNAMOTH_TTS_BASE_URL` / `_MODEL` / `_VOICE` | | openai-compat 用 |
| `LUNAMOTH_TTS_API_KEY` | | openai-compat 用 |
| `LUNAMOTH_OLV_DIR` | | Open-LLM-VTuber 仓库所在目录 |
| `LUNAMOTH_LIVE2D_MODEL` | `mao_pro` | model_dict.json 里的模型名 |
| `LUNAMOTH_ACKS` | `1` | 任务开始和完成时的应答 |
| `LUNAMOTH_PORT` / `LUNAMOTH_HOST` | `12393` / `127.0.0.1` | |
| `LUNAMOTH_TOKEN` | | 控制 API 和 tap 的 Bearer token |
| `FREEFALL_CHARACTER_TAP` | 关闭 | 在 Freefall 的 brain 那边设置 |

角色卡里可以写 LunaMoth 专用的设置：

```json
"extensions": { "lunamoth": {
  "lines": { "ack": ["嗯，我来。"], "done": ["[joy] 好了。"], "stopped": ["停下了。"], "error": ["唔……"] },
  "emotion_map": { "thinking": 1 },
  "voice": "nova"
}}
```

## 测试

```bash
.venv/bin/python -m pytest tests/test_character_tap.py tests/test_lunamoth_core.py tests/test_lunamoth_runtime.py
```

## 许可

代码：MIT（与 Freefall 相同，见 LICENSE）。Open-LLM-VTuber 的前端（MIT）和 Live2D 示例模型（Live2D 自有许可）都在运行时从它的仓库读取，不放进本仓库。
