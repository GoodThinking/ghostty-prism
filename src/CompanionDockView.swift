import Cocoa
import CoreText

private struct SparkParticle {
    var x: CGFloat
    var y: CGFloat
    var vx: CGFloat
    var vy: CGFloat
    var life: Double
    var maxLife: Double
    var size: CGFloat
    var color: NSColor
    var glyph: String?
}

/// 无框「输入框顶线栖息」伴侣视图：
/// 平时零外框，小宠物、迷你发光上下文水晶瓶与星晶像素盆栽直接坐落在 Claude Code 输入框顶线上；
/// 鼠标悬停时优雅浮现黑曜毛玻璃详情卡，透明区完全穿透。
final class CompanionDockView: NSView {
    var snapshot = TelemetrySnapshot()
    var preferences = AppPreferences()

    var onCycleSpecies: (() -> Void)?
    var onDragDelta: ((CGFloat, CGFloat) -> Void)?
    var onDragFinished: (() -> Void)?
    var onRequestContextMenu: ((NSEvent, NSView) -> Void)?

    var isHovered: Bool = false

    private var time: Double = 0.0
    private var smoothContextPct: Double = 0.0
    private var hoverAlpha: Double = 0.0

    // 宠物在输入框顶线上悠闲巡逻与物理状态
    private var petWalkX: CGFloat = 0.0
    private var petWalkTargetX: CGFloat = 0.0
    private var petFacingLeft: Bool = false
    private var nextPatrolChangeAt: Double = 3.2
    private var idleSleepTimer: Double = 0.0
    private var isSleeping: Bool = false
    private var nextBlinkAt: Double = 2.4
    private var blinkRemaining: Double = 0.0

    private var jumpY: CGFloat = 0.0
    private var jumpVY: CGFloat = 0.0
    private var squashX: CGFloat = 1.0
    private var squashY: CGFloat = 1.0
    private var pokeHappyRemaining: Double = 0.0

    private var particles: [SparkParticle] = []
    private var vialBubbles: [(x: CGFloat, y: CGFloat, r: CGFloat, speed: CGFloat)] = []
    private var particleSpawnAcc: Double = 0.0
    private var lastMood: CompanionMood = .idle

    // 缓存字体，避免 60fps 绘制循环中重复向 CoreText/NSFont 构造大量随机字号字体
    private var cachedParticleFonts: [Int: CTFont] = [:]
    private var cachedSystemFonts: [String: NSFont] = [:]
    private var cachedMonoDigitFonts: [Int: NSFont] = [:]

    // 拖拽
    private var isDragging = false
    private var dragStartScreenPoint: NSPoint = .zero
    private var didMoveDuringDrag = false
    private var lastClickTime: TimeInterval = 0

    override var isOpaque: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        seedVialBubbles()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        seedVialBubbles()
    }

    private func seedVialBubbles() {
        var list: [(x: CGFloat, y: CGFloat, r: CGFloat, speed: CGFloat)] = []
        for i in 0..<6 {
            let bx = CGFloat(0.24 + Double((i * 37) % 52) / 100.0)
            let by = CGFloat(Double(i) / 6.0)
            let br = CGFloat(0.9 + Double(i % 3) * 0.45)
            let bs = CGFloat(0.20 + Double(i % 4) * 0.07)
            list.append((x: bx, y: by, r: br, speed: bs))
        }
        vialBubbles = list
    }

    /// 栖息基线 Y（所有元素的脚底精准踩在这条线上，对应 Claude Code 输入框顶线）
    private var baselineY: CGFloat { 6.0 }

    /// 互动热区（无框，只包裹迷你水晶瓶 + 像素灵宠 + 像素小盆栽）
    func interactivePillRect() -> NSRect {
        let s = CGFloat(preferences.scale)
        var w: CGFloat = 86 * s // 宠物巡逻区
        if preferences.showVial { w += 26 * s }
        if preferences.showPlant { w += 24 * s }
        let h: CGFloat = 46 * s
        return NSRect(x: bounds.width - w - 6, y: baselineY - 2, width: w, height: h)
    }

    func cardRect() -> NSRect {
        let s = CGFloat(preferences.scale)
        let zone = interactivePillRect()
        let w: CGFloat = 240 * min(1.08, max(0.95, s))
        let h: CGFloat = 94 * min(1.08, max(0.95, s))
        return NSRect(x: max(4, zone.maxX - w), y: zone.maxY + 14, width: w, height: h)
    }

    func containsInteractivePoint(_ localPoint: NSPoint) -> Bool {
        if interactivePillRect().insetBy(dx: -4, dy: -4).contains(localPoint) {
            return true
        }
        if hoverAlpha > 0.15 && cardRect().insetBy(dx: -4, dy: -6).contains(localPoint) {
            return true
        }
        return false
    }

    // MARK: - 帧更新

    func step(dt: Double) {
        let clampedDt = min(0.05, max(0.001, dt))
        time += clampedDt

        let hoverTarget = isHovered ? 1.0 : 0.0
        hoverAlpha += (hoverTarget - hoverAlpha) * min(1.0, clampedDt * 10.0)
        if hoverAlpha < 0.005 && hoverTarget == 0.0 { hoverAlpha = 0.0 }

        smoothContextPct += (snapshot.contextPercent - smoothContextPct) * min(1.0, clampedDt * 5.0)

        if snapshot.mood != lastMood {
            onMoodChanged(from: lastMood, to: snapshot.mood)
            lastMood = snapshot.mood
        }

        squashX += (1.0 - squashX) * CGFloat(min(1.0, clampedDt * 12.0))
        squashY += (1.0 - squashY) * CGFloat(min(1.0, clampedDt * 12.0))

        if jumpY > 0 || jumpVY != 0 {
            jumpY += jumpVY * CGFloat(clampedDt)
            jumpVY -= 420.0 * CGFloat(clampedDt)
            if jumpY <= 0 {
                jumpY = 0
                jumpVY = 0
                squashX = 1.18
                squashY = 0.84
            }
        }

        if pokeHappyRemaining > 0 {
            pokeHappyRemaining = max(0, pokeHappyRemaining - clampedDt)
        }

        if blinkRemaining > 0 {
            blinkRemaining = max(0, blinkRemaining - clampedDt)
        } else if time >= nextBlinkAt {
            blinkRemaining = 0.13
            nextBlinkAt = time + Double.random(in: 2.6...5.2)
        }

        // 空闲时在输入框顶线上悠闲左右踱步，过一会趴下打盹冒 zZ
        if snapshot.mood == .idle && pokeHappyRemaining <= 0 {
            idleSleepTimer += clampedDt
            if idleSleepTimer > 22.0 {
                isSleeping = true
            }
            if !isSleeping {
                if time >= nextPatrolChangeAt {
                    nextPatrolChangeAt = time + Double.random(in: 3.0...6.5)
                    if Double.random(in: 0...1) < 0.58 {
                        petWalkTargetX = CGFloat.random(in: -18...16)
                    }
                }
                let diff = petWalkTargetX - petWalkX
                if abs(diff) > 0.6 {
                    petFacingLeft = diff < 0
                    let stepMove = CGFloat(clampedDt * 16.0) * (diff > 0 ? 1 : -1)
                    if abs(stepMove) >= abs(diff) {
                        petWalkX = petWalkTargetX
                    } else {
                        petWalkX += stepMove
                    }
                }
            }
        } else {
            idleSleepTimer = 0
            isSleeping = false
            petWalkX += (0 - petWalkX) * CGFloat(min(1.0, clampedDt * 4.0))
            petWalkTargetX = 0
            petFacingLeft = false
        }

        if snapshot.mood == .done && jumpY <= 0.1 && Int(time * 2.2) != Int((time - clampedDt) * 2.2) {
            triggerJump(velocity: 118)
        }

        let bubbleBoost: CGFloat = snapshot.mood == .idle ? 1.0 : 1.75
        for i in vialBubbles.indices {
            vialBubbles[i].y += vialBubbles[i].speed * bubbleBoost * CGFloat(clampedDt)
            if vialBubbles[i].y > 1.0 {
                vialBubbles[i].y = 0.0
                vialBubbles[i].x = CGFloat.random(in: 0.24...0.76)
            }
        }

        updateParticles(dt: clampedDt)
    }

    private func onMoodChanged(from old: CompanionMood, to new: CompanionMood) {
        isSleeping = false
        idleSleepTimer = 0
        let anchor = petCenterPoint()

        switch new {
        case .done:
            triggerJump(velocity: 122)
            spawnBurst(at: anchor, count: 14, colors: [
                CompanionMood.done.accentColor,
                CompanionMood.thinking.accentColor,
                NSColor.white
            ], glyphs: ["✦", "✧", nil, nil])
        case .waiting:
            triggerJump(velocity: 112)
            spawnBurst(at: CGPoint(x: anchor.x, y: anchor.y + 18), count: 5, colors: [
                CompanionMood.waiting.accentColor
            ], glyphs: ["!", "✦", nil])
        case .error:
            squashX = 1.22
            squashY = 0.80
            spawnBurst(at: CGPoint(x: anchor.x, y: anchor.y + 16), count: 6, colors: [
                CompanionMood.error.accentColor
            ], glyphs: ["×", nil])
        case .thinking, .coding, .running:
            if old == .idle {
                triggerJump(velocity: 88)
            }
        default:
            break
        }
    }

    func pokePet() {
        isSleeping = false
        idleSleepTimer = 0
        pokeHappyRemaining = 1.8
        triggerJump(velocity: 132)
        let anchor = petCenterPoint()
        spawnBurst(at: CGPoint(x: anchor.x, y: anchor.y + 16), count: 8, colors: [
            NSColor(calibratedRed: 0.98, green: 0.52, blue: 0.78, alpha: 1.0),
            CompanionMood.idle.accentColor,
            CompanionMood.thinking.accentColor
        ], glyphs: ["✦", "♥", "✧", nil])
    }

    private func triggerJump(velocity: CGFloat) {
        jumpVY = velocity
        squashX = 0.86
        squashY = 1.18
    }

    private func spawnBurst(at pt: CGPoint, count: Int, colors: [NSColor], glyphs: [String?]) {
        for _ in 0..<count {
            let angle = CGFloat.random(in: 0.25...(CGFloat.pi - 0.25))
            let speed = CGFloat.random(in: 22...60)
            particles.append(SparkParticle(
                x: pt.x + CGFloat.random(in: -8...8),
                y: pt.y + CGFloat.random(in: -4...8),
                vx: cos(angle) * speed,
                vy: sin(angle) * speed + 12,
                life: 0,
                maxLife: Double.random(in: 0.65...1.25),
                size: CGFloat.random(in: 2.0...3.8),
                color: colors.randomElement() ?? .white,
                glyph: glyphs.randomElement() ?? nil
            ))
        }
    }

    private func updateParticles(dt: Double) {
        particleSpawnAcc += dt
        let anchor = petCenterPoint()

        let spawnInterval: Double
        switch snapshot.mood {
        case .idle:     spawnInterval = isSleeping ? 1.50 : 99.0
        case .thinking: spawnInterval = 0.55
        case .coding:   spawnInterval = 0.28
        case .running:  spawnInterval = 0.22
        case .reading:  spawnInterval = 0.65
        case .waiting:  spawnInterval = 0.50
        case .error:    spawnInterval = 0.45
        case .done:     spawnInterval = 0.25
        }

        if particleSpawnAcc >= spawnInterval {
            particleSpawnAcc = 0
            let accent = snapshot.mood.accentColor
            let sec = snapshot.mood.secondaryColor

            switch snapshot.mood {
            case .idle where isSleeping:
                particles.append(SparkParticle(
                    x: anchor.x + 10,
                    y: anchor.y + 16,
                    vx: 5,
                    vy: 15,
                    life: 0,
                    maxLife: 1.85,
                    size: 9.5,
                    color: NSColor(calibratedRed: 0.68, green: 0.84, blue: 1.0, alpha: 0.90),
                    glyph: "Z"
                ))
            case .thinking:
                particles.append(SparkParticle(
                    x: anchor.x + CGFloat.random(in: -12...12),
                    y: anchor.y + 20,
                    vx: CGFloat.random(in: -5...5),
                    vy: CGFloat.random(in: 14...24),
                    life: 0,
                    maxLife: 1.1,
                    size: CGFloat.random(in: 2.0...3.2),
                    color: Bool.random() ? accent : sec,
                    glyph: Bool.random() ? "✦" : nil
                ))
            case .coding:
                let syms = ["{", "}", ";", "<", ">", "0", "1"]
                particles.append(SparkParticle(
                    x: anchor.x + CGFloat.random(in: -14...14),
                    y: anchor.y + 10,
                    vx: CGFloat.random(in: -14...14),
                    vy: CGFloat.random(in: 22...36),
                    life: 0,
                    maxLife: 0.85,
                    size: 8.5,
                    color: Bool.random() ? accent : sec,
                    glyph: syms.randomElement()
                ))
            case .running:
                particles.append(SparkParticle(
                    x: anchor.x + CGFloat.random(in: -14...14),
                    y: anchor.y + 2,
                    vx: CGFloat.random(in: -28...28),
                    vy: CGFloat.random(in: 28...52),
                    life: 0,
                    maxLife: 0.65,
                    size: CGFloat.random(in: 1.8...3.0),
                    color: Bool.random() ? accent : .white,
                    glyph: nil
                ))
            case .reading:
                particles.append(SparkParticle(
                    x: anchor.x + CGFloat.random(in: -10...10),
                    y: anchor.y + 16,
                    vx: CGFloat.random(in: -6...6),
                    vy: CGFloat.random(in: 12...20),
                    life: 0,
                    maxLife: 0.95,
                    size: 2.4,
                    color: accent,
                    glyph: "·"
                ))
            case .waiting:
                particles.append(SparkParticle(
                    x: anchor.x + CGFloat.random(in: -6...6),
                    y: anchor.y + 22,
                    vx: CGFloat.random(in: -4...4),
                    vy: 18,
                    life: 0,
                    maxLife: 1.0,
                    size: 10,
                    color: accent,
                    glyph: "!"
                ))
            case .done:
                particles.append(SparkParticle(
                    x: anchor.x + CGFloat.random(in: -16...16),
                    y: anchor.y + 14,
                    vx: CGFloat.random(in: -18...18),
                    vy: CGFloat.random(in: 24...44),
                    life: 0,
                    maxLife: 0.95,
                    size: 8,
                    color: Bool.random() ? accent : sec,
                    glyph: "✦"
                ))
            default:
                break
            }
        }

        for i in particles.indices.reversed() {
            particles[i].life += dt
            particles[i].x += particles[i].vx * CGFloat(dt)
            particles[i].y += particles[i].vy * CGFloat(dt)
            particles[i].vy -= 12.0 * CGFloat(dt)
            if particles[i].life >= particles[i].maxLife {
                particles.remove(at: i)
            }
        }
        if particles.count > 48 {
            particles.removeFirst(particles.count - 48)
        }
    }

    private func petStageCenterX(in zone: NSRect, scale s: CGFloat) -> CGFloat {
        let leftOffset: CGFloat = preferences.showVial ? 26 * s : 0
        let rightOffset: CGFloat = preferences.showPlant ? 24 * s : 0
        let stageLeft = zone.minX + leftOffset
        let stageRight = zone.maxX - rightOffset
        return (stageLeft + stageRight) * 0.5
    }

    private func petCenterPoint() -> CGPoint {
        let zone = interactivePillRect()
        let s = CGFloat(preferences.scale)
        return CGPoint(
            x: petStageCenterX(in: zone, scale: s) + petWalkX * s,
            y: baselineY + 18 * s + jumpY * s
        )
    }

    // MARK: - 无框栖息渲染

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)

        let s = CGFloat(preferences.scale)
        let zone = interactivePillRect()

        // 1. 仅在悬停或活跃态，沿着输入框顶线铺一条极细的棱镜微光落脚线（完全无外框！）
        drawPerchGlowLine(in: ctx, zone: zone)

        // 2. 左侧迷你无框水晶瓶（直接立在横线上）
        if preferences.showVial {
            let vialRect = NSRect(x: zone.minX + 4 * s, y: baselineY + 1.0, width: 14 * s, height: 28 * s)
            drawMiniCrystalVial(in: ctx, rect: vialRect, scale: s)
        }

        // 3. 中间像素灵宠直接踩在输入框顶线上
        drawPetStage(in: ctx, zone: zone, scale: s)

        // 4. 右侧星晶像素小盆栽（参考图同款治愈系天际线微景）
        if preferences.showPlant {
            drawPixelCactus(in: ctx, origin: CGPoint(x: zone.maxX - 20 * s, y: baselineY), scale: s)
        }

        // 5. 粒子效果
        drawParticles(in: ctx)

        // 6. 悬停黑曜毛玻璃详情浮卡
        if hoverAlpha > 0.01 {
            drawHoverHUDCard(in: ctx, rect: cardRect(), alpha: CGFloat(hoverAlpha))
        }
    }

    private func drawPerchGlowLine(in ctx: CGContext, zone: NSRect) {
        let baseAlpha: CGFloat = snapshot.mood == .idle ? (0.14 + CGFloat(hoverAlpha) * 0.45) : (0.55 + CGFloat(hoverAlpha) * 0.30)
        guard baseAlpha > 0.02 else { return }
        let cs = CGColorSpaceCreateDeviceRGB()
        let c1 = snapshot.mood.accentColor
        let c2 = snapshot.mood.secondaryColor
        let colors = [
            c1.withAlphaComponent(0.0).cgColor,
            c1.withAlphaComponent(baseAlpha).cgColor,
            NSColor.white.withAlphaComponent(baseAlpha * 0.65).cgColor,
            c2.withAlphaComponent(baseAlpha).cgColor,
            c2.withAlphaComponent(0.0).cgColor
        ] as CFArray
        if let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 0.25, 0.5, 0.75, 1.0]) {
            ctx.saveGState()
            ctx.clip(to: CGRect(x: zone.minX - 10, y: baselineY - 1.0, width: zone.width + 20, height: 2.0))
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: zone.minX - 10, y: baselineY),
                end: CGPoint(x: zone.maxX + 10, y: baselineY),
                options: []
            )
            ctx.restoreGState()
        }
    }

    private func drawMiniCrystalVial(in ctx: CGContext, rect: NSRect, scale s: CGFloat) {
        let pct = min(100.0, max(0.0, smoothContextPct))
        let ratio = CGFloat(pct / 100.0)

        let liquidTop: NSColor
        let liquidBottom: NSColor
        if pct < 55 {
            liquidTop = NSColor(calibratedRed: 0.32, green: 0.84, blue: 0.99, alpha: 0.95)
            liquidBottom = NSColor(calibratedRed: 0.22, green: 0.48, blue: 0.96, alpha: 0.95)
        } else if pct < 78 {
            liquidTop = NSColor(calibratedRed: 0.72, green: 0.42, blue: 0.99, alpha: 0.95)
            liquidBottom = NSColor(calibratedRed: 0.38, green: 0.32, blue: 0.94, alpha: 0.95)
        } else if pct < 90 {
            liquidTop = NSColor(calibratedRed: 0.99, green: 0.78, blue: 0.22, alpha: 0.96)
            liquidBottom = NSColor(calibratedRed: 0.94, green: 0.46, blue: 0.18, alpha: 0.96)
        } else {
            let pulse = CGFloat(0.85 + 0.15 * sin(time * 6.0))
            liquidTop = NSColor(calibratedRed: 1.0 * pulse, green: 0.32, blue: 0.48, alpha: 0.98)
            liquidBottom = NSColor(calibratedRed: 0.76, green: 0.12, blue: 0.36, alpha: 0.98)
        }

        let radius = rect.width * 0.40
        let tubePath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

        ctx.saveGState()
        ctx.addPath(tubePath)
        ctx.setFillColor(NSColor(calibratedRed: 0.04, green: 0.05, blue: 0.09, alpha: 0.72).cgColor)
        ctx.fillPath()

        ctx.addPath(tubePath)
        ctx.clip()

        let innerInset: CGFloat = 1.2
        let innerH = rect.height - innerInset * 2
        let fillH = max(pct > 0.5 ? 3.0 : 0.0, innerH * ratio)
        let surfaceY = rect.minY + innerInset + fillH

        if fillH > 0.5 {
            let waveSpeed = snapshot.mood == .idle ? 2.4 : 4.2
            let waveAmp: CGFloat = 1.2 * s
            let wavePath = CGMutablePath()
            wavePath.move(to: CGPoint(x: rect.minX, y: rect.minY))
            wavePath.addLine(to: CGPoint(x: rect.minX, y: surfaceY))
            let steps = 10
            for i in 0...steps {
                let t = CGFloat(i) / CGFloat(steps)
                let x = rect.minX + t * rect.width
                let w1 = sin(Double(t) * .pi * 2.0 + time * waveSpeed) * Double(waveAmp)
                wavePath.addLine(to: CGPoint(x: x, y: surfaceY + CGFloat(w1)))
            }
            wavePath.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            wavePath.closeSubpath()

            ctx.saveGState()
            ctx.addPath(wavePath)
            ctx.clip()
            let cs = CGColorSpaceCreateDeviceRGB()
            if let grad = CGGradient(colorsSpace: cs, colors: [liquidBottom.cgColor, liquidTop.cgColor] as CFArray, locations: [0, 1]) {
                ctx.drawLinearGradient(
                    grad,
                    start: CGPoint(x: rect.midX, y: rect.minY),
                    end: CGPoint(x: rect.midX, y: surfaceY + 2),
                    options: []
                )
            }
            for b in vialBubbles {
                let by = rect.minY + innerInset + b.y * max(2, fillH - 2)
                let bx = rect.minX + b.x * rect.width
                let br = b.r * s * 0.65
                ctx.setFillColor(NSColor.white.withAlphaComponent(0.45).cgColor)
                ctx.fillEllipse(in: CGRect(x: bx - br, y: by - br, width: br * 2, height: br * 2))
            }
            ctx.restoreGState()
        }

        // 玻璃反光条
        let sheenRect = CGRect(x: rect.minX + 2.2 * s, y: rect.minY + 3.5 * s, width: 1.6 * s, height: rect.height - 7 * s)
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.24).cgColor)
        ctx.fill(sheenRect)
        ctx.restoreGState()

        // 玻璃冷白轮廓与瓶塞
        ctx.saveGState()
        ctx.addPath(tubePath)
        ctx.setStrokeColor(NSColor(calibratedRed: 0.78, green: 0.88, blue: 1.0, alpha: 0.52).cgColor)
        ctx.setLineWidth(0.95)
        ctx.strokePath()

        let capRect = CGRect(x: rect.midX - 4.0 * s, y: rect.maxY - 0.5, width: 8 * s, height: 2.2 * s)
        ctx.setFillColor(NSColor(calibratedRed: 0.64, green: 0.76, blue: 0.98, alpha: 0.75).cgColor)
        ctx.fill(capRect)
        ctx.restoreGState()

        // 悬停时在瓶身上方轻浮一行迷你百分比，平时保持最纯粹的无文字微景
        if hoverAlpha > 0.05 {
            let label = "\(Int(round(pct)))%"
            let attrs: [NSAttributedString.Key: Any] = [
                .font: cachedMonoDigitFont(size: 8.5 * s),
                .foregroundColor: (liquidTop.blended(withFraction: 0.4, of: .white) ?? .white).withAlphaComponent(CGFloat(hoverAlpha))
            ]
            let str = NSAttributedString(string: label, attributes: attrs)
            str.draw(at: NSPoint(x: rect.midX - str.size().width * 0.5, y: rect.maxY + 3.5 * s))
        }
    }

    /// 右侧像素星晶小仙人掌盆栽（9x10 像素，直接稳稳坐在输入框顶线上）
    private func drawPixelCactus(in ctx: CGContext, origin: CGPoint, scale s: CGFloat) {
        let px = 1.8 * s
        let rows = [
            "....F....",
            "...GGG...",
            ".G.GLG...",
            ".G.GGG.G.",
            ".GGGLG.G.",
            "..GGGGGG.",
            "...GGG...",
            "..PPPPP..",
            "..PDDDP..",
            "...PPP..."
        ]
        let flowerColor = snapshot.mood.accentColor
        let gDark = NSColor(calibratedRed: 0.16, green: 0.62, blue: 0.46, alpha: 1.0)
        let gLight = NSColor(calibratedRed: 0.34, green: 0.88, blue: 0.68, alpha: 1.0)
        let potRim = NSColor(calibratedRed: 0.72, green: 0.44, blue: 0.32, alpha: 1.0)
        let potDark = NSColor(calibratedRed: 0.48, green: 0.28, blue: 0.22, alpha: 1.0)

        let h = rows.count
        ctx.saveGState()
        for (rIdx, row) in rows.enumerated() {
            let y = origin.y + CGFloat(h - 1 - rIdx) * px
            for (cIdx, ch) in row.enumerated() {
                let col: NSColor
                switch ch {
                case "F": col = flowerColor
                case "G": col = gDark
                case "L": col = gLight
                case "P": col = potRim
                case "D": col = potDark
                default:  continue
                }
                ctx.setFillColor(col.cgColor)
                ctx.fill(CGRect(x: origin.x + CGFloat(cIdx) * px, y: y, width: px + 0.12, height: px + 0.12))
            }
        }
        ctx.restoreGState()
    }

    private func drawPetStage(in ctx: CGContext, zone: NSRect, scale s: CGFloat) {
        let pixelSize = 2.25 * s
        let spriteW = 16.0 * pixelSize
        let stageCenterX = petStageCenterX(in: zone, scale: s)
        let footY = baselineY - 1.0
        let petX = stageCenterX + petWalkX * s - spriteW * 0.5

        // 1. 脚底极淡情绪微光投影（贴在横线上）
        let shadowScale = max(0.42, 1.0 - jumpY / 52.0)
        let shadowW = 22.0 * s * shadowScale
        let shadowH = 4.2 * s * shadowScale
        ctx.saveGState()
        ctx.setFillColor(snapshot.mood.accentColor.withAlphaComponent(0.32 * shadowScale).cgColor)
        ctx.fillEllipse(in: CGRect(
            x: petX + spriteW * 0.5 - shadowW * 0.5,
            y: footY - shadowH * 0.35,
            width: shadowW,
            height: shadowH
        ))
        ctx.restoreGState()

        // 2. 活跃态背后柔和星曜晕光
        let floatOffset: CGFloat = (preferences.species == .cyberGhost)
            ? CGFloat(sin(time * 3.0) * 3.0) * s
            : (snapshot.mood == .thinking ? CGFloat(sin(time * 2.4) * 1.1) * s : 0)

        if snapshot.mood != .idle || pokeHappyRemaining > 0 {
            let haloCenter = CGPoint(x: petX + spriteW * 0.5, y: footY + spriteW * 0.45 + jumpY * s + floatOffset)
            let haloR = 25.0 * s
            let cs = CGColorSpaceCreateDeviceRGB()
            let hc = snapshot.mood.accentColor
            if let grad = CGGradient(colorsSpace: cs, colors: [hc.withAlphaComponent(0.32).cgColor, hc.withAlphaComponent(0.0).cgColor] as CFArray, locations: [0, 1]) {
                ctx.saveGState()
                ctx.drawRadialGradient(grad, startCenter: haloCenter, startRadius: 0, endCenter: haloCenter, endRadius: haloR, options: [])
                ctx.restoreGState()
            }
        }

        // 3. 像素灵宠本体
        let pose = currentPetPose()
        let breathSX = squashX * CGFloat(1.0 + sin(time * 2.6) * 0.018)
        let breathSY = squashY * CGFloat(1.0 - sin(time * 2.6) * 0.018)

        PetSprites.draw(
            in: ctx,
            species: preferences.species,
            pose: pose,
            mood: snapshot.mood,
            origin: CGPoint(x: petX, y: footY + jumpY * s + floatOffset),
            pixelSize: pixelSize,
            facingLeft: petFacingLeft,
            squashX: breathSX,
            squashY: breathSY
        )

        // 4. 并行子 Agent 环绕小星
        let subCount = min(6, snapshot.activeSubagents)
        if subCount > 0 {
            let orbitCenter = CGPoint(x: petX + spriteW * 0.5, y: footY + spriteW * 0.62 + jumpY * s)
            for i in 0..<subCount {
                let angle = time * 2.6 + Double(i) * (.pi * 2.0 / Double(subCount))
                let ox = orbitCenter.x + CGFloat(cos(angle)) * 21.0 * s
                let oy = orbitCenter.y + CGFloat(sin(angle)) * 8.0 * s
                let r: CGFloat = 2.3 * s
                ctx.saveGState()
                ctx.setFillColor(CompanionMood.thinking.accentColor.withAlphaComponent(0.95).cgColor)
                ctx.fillEllipse(in: CGRect(x: ox - r, y: oy - r, width: r * 2, height: r * 2))
                ctx.setFillColor(NSColor.white.withAlphaComponent(0.9).cgColor)
                ctx.fillEllipse(in: CGRect(x: ox - r * 0.45, y: oy - r * 0.45, width: r * 0.9, height: r * 0.9))
                ctx.restoreGState()
            }
        }
    }

    private func currentPetPose() -> PetPose {
        if pokeHappyRemaining > 0 || snapshot.mood == .done {
            return .happy
        }
        switch snapshot.mood {
        case .done:
            return .happy
        case .waiting, .error:
            return Int(time * 4.0) % 2 == 0 ? .alert : .idle0
        case .coding, .running:
            return Int(time * 7.0) % 2 == 0 ? .work0 : .work1
        case .thinking, .reading:
            if blinkRemaining > 0 { return .blink }
            return Int(time * 2.4) % 2 == 0 ? .idle0 : .idle1
        case .idle:
            if isSleeping {
                return Int(time * 1.1) % 2 == 0 ? .sleep0 : .sleep1
            }
            if abs(petWalkTargetX - petWalkX) > 0.6 {
                return Int(time * 6.0) % 2 == 0 ? .walk0 : .walk1
            }
            if blinkRemaining > 0 { return .blink }
            return Int(time * 1.6) % 2 == 0 ? .idle0 : .idle1
        }
    }

    private func particleFont(forSize size: CGFloat) -> CTFont {
        let clamped = min(16.0, max(7.0, size.isFinite ? size : 8.5))
        let bucket = Int(round(clamped * 2.0))
        if let existing = cachedParticleFonts[bucket] {
            return existing
        }
        let ptSize = CGFloat(bucket) * 0.5
        let font = CTFontCreateWithName("Menlo-Bold" as CFString, ptSize, nil)
        cachedParticleFonts[bucket] = font
        return font
    }

    private func cachedSystemFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let bucket = Int(round(max(6.0, size) * 2.0))
        let key = "\(bucket)_\(weight.rawValue)"
        if let existing = cachedSystemFonts[key] {
            return existing
        }
        let font = NSFont.systemFont(ofSize: CGFloat(bucket) * 0.5, weight: weight)
        cachedSystemFonts[key] = font
        return font
    }

    private func cachedMonoDigitFont(size: CGFloat) -> NSFont {
        let bucket = Int(round(max(6.0, size) * 2.0))
        if let existing = cachedMonoDigitFonts[bucket] {
            return existing
        }
        let font = NSFont.monospacedDigitSystemFont(ofSize: CGFloat(bucket) * 0.5, weight: .semibold)
        cachedMonoDigitFonts[bucket] = font
        return font
    }

    private func drawParticles(in ctx: CGContext) {
        for p in particles {
            guard p.maxLife > 0, p.x.isFinite, p.y.isFinite, p.size.isFinite else { continue }
            let progress = p.life / p.maxLife
            let alpha = CGFloat(min(1.0, max(0.0, 1.0 - progress)))
            guard alpha > 0.01 else { continue }
            let col = p.color.withAlphaComponent(alpha)

            if let glyph = p.glyph, !glyph.isEmpty {
                switch glyph {
                case "✦":
                    drawFourPointStar(in: ctx, center: CGPoint(x: p.x, y: p.y), radius: max(2.4, p.size * 0.55), filled: true, color: col)
                case "✧":
                    drawFourPointStar(in: ctx, center: CGPoint(x: p.x, y: p.y), radius: max(2.4, p.size * 0.55), filled: false, color: col)
                case "♥":
                    drawMiniHeart(in: ctx, center: CGPoint(x: p.x, y: p.y), radius: max(3.2, p.size * 0.72), color: col)
                case "×":
                    drawCrossSymbol(in: ctx, center: CGPoint(x: p.x, y: p.y), radius: max(2.4, p.size * 0.52), color: col)
                case "·":
                    let r = max(1.2, p.size * 0.45)
                    ctx.saveGState()
                    ctx.setFillColor(col.cgColor)
                    ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
                    ctx.restoreGState()
                default:
                    drawASCIIGlyph(glyph, in: ctx, at: CGPoint(x: p.x, y: p.y), size: p.size, color: col)
                }
            } else {
                ctx.saveGState()
                ctx.setFillColor(col.cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - p.size * 0.5, y: p.y - p.size * 0.5, width: p.size, height: p.size))
                ctx.restoreGState()
            }
        }
    }

    private func drawFourPointStar(in ctx: CGContext, center: CGPoint, radius r: CGFloat, filled: Bool, color: NSColor) {
        let inner = r * 0.28
        let path = CGMutablePath()
        path.move(to: CGPoint(x: center.x, y: center.y + r))
        path.addLine(to: CGPoint(x: center.x + inner, y: center.y + inner))
        path.addLine(to: CGPoint(x: center.x + r, y: center.y))
        path.addLine(to: CGPoint(x: center.x + inner, y: center.y - inner))
        path.addLine(to: CGPoint(x: center.x, y: center.y - r))
        path.addLine(to: CGPoint(x: center.x - inner, y: center.y - inner))
        path.addLine(to: CGPoint(x: center.x - r, y: center.y))
        path.addLine(to: CGPoint(x: center.x - inner, y: center.y + inner))
        path.closeSubpath()

        ctx.saveGState()
        ctx.addPath(path)
        if filled {
            ctx.setFillColor(color.cgColor)
            ctx.fillPath()
        } else {
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(max(0.8, r * 0.24))
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    private func drawMiniHeart(in ctx: CGContext, center: CGPoint, radius r: CGFloat, color: NSColor) {
        let path = CGMutablePath()
        let bottom = CGPoint(x: center.x, y: center.y - r * 0.85)
        let topMid = CGPoint(x: center.x, y: center.y + r * 0.35)
        path.move(to: bottom)
        path.addCurve(
            to: topMid,
            control1: CGPoint(x: center.x - r * 1.15, y: center.y - r * 0.15),
            control2: CGPoint(x: center.x - r * 0.95, y: center.y + r * 1.05)
        )
        path.addCurve(
            to: bottom,
            control1: CGPoint(x: center.x + r * 0.95, y: center.y + r * 1.05),
            control2: CGPoint(x: center.x + r * 1.15, y: center.y - r * 0.15)
        )
        path.closeSubpath()

        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(color.cgColor)
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func drawCrossSymbol(in ctx: CGContext, center: CGPoint, radius r: CGFloat, color: NSColor) {
        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(max(1.1, r * 0.36))
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: center.x - r, y: center.y - r))
        ctx.addLine(to: CGPoint(x: center.x + r, y: center.y + r))
        ctx.move(to: CGPoint(x: center.x - r, y: center.y + r))
        ctx.addLine(to: CGPoint(x: center.x + r, y: center.y - r))
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawASCIIGlyph(_ text: String, in ctx: CGContext, at origin: CGPoint, size: CGFloat, color: NSColor) {
        let utf16 = Array(text.utf16)
        guard !utf16.isEmpty else { return }
        let font = particleFont(forSize: size)
        var chars = utf16
        var glyphs = [CGGlyph](repeating: 0, count: chars.count)
        guard CTFontGetGlyphsForCharacters(font, &chars, &glyphs, chars.count) else {
            let r = max(1.4, size * 0.25)
            ctx.saveGState()
            ctx.setFillColor(color.cgColor)
            ctx.fillEllipse(in: CGRect(x: origin.x - r, y: origin.y - r, width: r * 2, height: r * 2))
            ctx.restoreGState()
            return
        }
        var advances = [CGSize](repeating: .zero, count: glyphs.count)
        CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &advances, glyphs.count)
        var positions = [CGPoint](repeating: .zero, count: glyphs.count)
        var cursorX = origin.x
        for i in 0..<glyphs.count {
            positions[i] = CGPoint(x: cursorX, y: origin.y)
            cursorX += advances[i].width
        }
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.setFillColor(color.cgColor)
        CTFontDrawGlyphs(font, glyphs, positions, glyphs.count, ctx)
        ctx.restoreGState()
    }

    private func drawHoverHUDCard(in ctx: CGContext, rect: NSRect, alpha: CGFloat) {
        let path = CGPath(roundedRect: rect, cornerWidth: 12, cornerHeight: 12, transform: nil)
        let accent = snapshot.mood.accentColor

        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(NSColor(calibratedRed: 0.055, green: 0.065, blue: 0.115, alpha: 0.92 * alpha).cgColor)
        ctx.fillPath()
        ctx.addPath(path)
        ctx.setStrokeColor(accent.withAlphaComponent(0.55 * alpha).cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokePath()
        ctx.restoreGState()

        let padX: CGFloat = 12
        var curY = rect.maxY - 22

        ctx.saveGState()
        ctx.setFillColor(accent.withAlphaComponent(alpha).cgColor)
        ctx.fillEllipse(in: CGRect(x: rect.minX + padX, y: curY + 3, width: 7, height: 7))
        ctx.restoreGState()

        let titleText = snapshot.isDemoMode ? "演示 · \(snapshot.mood.displayName)" : snapshot.mood.displayName
        drawText(titleText, at: CGPoint(x: rect.minX + padX + 12, y: curY), size: 11.5, weight: .semibold,
                 color: NSColor.white.withAlphaComponent(0.95 * alpha))

        let petTag = preferences.species.displayName
        let tagAttr = NSAttributedString(string: petTag, attributes: [
            .font: cachedSystemFont(size: 9.5, weight: .medium),
            .foregroundColor: accent.withAlphaComponent(0.90 * alpha)
        ])
        tagAttr.draw(at: NSPoint(x: rect.maxX - padX - tagAttr.size().width, y: curY + 1))

        curY -= 18
        var subLine = snapshot.modelName
        if !snapshot.effortLevel.isEmpty { subLine += " · \(snapshot.effortLevel)" }
        if !snapshot.statusDetail.isEmpty {
            subLine = snapshot.sessionName.isEmpty ? snapshot.statusDetail : "\(snapshot.sessionName) · \(snapshot.statusDetail)"
        } else if !snapshot.sessionName.isEmpty {
            subLine = "\(snapshot.sessionName) · \(subLine)"
        }
        if snapshot.activeSubagents > 0 { subLine += " · \(snapshot.activeSubagents) 子任务" }
        drawText(truncate(subLine, maxLen: 30), at: CGPoint(x: rect.minX + padX, y: curY), size: 10.0, weight: .regular,
                 color: NSColor(calibratedRed: 0.72, green: 0.78, blue: 0.92, alpha: 0.90 * alpha))

        curY -= 19
        let tokenStr = formatTokens(snapshot.contextTokens) + " / " + formatTokens(snapshot.contextWindowSize)
        drawText("上下文 \(Int(round(smoothContextPct)))%  (\(tokenStr))",
                 at: CGPoint(x: rect.minX + padX, y: curY), size: 10.0, weight: .medium,
                 color: NSColor(calibratedRed: 0.85, green: 0.92, blue: 1.0, alpha: 0.92 * alpha))

        curY -= 8
        let barRect = CGRect(x: rect.minX + padX, y: curY, width: rect.width - padX * 2, height: 3.5)
        let barBg = CGPath(roundedRect: barRect, cornerWidth: 1.75, cornerHeight: 1.75, transform: nil)
        ctx.saveGState()
        ctx.addPath(barBg)
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.12 * alpha).cgColor)
        ctx.fillPath()
        let fillW = max(2, barRect.width * CGFloat(min(1.0, max(0.0, smoothContextPct / 100.0))))
        let barFill = CGPath(roundedRect: CGRect(x: barRect.minX, y: barRect.minY, width: fillW, height: barRect.height),
                             cornerWidth: 1.75, cornerHeight: 1.75, transform: nil)
        ctx.addPath(barFill)
        ctx.setFillColor(accent.withAlphaComponent(0.92 * alpha).cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        curY -= 16
        var metaParts: [String] = []
        if let hit = snapshot.cacheHitRatio {
            metaParts.append(String(format: "缓存 %.1f%%", hit * 100.0))
        }
        if let fh = snapshot.fiveHourPercent { metaParts.append("5h \(Int(round(fh)))%") }
        if let sd = snapshot.sevenDayPercent { metaParts.append("周 \(Int(round(sd)))%") }
        let metaLine = metaParts.isEmpty ? "单击戳它 · 双击换宠 · 拖动对齐横线" : metaParts.joined(separator: " · ")
        drawText(metaLine, at: CGPoint(x: rect.minX + padX, y: curY), size: 9.2, weight: .regular,
                 color: NSColor(calibratedRed: 0.56, green: 0.64, blue: 0.80, alpha: 0.88 * alpha))
    }

    private func drawText(_ text: String, at pt: CGPoint, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
        guard !text.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: cachedSystemFont(size: size, weight: weight),
            .foregroundColor: color
        ]
        NSAttributedString(string: text, attributes: attrs).draw(at: pt)
    }

    private func formatTokens(_ n: Int) -> String {
        if n >= 1_000_000 {
            let val = Double(n) / 1_000_000.0
            return val.truncatingRemainder(dividingBy: 1) < 0.05 ? String(format: "%.0fM", val) : String(format: "%.1fM", val)
        } else if n >= 1_000 {
            return String(format: "%.0fK", Double(n) / 1_000.0)
        }
        return "\(n)"
    }

    private func truncate(_ s: String, maxLen: Int) -> String {
        if s.count <= maxLen { return s }
        return String(s.prefix(maxLen - 1)) + "…"
    }

    // MARK: - 鼠标交互

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard interactivePillRect().insetBy(dx: -4, dy: -4).contains(pt) else { return }
        isDragging = true
        didMoveDuringDrag = false
        dragStartScreenPoint = NSEvent.mouseLocation
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        let cur = NSEvent.mouseLocation
        let dx = cur.x - dragStartScreenPoint.x
        let dy = cur.y - dragStartScreenPoint.y
        if hypot(dx, dy) > 3.0 {
            didMoveDuringDrag = true
            dragStartScreenPoint = cur
            onDragDelta?(dx, dy)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        if didMoveDuringDrag {
            onDragFinished?()
            return
        }
        let now = Date().timeIntervalSince1970
        if event.clickCount >= 2 || (now - lastClickTime) < 0.30 {
            lastClickTime = 0
            onCycleSpecies?()
            pokePet()
        } else {
            lastClickTime = now
            pokePet()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onRequestContextMenu?(event, self)
    }
}
