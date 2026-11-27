import Cocoa
import Darwin

final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var preferences = AppPreferences.load()
    private let telemetry = TelemetryMonitor()
    private let tracker = WindowTracker()

    private var auraWindow: OverlayPanel!
    private var auraView: AuraOverlayView!
    private var dockWindow: OverlayPanel!
    private var dockView: CompanionDockView!

    private var statusItem: NSStatusItem!
    private var renderTimer: Timer?
    private var lastFrameTime: TimeInterval = CACurrentMediaTime()
    private var isVisibleOnScreen: Bool = false

    private let dockCanvasSize = NSSize(width: 268, height: 196)
    private let launchAgentPath = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/io.ghostty-prism.companion.plist").path

    func applicationDidFinishLaunching(_ notification: Notification) {
        terminatePreviousInstancesIfAny()
        setupWindows()
        setupStatusBar()
        bindComponents()

        telemetry.onlyInClaudeSession = preferences.onlyInClaudeSession
        telemetry.start()
        tracker.start()
        startRenderLoop(fps: 60)
    }

    func applicationWillTerminate(_ notification: Notification) {
        renderTimer?.invalidate()
        tracker.stop()
        telemetry.stop()
    }

    private func terminatePreviousInstancesIfAny() {
        let myPID = ProcessInfo.processInfo.processIdentifier
        let myBundle = Bundle.main.bundleIdentifier ?? "io.ghostty-prism.companion"
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: myBundle) {
            if app.processIdentifier != myPID {
                app.terminate()
            }
        }
    }

    // MARK: - 初始化双透明悬浮窗

    private func setupWindows() {
        let style: NSWindow.StyleMask = [.borderless, .nonactivatingPanel]

        auraWindow = OverlayPanel(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 150),
            styleMask: style,
            backing: .buffered,
            defer: false
        )
        configureOverlayPanel(auraWindow, ignoresMouse: true)
        auraView = AuraOverlayView(frame: auraWindow.contentView!.bounds)
        auraView.autoresizingMask = [.width, .height]
        auraView.preferences = preferences
        auraWindow.contentView = auraView

        dockWindow = OverlayPanel(
            contentRect: NSRect(origin: .zero, size: dockCanvasSize),
            styleMask: style,
            backing: .buffered,
            defer: false
        )
        configureOverlayPanel(dockWindow, ignoresMouse: true)
        dockView = CompanionDockView(frame: NSRect(origin: .zero, size: dockCanvasSize))
        dockView.preferences = preferences
        dockWindow.contentView = dockView
    }

    private func configureOverlayPanel(_ panel: OverlayPanel, ignoresMouse: Bool) {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = ignoresMouse
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        panel.orderOut(nil)
    }

    private func bindComponents() {
        tracker.dockRectProvider = { [weak self] ghosttyFrame in
            guard let self = self else { return .zero }
            let origin = self.dockWindowOrigin(for: ghosttyFrame)
            let localPill = self.dockView.interactivePillRect()
            return NSRect(
                x: origin.x + localPill.minX,
                y: origin.y + localPill.minY,
                width: localPill.width,
                height: localPill.height
            )
        }

        tracker.onChange = { [weak self] winState in
            guard let self = self else { return }
            self.telemetry.ghosttyWindowVisible = winState.visible
            if winState.visible {
                self.telemetry.triggerImmediateRefresh()
            }
            self.applyVisibilityAndLayout()
        }

        telemetry.onUpdate = { [weak self] snap in
            guard let self = self else { return }
            self.auraView.snapshot = snap
            self.dockView.snapshot = snap
            self.applyVisibilityAndLayout()
        }

        dockView.onCycleSpecies = { [weak self] in
            guard let self = self else { return }
            self.preferences.species = self.preferences.species.next()
            self.syncPreferences()
        }

        dockView.onDragDelta = { [weak self] dx, dy in
            guard let self = self else { return }
            self.preferences.dockOffsetRight = max(4, self.preferences.dockOffsetRight - Double(dx))
            self.preferences.dockOffsetBottom = max(4, self.preferences.dockOffsetBottom + Double(dy))
            let st = self.tracker.state
            if st.visible {
                let clamped = self.clampOffsets(for: st.frame)
                self.preferences.dockOffsetRight = clamped.right
                self.preferences.dockOffsetBottom = clamped.bottom
                self.dockWindow.setFrameOrigin(self.dockWindowOrigin(for: st.frame))
            }
        }

        dockView.onDragFinished = { [weak self] in
            self?.preferences.save()
        }

        dockView.onRequestContextMenu = { [weak self] event, view in
            guard let self = self else { return }
            let menu = self.buildControlMenu()
            NSMenu.popUpContextMenu(menu, with: event, for: view)
        }
    }

    private func dockWindowOrigin(for ghosttyFrame: NSRect) -> NSPoint {
        let clamped = clampOffsets(for: ghosttyFrame)
        // baselineY = 6.0，使宠物脚底精准踩在 ghosttyFrame.minY + dockOffsetBottom 这条水平线上
        let x = ghosttyFrame.maxX - dockCanvasSize.width - CGFloat(clamped.right) + 6
        let y = ghosttyFrame.minY + CGFloat(clamped.bottom) - 6
        return NSPoint(x: round(x), y: round(y))
    }

    private func clampOffsets(for ghosttyFrame: NSRect) -> (right: Double, bottom: Double) {
        let pillW = Double(dockView.interactivePillRect().width)
        let pillH = Double(dockView.interactivePillRect().height)
        let maxRight = max(12.0, Double(ghosttyFrame.width) - pillW - 12.0)
        let maxBottom = max(12.0, Double(ghosttyFrame.height) - pillH - 20.0)
        return (
            right: min(maxRight, max(4.0, preferences.dockOffsetRight)),
            bottom: min(maxBottom, max(4.0, preferences.dockOffsetBottom))
        )
    }

    /// 综合 Ghostty 窗口可见性与「当前 Tab 是否为 Claude Code 会话」控制双窗显隐
    private func applyVisibilityAndLayout() {
        let st = tracker.state
        let snap = telemetry.snapshot
        let sessionAllowsShow = snap.isDemoMode || !preferences.onlyInClaudeSession || snap.hasActiveSession

        guard st.visible && sessionAllowsShow else {
            isVisibleOnScreen = false
            auraWindow.orderOut(nil)
            dockWindow.orderOut(nil)
            dockView.isHovered = false
            dockWindow.ignoresMouseEvents = true
            return
        }

        isVisibleOnScreen = st.dockVisible || st.auraVisible

        if st.auraVisible {
            let auraHeight = min(150.0, st.frame.height)
            let auraRect = NSRect(x: st.frame.minX, y: st.frame.minY, width: st.frame.width, height: auraHeight)
            if auraWindow.frame != auraRect {
                auraWindow.setFrame(auraRect, display: false)
            }
            if !auraWindow.isVisible {
                auraWindow.orderFrontRegardless()
            }
        } else {
            auraWindow.orderOut(nil)
        }

        if st.dockVisible {
            let targetOrigin = dockWindowOrigin(for: st.frame)
            if dockWindow.frame.origin != targetOrigin {
                dockWindow.setFrameOrigin(targetOrigin)
            }
            if !dockWindow.isVisible {
                dockWindow.orderFrontRegardless()
            }
        } else {
            dockWindow.orderOut(nil)
            dockView.isHovered = false
            dockWindow.ignoresMouseEvents = true
        }
    }

    // MARK: - 丝滑渲染与精准穿透调度

    private func startRenderLoop(fps: Double) {
        renderTimer?.invalidate()
        lastFrameTime = CACurrentMediaTime()
        renderTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / fps, repeats: true) { [weak self] _ in
            self?.renderFrame()
        }
        RunLoop.main.add(renderTimer!, forMode: .common)
    }

    private func renderFrame() {
        let now = CACurrentMediaTime()
        let dt = min(0.05, max(0.001, now - lastFrameTime))
        lastFrameTime = now

        guard isVisibleOnScreen else { return }

        if dockWindow.isVisible {
            let mouseScreen = NSEvent.mouseLocation
            let localPt = NSPoint(
                x: mouseScreen.x - dockWindow.frame.origin.x,
                y: mouseScreen.y - dockWindow.frame.origin.y
            )
            let hit = dockView.containsInteractivePoint(localPt)
            dockView.isHovered = hit
            let shouldIgnore = !hit
            if dockWindow.ignoresMouseEvents != shouldIgnore {
                dockWindow.ignoresMouseEvents = shouldIgnore
            }
            dockView.step(dt: dt)
            dockView.needsDisplay = true
        }

        if auraWindow.isVisible {
            let wasActive = auraView.isVisuallyActive
            auraView.step(dt: dt)
            if auraView.isVisuallyActive || wasActive {
                auraView.needsDisplay = true
            }
        }
    }

    // MARK: - 顶部菜单栏控制中心

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = statusItem.button {
            btn.title = "✦"
            btn.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            btn.toolTip = "Ghostty Prism · 黑曜石伴侣"
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let fresh = buildControlMenu()
        for item in fresh.items {
            fresh.removeItem(item)
            menu.addItem(item)
        }
    }

    private func buildControlMenu() -> NSMenu {
        let menu = NSMenu()
        let snap = telemetry.snapshot

        let statusText: String
        if snap.automationBlocked {
            statusText = "需在「系统设置 → 自动化」允许控制 Ghostty"
        } else if snap.hasActiveSession {
            let name = snap.sessionName.isEmpty ? "当前会话" : snap.sessionName
            statusText = "\(name) · \(snap.mood.displayName) (\(Int(round(snap.contextPercent)))%)"
        } else {
            statusText = "当前标签页未运行 Claude Code（已隐藏）"
        }
        let header = NSMenuItem(title: statusText, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let demoItem = NSMenuItem(title: "演示全部 AI 状态动效", action: #selector(actionDemoShowcase), keyEquivalent: "")
        demoItem.target = self
        menu.addItem(demoItem)

        let pokeItem = NSMenuItem(title: "戳一戳小宠物", action: #selector(actionPokePet), keyEquivalent: "")
        pokeItem.target = self
        menu.addItem(pokeItem)
        menu.addItem(.separator())

        let petMenu = NSMenu()
        for sp in PetSpecies.allCases {
            let item = NSMenuItem(title: sp.displayName, action: #selector(actionSelectSpecies(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = sp.rawValue
            item.state = (preferences.species == sp) ? .on : .off
            petMenu.addItem(item)
        }
        let petRoot = NSMenuItem(title: "像素灵宠形态（\(preferences.species.displayName)）", action: nil, keyEquivalent: "")
        petRoot.submenu = petMenu
        menu.addItem(petRoot)

        let scaleMenu = NSMenu()
        for (label, val) in [("精巧 (85%)", 0.85), ("标准 (100%)", 1.0), ("大号 (120%)", 1.2)] {
            let item = NSMenuItem(title: label, action: #selector(actionSelectScale(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = val
            item.state = abs(preferences.scale - val) < 0.03 ? .on : .off
            scaleMenu.addItem(item)
        }
        let scaleRoot = NSMenuItem(title: "伴侣尺寸", action: nil, keyEquivalent: "")
        scaleRoot.submenu = scaleMenu
        menu.addItem(scaleRoot)

        let onlyClaudeItem = NSMenuItem(title: "仅在 Claude Code 会话中显示", action: #selector(actionToggleOnlyClaude), keyEquivalent: "")
        onlyClaudeItem.target = self
        onlyClaudeItem.state = preferences.onlyInClaudeSession ? .on : .off
        menu.addItem(onlyClaudeItem)

        let vialItem = NSMenuItem(title: "显示迷你上下文水晶瓶", action: #selector(actionToggleVial), keyEquivalent: "")
        vialItem.target = self
        vialItem.state = preferences.showVial ? .on : .off
        menu.addItem(vialItem)

        let plantItem = NSMenuItem(title: "显示星晶像素小盆栽", action: #selector(actionTogglePlant), keyEquivalent: "")
        plantItem.target = self
        plantItem.state = preferences.showPlant ? .on : .off
        menu.addItem(plantItem)

        let auraItem = NSMenuItem(title: "开启 AI 状态底部流光", action: #selector(actionToggleAura), keyEquivalent: "")
        auraItem.target = self
        auraItem.state = preferences.auraEnabled ? .on : .off
        menu.addItem(auraItem)

        let resetPosItem = NSMenuItem(title: "重置到输入框顶线默认位", action: #selector(actionResetPosition), keyEquivalent: "")
        resetPosItem.target = self
        menu.addItem(resetPosItem)

        menu.addItem(.separator())

        let autoStartItem = NSMenuItem(title: "登录时自动启动", action: #selector(actionToggleLaunchAgent), keyEquivalent: "")
        autoStartItem.target = self
        autoStartItem.state = FileManager.default.fileExists(atPath: launchAgentPath) ? .on : .off
        menu.addItem(autoStartItem)

        let quitItem = NSMenuItem(title: "退出 Ghostty Prism", action: #selector(actionQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    private func syncPreferences() {
        preferences.save()
        telemetry.onlyInClaudeSession = preferences.onlyInClaudeSession
        auraView.preferences = preferences
        dockView.preferences = preferences
        applyVisibilityAndLayout()
    }

    @objc private func actionDemoShowcase() {
        telemetry.startDemoShowcase()
    }

    @objc private func actionPokePet() {
        dockView.pokePet()
    }

    @objc private func actionSelectSpecies(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let sp = PetSpecies(rawValue: raw) {
            preferences.species = sp
            syncPreferences()
            dockView.pokePet()
        }
    }

    @objc private func actionSelectScale(_ sender: NSMenuItem) {
        if let val = sender.representedObject as? Double {
            preferences.scale = val
            syncPreferences()
        }
    }

    @objc private func actionToggleOnlyClaude() {
        preferences.onlyInClaudeSession.toggle()
        syncPreferences()
    }

    @objc private func actionToggleVial() {
        preferences.showVial.toggle()
        syncPreferences()
    }

    @objc private func actionTogglePlant() {
        preferences.showPlant.toggle()
        syncPreferences()
    }

    @objc private func actionToggleAura() {
        preferences.auraEnabled.toggle()
        syncPreferences()
    }

    @objc private func actionResetPosition() {
        preferences.dockOffsetRight = 28.0
        preferences.dockOffsetBottom = 102.0
        syncPreferences()
    }

    @objc private func actionToggleLaunchAgent() {
        let fm = FileManager.default
        if fm.fileExists(atPath: launchAgentPath) {
            try? fm.removeItem(atPath: launchAgentPath)
        } else {
            let appExec = fm.homeDirectoryForCurrentUser
                .appendingPathComponent("Applications/Ghostty Prism.app/Contents/MacOS/GhosttyPrism").path
            let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
                <key>Label</key>
                <string>io.ghostty-prism.companion</string>
                <key>ProgramArguments</key>
                <array>
                    <string>\(appExec)</string>
                </array>
                <key>RunAtLoad</key>
                <true/>
                <key>KeepAlive</key>
                <dict>
                    <key>SuccessfulExit</key>
                    <false/>
                </dict>
                <key>ThrottleInterval</key>
                <integer>5</integer>
            </dict>
            </plist>
            """
            let dir = (launchAgentPath as NSString).deletingLastPathComponent
            try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? plist.write(toFile: launchAgentPath, atomically: true, encoding: .utf8)
        }
    }

    @objc private func actionQuit() {
        NSApplication.shared.terminate(nil)
    }
}

@main
struct GhosttyPrismMain {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppController()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
