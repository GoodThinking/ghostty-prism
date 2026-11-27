import Cocoa

struct GhosttyWindowState: Equatable {
    var visible: Bool = false
    var dockVisible: Bool = false
    var auraVisible: Bool = false
    var isFocused: Bool = false
    var frame: NSRect = .zero
    var windowID: CGWindowID = 0
}

final class WindowTracker {
    var onChange: ((GhosttyWindowState) -> Void)?
    var dockRectProvider: ((NSRect) -> NSRect)?

    private(set) var state = GhosttyWindowState()
    private var timer: Timer?
    private var currentInterval: TimeInterval = 0.08
    private var stableTicks: Int = 0
    private var ownPID = ProcessInfo.processInfo.processIdentifier

    func start() {
        scheduleTimer(interval: 0.08)
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleAppActivation),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSpaceChange),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
        poll()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func handleAppActivation() {
        boostFrequency()
        poll()
    }

    @objc private func handleSpaceChange() {
        boostFrequency()
        poll()
    }

    func boostFrequency() {
        stableTicks = 0
        if currentInterval > 0.035 {
            scheduleTimer(interval: 0.025)
        }
    }

    private func scheduleTimer(interval: TimeInterval) {
        currentInterval = interval
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.poll()
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    private func primaryScreenHeight() -> CGFloat {
        // CG 坐标系原点在主屏（frame.origin == (0,0)）左上角
        if let primary = NSScreen.screens.first(where: { $0.frame.origin == .zero }) {
            return primary.frame.height
        }
        return NSScreen.screens.first?.frame.height ?? 982.0
    }

    private func cgToCocoa(_ cgRect: CGRect, primaryH: CGFloat) -> NSRect {
        let cocoaY = primaryH - (cgRect.origin.y + cgRect.size.height)
        return NSRect(x: cgRect.origin.x, y: cocoaY, width: cgRect.size.width, height: cgRect.size.height)
    }

    func poll() {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            updateState(GhosttyWindowState())
            return
        }

        let primaryH = primaryScreenHeight()
        let frontBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        let ghosttyFront = (frontBundle == "com.mitchellh.ghostty")

        var foundFrame: NSRect?
        var foundID: CGWindowID = 0
        var occluders: [NSRect] = []

        for entry in list {
            let pid = (entry[kCGWindowOwnerPID as String] as? Int32) ?? 0
            if pid == ownPID { continue }

            let layer = (entry[kCGWindowLayer as String] as? Int) ?? 0
            if layer != 0 { continue }

            let alpha = (entry[kCGWindowAlpha as String] as? Double) ?? 1.0
            if alpha <= 0.01 { continue }

            guard let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let cgRect = CGRect(dictionaryRepresentation: boundsDict),
                  cgRect.width >= 80, cgRect.height >= 60 else {
                continue
            }

            let owner = (entry[kCGWindowOwnerName as String] as? String) ?? ""
            if owner == "Ghostty" {
                // 过滤掉标题栏小条（如 Height=24/37/54），只认真正终端主窗口
                if cgRect.width >= 300 && cgRect.height >= 200 {
                    foundFrame = cgToCocoa(cgRect, primaryH: primaryH)
                    foundID = (entry[kCGWindowNumber as String] as? CGWindowID) ?? 0
                    break
                }
            } else {
                // 记录 Z-order 位于 Ghostty 上方的其他普通应用窗口
                occluders.append(cgToCocoa(cgRect, primaryH: primaryH))
            }
        }

        guard let frame = foundFrame else {
            updateState(GhosttyWindowState())
            adaptPolling(changed: false, visible: false)
            return
        }

        // 检查非激活状态下，Dock 区域或底边是否被其他窗口遮挡
        let dockArea = dockRectProvider?(frame) ?? NSRect(
            x: frame.maxX - 150,
            y: frame.minY + 6,
            width: 140,
            height: 76
        )
        let bottomStrip = NSRect(x: frame.minX + 80, y: frame.minY, width: max(100, frame.width - 160), height: 40)

        var dockOccluded = false
        var auraOccluded = false

        if !ghosttyFront {
            for occ in occluders {
                if occ.intersects(dockArea) {
                    let inter = occ.intersection(dockArea)
                    if (inter.width * inter.height) > (dockArea.width * dockArea.height * 0.15) {
                        dockOccluded = true
                    }
                }
                if occ.intersects(bottomStrip) {
                    let inter = occ.intersection(bottomStrip)
                    if (inter.width * inter.height) > (bottomStrip.width * bottomStrip.height * 0.25) {
                        auraOccluded = true
                    }
                }
            }
        }

        let next = GhosttyWindowState(
            visible: true,
            dockVisible: !dockOccluded,
            auraVisible: !auraOccluded,
            isFocused: ghosttyFront,
            frame: frame,
            windowID: foundID
        )
        let changed = (next != state)
        updateState(next)
        adaptPolling(changed: changed, visible: true)
    }

    private func updateState(_ next: GhosttyWindowState) {
        if next != state {
            state = next
            onChange?(next)
        }
    }

    private func adaptPolling(changed: Bool, visible: Bool) {
        if changed {
            stableTicks = 0
            if currentInterval > 0.03 {
                scheduleTimer(interval: 0.025) // 40Hz 紧跟窗口拖拽
            }
        } else {
            stableTicks += 1
            if !visible {
                if currentInterval < 0.35 {
                    scheduleTimer(interval: 0.40) // 后台省电 2.5Hz
                }
            } else if stableTicks > 25 && currentInterval < 0.10 {
                scheduleTimer(interval: 0.12) // 稳定停留时 8Hz 极低 CPU
            }
        }
    }
}
