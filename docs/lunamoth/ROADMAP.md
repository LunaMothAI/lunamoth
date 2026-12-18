# LunaMoth 路线图

原则：先跑起来；harness 保持最简（角色卡 + Freefall 自己的 prompt）。

## 阶段 0：骨架 + 桌宠（2026-12-18）✅

- [x] Freefall character tap：默认关闭、只连回环地址、白名单、不阻塞 brain、不补发过期事件
- [x] 最简 harness：`LUNAMOTH_CARD` 放在 prompt 最前面（planner、Guide、Live 三种模式）
- [x] macOS 桌宠：透明置顶窗口、Live2D、说话气泡、按实际音量对口型、可拖动、双击打字、菜单栏 🦋
- [x] 可打断的 Speaker，带预合成；你一插话、任务一停止，她就闭嘴
- [x] TTS 适配器：fake / silent / macos-say / openai-compat
- [x] 控制 API 和 `lunamoth mcp`；Open-LLM-VTuber 网页前端作为第二个舞台（可选）
- [x] 44 项测试，包括真实 brain（fake:demo）→ tap → 桌宠的端到端测试
- [x] 在真实桌面上验证过：WebKit 桌宠加载了 Live2D，不用点击就能出声，嘴型峰值达到 1.0

## 阶段 0.5：桌宠变成应用（2026-12-18）✅

- [x] 菜单栏换成 OpenChara 的单色模板飞蛾，实心或变淡表示服务状态
- [x] 右键菜单；设置窗口（通用、角色、模型、语音）；Key 存在钥匙串
- [x] 桌宠负责启动和停止服务；附加 Prompt（`LUNAMOTH_PROMPT`）

## V1（2026-12-18）✅

- [x] 默认角色：小荧 / Vesper（简单的 V2 卡，Neuro-sama 那种 AI 主播的感觉，但是原创角色），默认卡按系统语言选
- [x] 卡片只读人设、开场白和常驻世界书；不读备选开场白，也不按关键词触发世界书
- [x] 中英文界面，切换语言不更换角色卡
- [x] Live2D：官方免费样例 Hiyori（默认下载）和 Mao（点一下下载），支持导入和移除；不再依赖 Open-LLM-VTuber
- [x] 改设置不用重启：人设、形象、语音、语言当场生效，只有端口和大脑的模型要重启
- [x] 桌宠窗口的空白处点击穿透
- [x] macOS 朗读遇到中文自动换中文音色

## 阶段 1：接上模型（等 OpenRouter key）

- [ ] 规划模型（planner）走 OpenRouter（Freefall 已经支持 `openrouter:`），用真实角色卡试人设和说话风格
- [ ] TTS：OpenRouter 的音频输出模型，或任意兼容 openai 接口的服务，中文优先；先用 `openai-compat` 跑通
- [ ] **防回声自激**：外放时她的声音可能被 Freefall 的麦克风听到，触发“用户在说话”。她说话期间给 `live.activity` 加门控，或者建议戴耳机（Gemini 4 Neon 评审时提出）

## 阶段 2：桌宠变成入口

- [ ] 双击打给她的字 → 交给 Freefall 当任务（现在只显示成气泡）
- [ ] 语音确认安全闸：Freefall 要确认高风险操作时，她换上询问的表情问“要继续吗？”，最终仍由 Freefall 的安全闸判定（Neon 的建议）
- [ ] 视线：用 `Look(x, y)` 让她看向自己要点的位置
- [ ] Live 模式的语音 → 口型（tap 转发 `emit_media(kind=3)` 的 PCM）

## 阶段 3：全双工

- [ ] Live 模式接开源全双工模型（MiniCPM-o 4.5 中文 / PersonaPlex 英文），音色和人设都来自卡片

## 已知限制

- Live 模式下目前只有字幕，没有口型
- Freefall.app 自己启动的 brain 读不到桌宠的设置。要让桌宠先启动大脑（或者在终端里运行 `freefall serve`），App 会连上已经在跑的那个
- 每次重新编译桌宠，签名都会变，第一次读钥匙串时 macOS 会问一次是否允许，点“始终允许”即可
- Live2D 示例模型和 Cubism Core 遵循 Live2D 自己的许可，**不放进本仓库**

## 命名

`LUNAMOTH_*` 环境变量和卡片里的 `extensions.lunamoth` 都跟项目名绑在一起。如果要改名，越早改越便宜。
