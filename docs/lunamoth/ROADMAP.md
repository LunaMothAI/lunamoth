# LunaMoth 路线图

## 阶段 0：骨架（当前，2026-12-18）✅

- [x] Freefall character tap：默认关闭、只连回环、白名单、不阻塞
- [x] Director 规则：说话、应答、完成、停止、插话打断、Live 模式、报错
- [x] 可打断的 Speaker，带预合成
- [x] TTS 适配器：fake / silent / macos-say / openai-compat
- [x] OLV 前端协议 Stage：直接用预编译前端，不需要 OLV 后端
- [x] 控制 API 和 `lunamoth mcp`
- [x] 读 SillyTavern V1/V2/V3 JSON 和 PNG 卡，`extensions.lunamoth`
- [x] 测试：37 项，其中一项端到端（真实 tap → uvicorn → 模拟前端）
- [x] 演示脚本：不需要模型也能看到她说话、换表情、被打断

## 阶段 1：接上模型（等 OpenRouter key）

先做（采纳 Gemini 4 Neon 评审的意见，2026-12-18）：

- [ ] **防回声自激**：外放时她自己的声音会被 Freefall 的麦克风听到，触发“用户在说话”而打断自己。Stage 播放期间对 `live.activity` 加门控，或者依赖回声消除，文档里推荐戴耳机
- [ ] **语音确认安全闸**：tap 只透出高风险操作的摘要（`confirm.request` 的标题），她换上询问的表情问“要继续吗？”，你说“好”或“停”就放行或取消。必须仍由 Freefall 的安全闸做最终判定
- [ ] 先用 `openai-compat` 跑通真实语音，不必等 OpenRouter

- [ ] OpenRouter TTS 适配器（音频输出模型），中文优先；流式输出，首个音频块尽快到达
- [ ] **Persona styler**（Neon 建议砍掉，改为直接把人设注入 planner；两个都试，比较延迟和口吻）：把 Freefall 平铺直叙的 `say`（“Opening Settings”）改写成角色口吻，同时打上情绪标签。要有延迟上限（比如 800ms），超时就照原文念
- [ ] 把角色卡的 system prompt 和人设，作为额外的人设说明交给 Freefall 的 planner（由 planner 自己决定说什么，而不是事后改写）
- [ ] 从 OpenCharaAgent 拉取 LunaMoth 月蛾的正式卡片（`lunamoth card` / `LUNAMOTH_CARD`）

## 阶段 2：真正的全双工

- [ ] Live 模式的语音 → 口型：tap 转发 `emit_media(kind=3)` 的 PCM，Stage 实时算响度驱动嘴型（现在 Live 模式只显示字幕）
- [ ] 把 Live 模式换成开源全双工模型（MiniCPM-o 4.5 中文 / PersonaPlex 英文），用角色卡的音色和人设
- [ ] 应答、附和（“嗯”、“好”）不经过 planner，由 decider 直接触发

## 阶段 3：自己的形象和前端

- [ ] LunaMoth 自己的前端：视线跟着 `Look(x, y)`（她看着自己要点的地方）、透明背景的桌面挂件、悬浮在 Freefall 的光标旁边
- [ ] OpenCharaAgent 卡片工作室生成的立绘、表情包 → 2D 形象（不用 Live2D 也能动）
- [ ] 前端输入框里打的字 → 通过 `freefall mcp` 交给 Freefall 当任务

## 阶段 4：直播

- [ ] OBS：形象画面和屏幕画面分开（给 agent 看的屏幕 ≠ 给观众看的合成画面）
- [ ] 弹幕 → 任务候选（必须经过安全闸，默认只解说、不操作）
- [ ] 回声：直播音频不能进 Freefall 的麦克风

## 命名

`LUNAMOTH_*` 环境变量和卡片里的 `extensions.lunamoth` 都跟项目名绑在一起。如果要改名，越早改越便宜（Neon 的提醒）。

## 已知限制

- Live 模式下目前只有字幕，没有口型（等阶段 2）
- `look()` 在 OLV 前端上什么也不做
- Live2D 示例模型（mao_pro、shizuku）遵循 Live2D 自己的许可，**不放进本仓库**，运行时从 Open-LLM-VTuber 的仓库读取
