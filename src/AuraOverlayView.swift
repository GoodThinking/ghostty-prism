import Cocoa

/// 全窗口穿透的 AI 状态联动底部呼吸极光层
/// 平时 idle 自动淡出为 0（让方案 1 Ghostty GLSL 独自发挥，不叠亮），
/// 当 Claude Code 活跃（思考/编码/运行/等待/报错/完工）时，底部升起柔和的状态情绪流光。
final class AuraOverlayView: NSView {
    var snapshot = TelemetrySnapshot()
    var preferences = AppPreferences()
    var time: Double = 0.0

    private var smoothIntensity: Double = 0.0
    private var currentPrimary = CompanionMood.idle.accentColor
    private var currentSecondary = CompanionMood.idle.secondaryColor
    private var donePulseTime: Double = -10.0
    private var lastMood: CompanionMood = .idle

    override var isOpaque: Bool { false }
    override var wantsDefaultClipping: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func step(dt: Double) {
        time += dt

        if snapshot.mood != lastMood {
            if snapshot.mood == .done {
                donePulseTime = 0.0
            }
            lastMood = snapshot.mood
        }
        if donePulseTime >= 0 {
            donePulseTime += dt
            if donePulseTime > 3.6 { donePulseTime = -10.0 }
        }

        let targetIntensity: Double
        if !preferences.auraEnabled {
            targetIntensity = 0.0
        } else {
            switch snapshot.mood {
            case .idle:     targetIntensity = 0.0
            case .reading:  targetIntensity = 0.50 * preferences.auraIntensity
            case .thinking: targetIntensity = 0.68 * preferences.auraIntensity
            case .coding:   targetIntensity = 0.78 * preferences.auraIntensity
            case .running:  targetIntensity = 0.85 * preferences.auraIntensity
            case .waiting:  targetIntensity = 0.92 * preferences.auraIntensity
            case .error:    targetIntensity = 0.95 * preferences.auraIntensity
            case .done:     targetIntensity = 0.88 * preferences.auraIntensity
            }
        }

        let rate = targetIntensity > smoothIntensity ? 4.2 : 2.1
        smoothIntensity += (targetIntensity - smoothIntensity) * min(1.0, dt * rate)
        if smoothIntensity < 0.004 && targetIntensity == 0.0 {
            smoothIntensity = 0.0
        }

        let blend = CGFloat(min(1.0, dt * 3.8))
        currentPrimary = currentPrimary.blended(withFraction: blend, of: snapshot.mood.accentColor) ?? snapshot.mood.accentColor
        currentSecondary = currentSecondary.blended(withFraction: blend, of: snapshot.mood.secondaryColor) ?? snapshot.mood.secondaryColor
    }

    var isVisuallyActive: Bool {
        smoothIntensity > 0.005 || donePulseTime >= 0
    }

    override func draw(_ dirtyRect: NSRect) {
        guard smoothIntensity > 0.005 || donePulseTime >= 0,
              let ctx = NSGraphicsContext.current?.cgContext else {
            return
        }

        let w = bounds.width
        let h = bounds.height
        guard w > 40 && h > 40 else { return }

        ctx.clear(bounds)
        ctx.saveGState()
        ctx.setBlendMode(.screen)

        // 按情绪计算呼吸节拍
        let breath: Double
        switch snapshot.mood {
        case .waiting:
            // 双拍心跳提醒（余光一眼可见）
            let phase = time.truncatingRemainder(dividingBy: 1.8)
            let b1 = exp(-pow((phase - 0.30) * 6.5, 2.0))
            let b2 = exp(-pow((phase - 0.62) * 7.2, 2.0)) * 0.78
            breath = 0.45 + 0.55 * max(b1, b2)
        case .error:
            breath = 0.55 + 0.45 * abs(sin(time * 5.2))
        case .running, .coding:
            breath = 0.70 + 0.30 * sin(time * 2.8)
        default:
            breath = 0.68 + 0.32 * sin(time * 1.6)
        }

        let alphaScale = CGFloat(smoothIntensity * breath)
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        // 1. 底部两团反相缓慢游走的黑曜情绪流光
        let drift1 = CGFloat(0.28 + 0.16 * sin(time * 0.65))
        let drift2 = CGFloat(0.72 + 0.16 * cos(time * 0.52 + 0.9))
        let plumeH = min(104.0, h * 0.72)

        drawEllipticalGlow(
            ctx: ctx,
            colorSpace: colorSpace,
            center: CGPoint(x: w * drift1, y: 0),
            rx: w * 0.36,
            ry: plumeH,
            color: currentPrimary.withAlphaComponent(0.26 * alphaScale)
        )
        drawEllipticalGlow(
            ctx: ctx,
            colorSpace: colorSpace,
            center: CGPoint(x: w * drift2, y: 0),
            rx: w * 0.34,
            ry: plumeH * 0.92,
            color: currentSecondary.withAlphaComponent(0.22 * alphaScale)
        )

        // 2. 底部极细棱镜扫描流光线（1.8pt 高度，在底边顺滑流动）
        let scanCenter = CGFloat(0.5 + 0.38 * sin(time * (snapshot.mood == .running ? 1.9 : 1.05)))
        let beamColors = [
            currentPrimary.withAlphaComponent(0.0).cgColor,
            currentPrimary.withAlphaComponent(0.55 * alphaScale).cgColor,
            NSColor.white.withAlphaComponent(0.45 * alphaScale).cgColor,
            currentSecondary.withAlphaComponent(0.50 * alphaScale).cgColor,
            currentSecondary.withAlphaComponent(0.0).cgColor
        ] as CFArray
        let locs: [CGFloat] = [
            max(0.0, scanCenter - 0.28),
            max(0.0, scanCenter - 0.08),
            scanCenter,
            min(1.0, scanCenter + 0.08),
            min(1.0, scanCenter + 0.28)
        ]
        if let grad = CGGradient(colorsSpace: colorSpace, colors: beamColors, locations: locs) {
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 0, y: 0, width: w, height: 2.2))
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: w, y: 0), options: [])
            ctx.restoreGState()
        }

        // 3. 左右下角微弱棱镜竖向流光呼应
        let sideH = min(126.0, h * 0.85)
        let sideColors = [
            currentPrimary.withAlphaComponent(0.32 * alphaScale).cgColor,
            currentPrimary.withAlphaComponent(0.0).cgColor
        ] as CFArray
        if let sGrad = CGGradient(colorsSpace: colorSpace, colors: sideColors, locations: [0, 1]) {
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 0, y: 0, width: 1.8, height: sideH))
            ctx.drawLinearGradient(sGrad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: sideH), options: [])
            ctx.restoreGState()

            ctx.saveGState()
            ctx.clip(to: CGRect(x: w - 1.8, y: 0, width: 1.8, height: sideH))
            ctx.drawLinearGradient(sGrad, start: CGPoint(x: w, y: 0), end: CGPoint(x: w, y: sideH), options: [])
            ctx.restoreGState()
        }

        // 4. 任务完成专属「扩散光潮」
        if donePulseTime >= 0 {
            let p = min(1.0, donePulseTime / 1.45)
            let fade = max(0.0, 1.0 - p)
            let spreadX = CGFloat(0.10 + 0.55 * (1.0 - pow(1.0 - p, 2.5))) * w
            drawEllipticalGlow(
                ctx: ctx,
                colorSpace: colorSpace,
                center: CGPoint(x: w * 0.5, y: 0),
                rx: spreadX,
                ry: 78.0 * CGFloat(0.5 + 0.5 * fade),
                color: CompanionMood.done.accentColor.withAlphaComponent(CGFloat(0.34 * fade))
            )
        }

        ctx.restoreGState()
    }

    private func drawEllipticalGlow(
        ctx: CGContext,
        colorSpace: CGColorSpace,
        center: CGPoint,
        rx: CGFloat,
        ry: CGFloat,
        color: NSColor
    ) {
        guard rx > 1, ry > 1 else { return }
        let colors = [
            color.cgColor,
            color.withAlphaComponent(color.alphaComponent * 0.32).cgColor,
            color.withAlphaComponent(0.0).cgColor
        ] as CFArray
        guard let grad = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 0.48, 1.0]) else { return }

        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.scaleBy(x: rx, y: ry)
        ctx.drawRadialGradient(
            grad,
            startCenter: .zero,
            startRadius: 0,
            endCenter: .zero,
            endRadius: 1.0,
            options: [.drawsAfterEndLocation]
        )
        ctx.restoreGState()
    }
}
