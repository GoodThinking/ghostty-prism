# AGENTS.md — Ghostty Prism

## 架构
- `src/HookBridge.swift` → 编译为 `~/.config/ghostty-prism/bin/prism-hook`（~60KB），从 Claude Code 异步 Hook 读 stdin JSON，经 `/tmp/ghostty-prism-<uid>.sock` 非阻塞推送并原子写 `~/.config/ghostty-prism/event.json`，永不输出 stdout。
- `src/AppMain.swift` → 主入口、`AppController`、双透明无边框 `OverlayPanel`（全窗穿透 `AuraWindow` + 输入框栖息 `DockWindow`）、菜单栏 `✦`（`NSMenuDelegate` 按需刷新）与 LaunchAgent（`io.ghostty-prism.companion`）。
- `src/WindowTracker.swift` → 无权限 `CGWindowListCopyWindowInfo` 多屏 Ghostty 窗口坐标换算与 Z-order 遮挡检测。
- `src/TelemetryMonitor.swift` → Ghostty 1.4+ `NSAppleScript` 查聚焦 Tab `(pid, tty)` + Darwin `sysctl` 控制终端设备号精确匹配 `~/.claude/sessions/<pid>.json`，按 `session_id` 严格隔离 Hook、`claude-hud/heartbeat.json` 与 `transcript.jsonl` 尾部状态。
- `src/CompanionDockView.swift` / `src/PetSprites.swift` / `src/AuraOverlayView.swift` / `src/Models.swift` → 原生 CoreGraphics 60fps 渲染（无框栖息、4 套 16×16 像素灵宠、迷你水晶瓶、星晶盆栽、粒子、悬停 HUD 浮卡、底边情绪流光）。
- `shaders/obsidian-prism.glsl` → Ghostty 1.4+ Metal 黑曜石呼吸与光标光谱拖尾着色器（构建时同步至 `~/.config/ghostty/shaders/obsidian-prism.glsl`）。

## 关键已验证约束（勿踩坑）
- **Ghostty 1.4 Metal Shader 坐标系**：`fragCoord.y = 0` 在窗口**顶部**，`+Y` 向下；`iCurrentCursor.xy` 为光标 **左下角（`-X, +Y`）**，因此光标中心为 `(x + w/2, y - h/2)`，且不要对 `iCurrentCursor.y` 做 `res.y - y`。
- **Ghostty 1.4 真实 Uniform 类型**：`iCursorVisible`、`iFocus`、`iCurrentCursorStyle` 均为 `int`（非 `--docs` 误写的 `vec4`）；输出必须保留 `iChannel0` 预乘 Alpha。
- **多屏坐标换算**：`CGWindowBounds` 以主屏（`frame.origin == (0,0)`）左上为原点，`cocoaY = primaryHeight - (cgY + cgH)`。
- **零个人隐私**：本仓库面向开源，禁止硬编码 `/Users/<name>` 或个人邮箱/标识，统一使用 `HOME` 与 `io.ghostty-prism.companion`。

## 构建与验证
- 热更新：`./scripts/build.sh --restart`
- 校验 Shader 配置：`/Applications/Ghostty.app/Contents/MacOS/ghostty +validate-config`
- 运行时偏好留在 `~/.config/ghostty-prism/config.json`，不提交进仓库。
