# Ghostty Prism

> Zero-intrusion Obsidian shader & native macOS pixel companion for **Ghostty + Claude Code CLI**.

![Ghostty Prism Preview](assets/preview.png)

面向 **Ghostty (macOS) + Claude Code CLI** 的零侵入黑曜石视觉增强与原生透明桌面伴侣。

包含两个可独立或组合使用的组件：
1. **黑曜石极夜呼吸着色器**（`shaders/obsidian-prism.glsl`）：Ghostty Metal 原生 GLSL Shader，提供底部极夜琉纱双节拍呼吸光晕、窗口四边棱镜流光切面、顶部玻璃镜面反光与阻尼光谱光标拖尾。
2. **Ghostty Prism 原生伴侣 App**（`src/`）：纯 Swift 6 + AppKit/CoreGraphics 零第三方依赖编译（二进制约 400 KB、常驻内存约 30 MB），无框栖息在 Claude Code 输入框顶线上：
   - **4 套原创 16×16 像素灵宠**：星曜猫、棱镜史莱姆、终端幽灵、黑曜星狐；随 AI 状态切换呼吸、眨眼、散步、打盹 `zZ`、敲代码、跑命令火花、并行子任务环绕卫星、等待确认招手与完工欢呼跳跃。
   - **迷你上下文水晶瓶 & 星晶小盆栽**：实时波浪液面与气泡，随上下文占用比例在冰青 → 星紫 → 琥珀 → 绯红间平滑变色。
   - **底部 AI 状态联动流光层**：100% 鼠标穿透，`idle` 时自动隐形不叠加底光，工作态/等待确认/完工时亮起对应情绪流光。
   - **严格按当前 Ghostty 标签页隔离**：仅在当前聚焦标签页运行 Claude Code 时显示，切普通 Shell 标签页自动隐身，多 Claude 标签页互不串台。

## 零侵入与安全边界
- 不修改 Claude Code 二进制、不拦截 API 流量、不读取凭据、**零出站网络请求**。
- 仅使用 Claude Code 官方异步 Hooks（`async: true`）通过本机 Unix Domain Socket 通知状态，并只读本地会话元数据与 `claude-hud` 心跳（若已安装）。
- 窗口追踪基于 `CGWindowListCopyWindowInfo`，无需辅助功能或录屏权限；标签页识别使用 Ghostty 1.4+ 原生 AppleScript 字典（首次需确认一次 macOS Automation 授权）。

## 环境要求
- macOS 14+（推荐 macOS 15+ Apple Silicon）
- Xcode Command Line Tools（`swiftc`）
- Ghostty 1.4+（支持 `custom-shader` 与 Scripting Dictionary）
- Claude Code CLI

## 快速安装

```bash
git clone https://github.com/GoodThinking/ghostty-prism.git
cd ghostty-prism
./scripts/install.sh
```

若同时启用 Ghostty 黑曜石呼吸着色器，在 Ghostty 配置（`~/Library/Application Support/com.mitchellh.ghostty/config.ghostty`）中添加：

```ini
custom-shader = ~/.config/ghostty/shaders/obsidian-prism.glsl
custom-shader-animation = true
```

然后在 Ghostty 内按 `Cmd + Shift + ,` 热重载。

## 交互与快捷键
- **悬停宠物/水晶瓶**：展开黑曜毛玻璃详情卡（会话名、实时状态、模型、上下文 token、缓存命中率、5h/周用量）。
- **单击小宠物**：戳一戳弹性跳跃互动。
- **双击小宠物**：循环切换 4 种像素宠物。
- **按住拖动**：沿输入框顶线自由微调位置并自动持久化到 `~/.config/ghostty-prism/config.json`。
- **右键或顶部菜单栏 `✦`**：切换宠物、调整尺寸、开关组件、一键演示全部 AI 状态动效、开启登录自启。

## 开发与热更新

```bash
./scripts/build.sh --restart
```

## 卸载

```bash
./scripts/uninstall.sh
```

## License

MIT
