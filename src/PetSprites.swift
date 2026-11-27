import Cocoa

enum PetPose {
    case idle0
    case idle1
    case blink
    case walk0
    case walk1
    case sleep0
    case sleep1
    case work0
    case work1
    case happy
    case alert
}

struct PetSpritePalette {
    let outline: NSColor   // 冷曜描边，确保黑底清晰立体
    let bodyDark: NSColor  // 黑曜主色
    let bodyMid: NSColor   // 曜石亮面
    let belly: NSColor     // 胸腹/高光柔和色
    let accent: NSColor    // 情绪动态发光主色
    let accent2: NSColor   // 情绪动态发光副色
    let eye: NSColor       // 晶瞳高亮
    let blush: NSColor     // 腮红/微暖点缀
    let white: NSColor     // 瞳仁反光/星芒白
}

enum PetSprites {
    static func palette(for species: PetSpecies, mood: CompanionMood) -> PetSpritePalette {
        let a1 = mood.accentColor
        let a2 = mood.secondaryColor
        switch species {
        case .obsidianCat:
            return PetSpritePalette(
                outline:  NSColor(calibratedRed: 0.30, green: 0.38, blue: 0.58, alpha: 0.96),
                bodyDark: NSColor(calibratedRed: 0.11, green: 0.13, blue: 0.21, alpha: 1.0),
                bodyMid:  NSColor(calibratedRed: 0.18, green: 0.22, blue: 0.34, alpha: 1.0),
                belly:    NSColor(calibratedRed: 0.34, green: 0.42, blue: 0.60, alpha: 1.0),
                accent:   a1,
                accent2:  a2,
                eye:      a1.blended(withFraction: 0.35, of: .white) ?? a1,
                blush:    NSColor(calibratedRed: 0.96, green: 0.48, blue: 0.72, alpha: 0.90),
                white:    NSColor(calibratedRed: 0.95, green: 0.98, blue: 1.00, alpha: 1.0)
            )
        case .prismSlime:
            return PetSpritePalette(
                outline:  a1.blended(withFraction: 0.25, of: .white) ?? a1,
                bodyDark: NSColor(calibratedRed: 0.13, green: 0.17, blue: 0.30, alpha: 0.90),
                bodyMid:  a2.blended(withFraction: 0.45, of: NSColor(calibratedRed: 0.10, green: 0.14, blue: 0.24, alpha: 1)) ?? a2,
                belly:    a1.blended(withFraction: 0.55, of: NSColor(calibratedRed: 0.15, green: 0.20, blue: 0.32, alpha: 1)) ?? a1,
                accent:   a1,
                accent2:  a2,
                eye:      NSColor(calibratedRed: 0.96, green: 0.99, blue: 1.0, alpha: 1.0),
                blush:    NSColor(calibratedRed: 0.97, green: 0.54, blue: 0.78, alpha: 0.85),
                white:    NSColor(calibratedRed: 0.97, green: 0.99, blue: 1.0, alpha: 1.0)
            )
        case .cyberGhost:
            return PetSpritePalette(
                outline:  NSColor(calibratedRed: 0.42, green: 0.52, blue: 0.76, alpha: 0.96),
                bodyDark: NSColor(calibratedRed: 0.14, green: 0.16, blue: 0.27, alpha: 0.96),
                bodyMid:  NSColor(calibratedRed: 0.24, green: 0.28, blue: 0.44, alpha: 0.96),
                belly:    NSColor(calibratedRed: 0.76, green: 0.84, blue: 0.98, alpha: 0.95),
                accent:   a1,
                accent2:  a2,
                eye:      a1.blended(withFraction: 0.25, of: .white) ?? a1,
                blush:    NSColor(calibratedRed: 0.86, green: 0.46, blue: 0.98, alpha: 0.88),
                white:    NSColor(calibratedRed: 0.96, green: 0.99, blue: 1.0, alpha: 1.0)
            )
        case .voidFox:
            return PetSpritePalette(
                outline:  NSColor(calibratedRed: 0.44, green: 0.36, blue: 0.68, alpha: 0.96),
                bodyDark: NSColor(calibratedRed: 0.14, green: 0.12, blue: 0.24, alpha: 1.0),
                bodyMid:  NSColor(calibratedRed: 0.25, green: 0.20, blue: 0.40, alpha: 1.0),
                belly:    NSColor(calibratedRed: 0.82, green: 0.86, blue: 0.98, alpha: 0.95),
                accent:   a1,
                accent2:  a2,
                eye:      a1.blended(withFraction: 0.30, of: .white) ?? a1,
                blush:    NSColor(calibratedRed: 0.98, green: 0.52, blue: 0.66, alpha: 0.88),
                white:    NSColor(calibratedRed: 0.96, green: 0.98, blue: 1.0, alpha: 1.0)
            )
        }
    }

    static func grid(species: PetSpecies, pose: PetPose) -> [String] {
        switch species {
        case .obsidianCat: return catGrid(pose)
        case .prismSlime:  return slimeGrid(pose)
        case .cyberGhost:  return ghostGrid(pose)
        case .voidFox:     return foxGrid(pose)
        }
    }

    // 字符含义:
    // . 透明   O 描边   D 暗体   M 亮体   B 胸腹/浅面   A 发光主色   P 发光副色   E 晶瞳   W 白色高光   R 腮红
    static func draw(
        in ctx: CGContext,
        species: PetSpecies,
        pose: PetPose,
        mood: CompanionMood,
        origin: CGPoint,
        pixelSize: CGFloat,
        facingLeft: Bool,
        squashX: CGFloat = 1.0,
        squashY: CGFloat = 1.0
    ) {
        let rows = grid(species: species, pose: pose)
        guard !rows.isEmpty else { return }
        let h = rows.count
        let w = rows[0].count
        let pal = palette(for: species, mood: mood)

        let totalW = CGFloat(w) * pixelSize

        ctx.saveGState()
        // 以脚底中心为缩放支点，做弹性形变（squash & stretch）和左右翻转
        ctx.translateBy(x: origin.x + totalW * 0.5, y: origin.y)
        ctx.scaleBy(x: (facingLeft ? -1.0 : 1.0) * squashX, y: squashY)
        ctx.translateBy(x: -totalW * 0.5, y: 0)

        for (rIdx, row) in rows.enumerated() {
            let y = CGFloat(h - 1 - rIdx) * pixelSize
            for (cIdx, ch) in row.enumerated() {
                guard ch != "." else { continue }
                let color: NSColor
                switch ch {
                case "O": color = pal.outline
                case "D": color = pal.bodyDark
                case "M": color = pal.bodyMid
                case "B": color = pal.belly
                case "A": color = pal.accent
                case "P": color = pal.accent2
                case "E": color = pal.eye
                case "W": color = pal.white
                case "R": color = pal.blush
                default:  continue
                }
                ctx.setFillColor(color.cgColor)
                // 略微 +0.15pt 防止非整数缩放出现发丝缝
                ctx.fill(CGRect(x: CGFloat(cIdx) * pixelSize, y: y, width: pixelSize + 0.15, height: pixelSize + 0.15))
            }
        }
        ctx.restoreGState()
    }

    // MARK: - 1. 星曜猫 (Obsidian Cat, 16x16)

    private static func catGrid(_ pose: PetPose) -> [String] {
        switch pose {
        case .idle0:
            return [
                ".......W........",
                "..OO.......OO...",
                ".OAO..OOO..OAO..",
                ".OMOOOOOOOOOMO..",
                ".OMDMMMMMMMDMO..",
                ".ODMMMMMMMMMDO..",
                ".ODWE.MMM.WEDO..",
                ".ODEE.MMM.EEDO..",
                ".ODRM.MVM.MRDO..", // V unused -> fallback handled below? Wait! Use P/B/A!
                "..OODMMBMMDOO.A.",
                "...ODMBBBMDO.PA.",
                "...ODMBBBMDOP...",
                "...ODMMMMMDO....",
                "...ODDDMDDDO....",
                "...OOWO.OWOO....",
                "....OO...OO....."
            ].map { $0.replacingOccurrences(of: "V", with: "A") }

        case .idle1:
            return [
                ".......A........",
                "................",
                "..OO.......OO...",
                ".OAO..OOO..OAO..",
                ".OMOOOOOOOOOMO..",
                ".OMDMMMMMMMDMO..",
                ".ODMMMMMMMMMDO..",
                ".ODWE.MMM.WEDO..",
                ".ODEE.MMM.EEDO..",
                ".ODRM.MAM.MRDO.A",
                "..OODMMBMMDOO.PA",
                "...ODMBBBMDOPP..",
                "...ODMBBBMDO....",
                "...ODMMMMMDO....",
                "...OOWO.OWOO....",
                "....OO...OO....."
            ]

        case .blink:
            return [
                ".......W........",
                "..OO.......OO...",
                ".OAO..OOO..OAO..",
                ".OMOOOOOOOOOMO..",
                ".OMDMMMMMMMDMO..",
                ".ODMMMMMMMMMDO..",
                ".ODMMMMMMMMMDO..",
                ".ODAA.MMM.AADO..",
                ".ODRM.MAM.MRDO..",
                "..OODMMBMMDOO.A.",
                "...ODMBBBMDO.PA.",
                "...ODMBBBMDOP...",
                "...ODMMMMMDO....",
                "...ODDDMDDDO....",
                "...OOWO.OWOO....",
                "....OO...OO....."
            ]

        case .walk0:
            return [
                "......A.........",
                "..OO.......OO...",
                ".OAO..OOO..OAO..",
                ".OMOOOOOOOOOMO..",
                ".OMDMMMMMMMDMO..",
                ".ODMMMMMMMMMDO..",
                ".ODWE.MMM.WEDO..",
                ".ODEE.MMM.EEDO..",
                ".ODRM.MAM.MRDO..",
                "..OODMMBMMDOO.A.",
                "...ODMBBBMDO.PA.",
                "...ODMBBBMDOP...",
                "...ODMMMMMDO....",
                "..OOWO...ODDO...",
                "..OO......OWO...",
                "..........OO...."
            ]

        case .walk1:
            return [
                ".......W........",
                "..OO.......OO...",
                ".OAO..OOO..OAO..",
                ".OMOOOOOOOOOMO..",
                ".OMDMMMMMMMDMO..",
                ".ODMMMMMMMMMDO..",
                ".ODWE.MMM.WEDO..",
                ".ODEE.MMM.EEDO..",
                ".ODRM.MAM.MRDO..",
                "..OODMMBMMDOO...",
                "...ODMBBBMDO.PA.",
                "...ODMBBBMDOP.A.",
                "...ODMMMMMDO....",
                "...ODDO..OOWO...",
                "...OWO....OO....",
                "....OO.........."
            ]

        case .sleep0:
            return [
                "................",
                "................",
                "................",
                "................",
                "................",
                "................",
                "..OO.....OO.....",
                ".OAO.OOO.OAO....",
                ".OMOOOOOOOMOO...",
                ".ODMMMMMMMMMDO..",
                ".ODAA.MM.AAMDO..",
                ".ODRM.MA.MRMDOA.",
                ".ODMMMBBBMMMDPA.",
                ".ODDDDDDDDDDDO..",
                "..OOOOOOOOOOO...",
                "................"
            ]

        case .sleep1:
            return [
                "................",
                "................",
                "................",
                "................",
                "................",
                "................",
                "................",
                "..OO.....OO.....",
                ".OAO.OOO.OAO....",
                ".OMOOOOOOOMOO...",
                ".ODMMMMMMMMMDO..",
                ".ODAA.MM.AAMDOA.",
                ".ODRM.MA.MRMDPA.",
                ".ODMMMBBBMMMDO..",
                "..OOOOOOOOOOO...",
                "................"
            ]

        case .work0:
            return [
                "......A.W.......",
                "..OO.......OO...",
                ".OAO..OOO..OAO..",
                ".OMOOOOOOOOOMO..",
                ".OMDMMMMMMMDMO..",
                ".ODMMMMMMMMMDO..",
                ".ODWE.MMM.WEDO..",
                ".ODEE.MMM.EEDO..",
                ".ODRM.MAM.MRDO.A",
                "..OODMMBMMDOO.PA",
                ".OOWDMBBBMDOPP..",
                ".OO.DMBBBMDO....",
                "....ODMMDWOO....",
                "....O.AA.AO.....",
                "....OOOOOOO.....",
                "................"
            ]

        case .work1:
            return [
                ".......W.P......",
                "..OO.......OO...",
                ".OAO..OOO..OAO..",
                ".OMOOOOOOOOOMO..",
                ".OMDMMMMMMMDMO..",
                ".ODMMMMMMMMMDO..",
                ".ODWE.MMM.WEDO..",
                ".ODEE.MMM.EEDO..",
                ".ODRM.MAM.MRDO..",
                "..OODMMBMMDOO.A.",
                "...ODMBBBMDWO.PA",
                "...ODMBBBMDOOO..",
                "..OOWDMMMDO.....",
                "....O.PA.AO.....",
                "....OOOOOOO.....",
                "................"
            ]

        case .happy:
            return [
                "...W.......W....",
                "..OO.......OO...",
                ".OAO..OOO..OAO..",
                ".OMOOOOOOOOOMO..",
                ".OMDMMMMMMMDMO..",
                ".OD.A.MMM.A.DO..",
                ".ODA.AMMMA.ADO..",
                ".ODRM.MWM.MRDO..",
                ".OOWDMMBMMDWOOA.",
                ".OO.DMBBBMD.OOP.",
                "....DMBBBMD..P..",
                "....ODMMMDO.....",
                "...OOWO.OWOO....",
                "...OO.....OO....",
                "................",
                "................"
            ]

        case .alert:
            return [
                "......WWW.......",
                "..OO..OAO..OO...",
                ".OAO..OOO..OAO..",
                ".OMOOOOOOOOOMO..",
                ".OMDMMMMMMMDMO..",
                ".ODWE.MMM.WEDO..",
                ".ODWE.MMM.WEDO..",
                ".ODEE.MMM.EEDO..",
                ".ODRM.MWM.MRDO..",
                "..OODMMBMMDOO.A.",
                ".OOWDMBBBMDO.PA.",
                ".OO.DMBBBMDOP...",
                "....ODMMMDO.....",
                "...OOWO.OWOO....",
                "....OO...OO.....",
                "................"
            ]
        }
    }

    // MARK: - 2. 棱镜史莱姆 (Prism Slime, 16x16)

    private static func slimeGrid(_ pose: PetPose) -> [String] {
        switch pose {
        case .idle0, .walk0:
            return [
                "................",
                "................",
                "......OOOO......",
                "....OOAMMAOO....",
                "...OAWMMMMMAO...",
                "..OAMMMWWMMMAO..",
                "..OMMMWWWWMMMO..",
                ".OAMMMMPPMMMMAO.",
                ".OMMWE.MM.WEMMO.",
                ".OMMEE.MM.EEMMO.",
                ".OMRMM.MM.MMRMO.",
                ".ODMMMMMMMMMMDO.",
                ".ODDBBBBBBBBDDO.",
                "..OODDDDDDDDOO..",
                "....OOOOOOOO....",
                "................"
            ]
        case .idle1, .walk1:
            return [
                "................",
                "................",
                "................",
                ".....OOOOOO.....",
                "...OOAMMMMAOO...",
                "..OAWMMMMMMWAO..",
                ".OAMMMWWWWMMMAO.",
                ".OMMMMPPPPMMMMO.",
                ".OMMWE.MM.WEMMO.",
                ".OMMEE.MM.EEMMO.",
                ".OMRMM.MM.MMRMO.",
                ".ODMMMMMMMMMMDO.",
                ".ODDBBBBBBBBDDO.",
                ".OODDDDDDDDDDOO.",
                "...OOOOOOOOOO...",
                "................"
            ]
        case .blink:
            return [
                "................",
                "................",
                "......OOOO......",
                "....OOAMMAOO....",
                "...OAWMMMMMAO...",
                "..OAMMMWWMMMAO..",
                "..OMMMWWWWMMMO..",
                ".OAMMMMPPMMMMAO.",
                ".OMMMMMMMMMMMMO.",
                ".OMMAA.MM.AAMMO.",
                ".OMRMM.MM.MMRMO.",
                ".ODMMMMMMMMMMDO.",
                ".ODDBBBBBBBBDDO.",
                "..OODDDDDDDDOO..",
                "....OOOOOOOO....",
                "................"
            ]
        case .sleep0, .sleep1:
            return [
                "................",
                "................",
                "................",
                "................",
                "................",
                "................",
                "....OOOOOOOO....",
                "..OOAMMMMMMAOO..",
                ".OAWMMWWWWMMWAO.",
                ".OMMMMPPPPMMMMO.",
                ".OMMAA.MM.AAMMO.",
                ".OMRMM.MM.MMRMO.",
                ".ODDBBBBBBBBDDO.",
                ".OODDDDDDDDDDOO.",
                "..OOOOOOOOOOOO..",
                "................"
            ]
        case .work0, .work1:
            return [
                "......W.A.......",
                ".....OOOOOO.....",
                "...OOAMMMMAOO...",
                "..OAWMMWWMMWAO..",
                ".OAMMMWWWWMMMAO.",
                ".OMMWE.AA.WEMMO.",
                ".OMMEE.PP.EEMMO.",
                ".OMRMM.AA.MMRMO.",
                ".ODMMMMMMMMMMDO.",
                ".ODDBBAAAABBDDO.",
                ".OODDDDDDDDDDOO.",
                "...OOOOOOOOOO...",
                "....O.AP.AO.....",
                "....OOOOOOO.....",
                "................",
                "................"
            ]
        case .happy:
            return [
                "...W........W...",
                ".....OOOOOO.....",
                "...OOAWWWWAOO...",
                "..OAMMWWWWMMMAO.",
                ".OAMMM.AA.MMMAO.",
                ".OMM.A.MM.A.MMO.",
                ".OMMA.AMMA.AMMO.",
                ".OMRMM.WW.MMRMO.",
                ".ODMMMMMMMMMMDO.",
                "..ODDBBBBBBDDO..",
                "...OODDDDDDOO...",
                ".....OOOOOO.....",
                "................",
                "................",
                "................",
                "................"
            ]
        case .alert:
            return [
                "......WWW.......",
                ".....OOAOO......",
                "...OOAMMMMAOO...",
                "..OAWMMMMMMWAO..",
                ".OAMMMWWWWMMMAO.",
                ".OMMWE.MM.WEMMO.",
                ".OMMWE.MM.WEMMO.",
                ".OMMEE.MM.EEMMO.",
                ".OMRMM.WW.MMRMO.",
                ".ODMMMMMMMMMMDO.",
                ".ODDBBBBBBBBDDO.",
                "..OODDDDDDDDOO..",
                "....OOOOOOOO....",
                "................",
                "................",
                "................"
            ]
        }
    }

    // MARK: - 3. 终端幽灵 (Cyber Ghost, 16x16)

    private static func ghostGrid(_ pose: PetPose) -> [String] {
        switch pose {
        case .idle0, .walk0:
            return [
                ".....OOOOOO.....",
                "...OOMMMMMMOO...",
                "..OMMBBBBBBBMO..",
                ".OMBBBBBBBBBBMO.",
                ".OMBBWBBBBWBBMO.",
                ".OMBWEEBBEEWBMO.",
                ".OMBBEEBBEEBBMO.",
                ".OMBRBBBBBBBRMO.",
                ".OMBBBBABBBBBMO.",
                ".ODMMBBPPBBMMOD.",
                ".ODMMBBBBBBMMOD.",
                ".ODMMMBBBBMMMOD.",
                ".ODMM.OMMO.MMOD.",
                "..OO..O..O..OO..",
                "......A..P......",
                "................"
            ]
        case .idle1, .walk1:
            return [
                "................",
                ".....OOOOOO.....",
                "...OOMMMMMMOO...",
                "..OMMBBBBBBBMO..",
                ".OMBBBBBBBBBBMO.",
                ".OMBBWBBBBWBBMO.",
                ".OMBWEEBBEEWBMO.",
                ".OMBBEEBBEEBBMO.",
                ".OMBRBBBBBBBRMO.",
                ".OMBBBBPBBBBBMO.",
                ".ODMMBBAABBMMOD.",
                ".ODMMBBBBBBMMOD.",
                ".ODMMMBBBBMMMOD.",
                "..O.OMMO.OMM.O..",
                "....P..A...P....",
                "................"
            ]
        case .blink:
            return [
                ".....OOOOOO.....",
                "...OOMMMMMMOO...",
                "..OMMBBBBBBBMO..",
                ".OMBBBBBBBBBBMO.",
                ".OMBBBBBBBBBBMO.",
                ".OMBBAABBAABBMO.",
                ".OMBRBBBBBBBRMO.",
                ".OMBBBBABBBBBMO.",
                ".ODMMBBPPBBMMOD.",
                ".ODMMBBBBBBMMOD.",
                ".ODMMMBBBBMMMOD.",
                ".ODMM.OMMO.MMOD.",
                "..OO..O..O..OO..",
                "......A..P......",
                "................",
                "................"
            ]
        case .sleep0, .sleep1:
            return [
                "................",
                "................",
                ".....OOOOOO.....",
                "...OOMMMMMMOO...",
                "..OMMBBBBBBBMO..",
                ".OMBBBBBBBBBBMO.",
                ".OMBBAABBAABBMO.",
                ".OMBRBBBBBBBRMO.",
                ".OMBBBBBBBBBBMO.",
                ".ODMMBBBBBBMMOD.",
                ".ODMMMBBBBMMMOD.",
                "..OOMMMMMMMMOO..",
                "....OO.OO.OO....",
                "................",
                "................",
                "................"
            ]
        case .work0, .work1:
            return [
                ".....W.A.P......",
                ".....OOOOOO.....",
                "...OOMMMMMMOO...",
                "..OMMBBBBBBBMO..",
                ".OMBWEEBBEEWBMO.",
                ".OMBBEEBBEEBBMO.",
                ".OMBRBBBBBBBRMO.",
                "OAMBBBBABBBBBMAO",
                "OODMMBBPPBBMMODO",
                "..ODMMBBBBBBMMOD",
                "..ODMMMBBBBMMMOD",
                "..O.OMMO.OMM.O..",
                "....O.AA.PO.....",
                "....OOOOOOO.....",
                "................",
                "................"
            ]
        case .happy:
            return [
                "..W..........W..",
                ".....OOOOOO.....",
                "...OOMMMMMMOO...",
                "..OMMBBBBBBBMO..",
                ".OMBA.ABBA.ABMO.",
                ".OMBRBBBBBBBRMO.",
                "OAMBBBBWWBBBBMAO",
                "OODMMBBPPBBMMODO",
                "..ODMMBBBBBBMMOD",
                "..ODMMMBBBBMMMOD",
                "..ODMM.OMMO.MMOD",
                "...OO..A..P..OO.",
                "................",
                "................",
                "................",
                "................"
            ]
        case .alert:
            return [
                "......WWW.......",
                ".....OOAOO......",
                "...OOMMMMMMOO...",
                "..OMMBBBBBBBMO..",
                ".OMBWEEBBEEWBMO.",
                ".OMBWEEBBEEWBMO.",
                ".OMBRBBWWBBBRMO.",
                ".OMBBBBABBBBBMO.",
                ".ODMMBBPPBBMMOD.",
                ".ODMMBBBBBBMMOD.",
                ".ODMMMBBBBMMMOD.",
                ".ODMM.OMMO.MMOD.",
                "..OO..O..O..OO..",
                "................",
                "................",
                "................"
            ]
        }
    }

    // MARK: - 4. 黑曜星狐 (Void Fox, 16x16)

    private static func foxGrid(_ pose: PetPose) -> [String] {
        switch pose {
        case .idle0:
            return [
                ".OO..........OO.",
                ".OAO........OAO.",
                ".OMAO..OO..OAMO.",
                ".OMMOOOOOOOOOMO.",
                ".ODMMMMMMMMMMDO.",
                ".ODWE.MMMM.WEDO.",
                ".ODEE.MMMM.EEDO.",
                ".ODBRMMWWMMRBDO.",
                "..OOBBMMMMBBOO.W",
                "...ODMBBBBMDO.AW",
                "...ODMBBBBMDO.PA",
                "...ODMMMMMMDOOP.",
                "...ODDDMMDDDOP..",
                "...OOBO..OBOO...",
                "....OO....OO....",
                "................"
            ]
        case .idle1:
            return [
                "................",
                ".OO..........OO.",
                ".OAO........OAO.",
                ".OMAO..OO..OAMO.",
                ".OMMOOOOOOOOOMO.",
                ".ODMMMMMMMMMMDO.",
                ".ODWE.MMMM.WEDO.",
                ".ODEE.MMMM.EEDO.",
                ".ODBRMMWWMMRBDO.",
                "..OOBBMMMMBBOO.A",
                "...ODMBBBBMDO.PW",
                "...ODMBBBBMDOPA.",
                "...ODMMMMMMDOO..",
                "...ODDDMMDDDO...",
                "...OOBO..OBOO...",
                "....OO....OO...."
            ]
        case .blink:
            return [
                ".OO..........OO.",
                ".OAO........OAO.",
                ".OMAO..OO..OAMO.",
                ".OMMOOOOOOOOOMO.",
                ".ODMMMMMMMMMMDO.",
                ".ODMMMMMMMMMMDO.",
                ".ODAA.MMMM.AADO.",
                ".ODBRMMWWMMRBDO.",
                "..OOBBMMMMBBOO.W",
                "...ODMBBBBMDO.AW",
                "...ODMBBBBMDO.PA",
                "...ODMMMMMMDOOP.",
                "...ODDDMMDDDOP..",
                "...OOBO..OBOO...",
                "....OO....OO....",
                "................"
            ]
        case .walk0, .walk1:
            return [
                ".OO..........OO.",
                ".OAO........OAO.",
                ".OMAO..OO..OAMO.",
                ".OMMOOOOOOOOOMO.",
                ".ODMMMMMMMMMMDO.",
                ".ODWE.MMMM.WEDO.",
                ".ODEE.MMMM.EEDO.",
                ".ODBRMMWWMMRBDO.",
                "..OOBBMMMMBBOO.W",
                "...ODMBBBBMDO.AW",
                "...ODMBBBBMDO.PA",
                "...ODMMMMMMDOOP.",
                "..OOBO....ODDO..",
                "..OO.......OBO..",
                "...........OO...",
                "................"
            ]
        case .sleep0, .sleep1:
            return [
                "................",
                "................",
                "................",
                "................",
                "................",
                ".OO........OO...",
                ".OAO..OO..OAO...",
                ".OMOOOOOOOOMOO..",
                ".ODMMMMMMMMMMDO.",
                ".ODAA.MMM.AAMDO.",
                ".ODBRMMWWMMRBDOA",
                ".ODMMMBBBBMMMDPA",
                ".ODDDDDDDDDDDOW.",
                "..OOOOOOOOOOOO..",
                "................",
                "................"
            ]
        case .work0, .work1:
            return [
                ".OO...A..W...OO.",
                ".OAO........OAO.",
                ".OMAO..OO..OAMO.",
                ".OMMOOOOOOOOOMO.",
                ".ODWE.MMMM.WEDO.",
                ".ODEE.MMMM.EEDO.",
                ".ODBRMMWWMMRBDO.",
                "..OOBBMMMMBBOO.A",
                ".OOBDMBBBBMD.OPA",
                ".OO.DMBBBBMDO.W.",
                "....ODMMMMDO....",
                "....O.AA.PO.....",
                "....OOOOOOO.....",
                "................",
                "................",
                "................"
            ]
        case .happy:
            return [
                ".OO...W..W...OO.",
                ".OAO........OAO.",
                ".OMAO..OO..OAMO.",
                ".OMMOOOOOOOOOMO.",
                ".OD.A.MMMM.A.DO.",
                ".ODA.AMMMMA.ADO.",
                ".ODBRMMWWMMRBDO.",
                ".OOBDMBBBBMD.OAW",
                ".OO.DMBBBBMDO.PA",
                "....ODMMMMDOOP..",
                "...OOBO..OBOO...",
                "...OO......OO...",
                "................",
                "................",
                "................",
                "................"
            ]
        case .alert:
            return [
                ".OO...WWW....OO.",
                ".OAO..OAO...OAO.",
                ".OMAO..OO..OAMO.",
                ".OMMOOOOOOOOOMO.",
                ".ODWE.MMMM.WEDO.",
                ".ODWE.MMMM.WEDO.",
                ".ODEE.MMMM.EEDO.",
                ".ODBRMMWWMMRBDO.",
                "..OOBBMMMMBBOO.W",
                "...ODMBBBBMDO.AW",
                "...ODMBBBBMDO.PA",
                "...ODMMMMMMDOOP.",
                "...OOBO..OBOO...",
                "....OO....OO....",
                "................",
                "................"
            ]
        }
    }
}
