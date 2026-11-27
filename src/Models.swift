import Cocoa

enum CompanionMood: String, Codable, CaseIterable {
    case idle
    case thinking
    case coding
    case running
    case reading
    case waiting
    case error
    case done

    var displayName: String {
        switch self {
        case .idle:     return "休眠待命"
        case .thinking: return "深度思考中"
        case .coding:   return "编写代码中"
        case .running:  return "执行命令中"
        case .reading:  return "检索阅读中"
        case .waiting:  return "等待你的确认"
        case .error:    return "工具执行异常"
        case .done:     return "任务已完成"
        }
    }

    var accentColor: NSColor {
        switch self {
        case .idle:     return NSColor(calibratedRed: 0.36, green: 0.78, blue: 0.99, alpha: 1.0)
        case .thinking: return NSColor(calibratedRed: 0.66, green: 0.35, blue: 0.98, alpha: 1.0)
        case .coding:   return NSColor(calibratedRed: 0.25, green: 0.86, blue: 0.98, alpha: 1.0)
        case .running:  return NSColor(calibratedRed: 0.45, green: 0.62, blue: 1.00, alpha: 1.0)
        case .reading:  return NSColor(calibratedRed: 0.35, green: 0.85, blue: 0.82, alpha: 1.0)
        case .waiting:  return NSColor(calibratedRed: 0.99, green: 0.75, blue: 0.16, alpha: 1.0)
        case .error:    return NSColor(calibratedRed: 0.98, green: 0.32, blue: 0.48, alpha: 1.0)
        case .done:     return NSColor(calibratedRed: 0.22, green: 0.90, blue: 0.62, alpha: 1.0)
        }
    }

    var secondaryColor: NSColor {
        switch self {
        case .idle:     return NSColor(calibratedRed: 0.45, green: 0.32, blue: 0.95, alpha: 1.0)
        case .thinking: return NSColor(calibratedRed: 0.32, green: 0.78, blue: 0.99, alpha: 1.0)
        case .coding:   return NSColor(calibratedRed: 0.68, green: 0.36, blue: 0.99, alpha: 1.0)
        case .running:  return NSColor(calibratedRed: 0.78, green: 0.32, blue: 0.98, alpha: 1.0)
        case .reading:  return NSColor(calibratedRed: 0.36, green: 0.56, blue: 0.98, alpha: 1.0)
        case .waiting:  return NSColor(calibratedRed: 0.98, green: 0.46, blue: 0.22, alpha: 1.0)
        case .error:    return NSColor(calibratedRed: 0.72, green: 0.18, blue: 0.62, alpha: 1.0)
        case .done:     return NSColor(calibratedRed: 0.35, green: 0.78, blue: 0.99, alpha: 1.0)
        }
    }
}

enum PetSpecies: String, Codable, CaseIterable {
    case obsidianCat
    case prismSlime
    case cyberGhost
    case voidFox

    var displayName: String {
        switch self {
        case .obsidianCat: return "星曜猫"
        case .prismSlime:  return "棱镜史莱姆"
        case .cyberGhost:  return "终端幽灵"
        case .voidFox:     return "黑曜星狐"
        }
    }

    func next() -> PetSpecies {
        let all = Self.allCases
        let idx = all.firstIndex(of: self) ?? 0
        return all[(idx + 1) % all.count]
    }
}

struct TrackedSessionInfo: Equatable {
    var sessionId: String
    var pid: Int32
    var name: String
    var cwd: String
    var status: String   // "busy" / "idle"
    var updatedAt: Int64
    var ttyDev: Int32
}

struct GhosttyFocusedTerminal: Equatable {
    var terminalID: String = ""
    var pid: Int32 = 0
    var ttyPath: String = ""
    var ttyDev: Int32 = 0
    var title: String = ""
}

struct TelemetrySnapshot {
    /// 当前 Ghostty 聚焦标签页是否正在运行 Claude Code 会话
    var hasActiveSession: Bool = false
    var automationBlocked: Bool = false

    var sessionId: String = ""
    var sessionName: String = ""
    var mood: CompanionMood = .idle
    var moodChangedAt: TimeInterval = Date().timeIntervalSince1970
    var lastEventAt: TimeInterval = 0
    var activeTool: String = ""
    var activeSubagents: Int = 0
    var statusDetail: String = ""

    // 按当前会话独立隔离的上下文与用量遥测
    var modelName: String = "Claude Code"
    var effortLevel: String = ""
    var contextPercent: Double = 0.0
    var contextTokens: Int = 0
    var contextWindowSize: Int = 1_000_000
    var cacheHitRatio: Double? = nil
    var fiveHourPercent: Double? = nil
    var sevenDayPercent: Double? = nil
    var hasLiveTelemetry: Bool = false
    var isDemoMode: Bool = false
}

struct AppPreferences: Codable {
    var species: PetSpecies = .obsidianCat
    var auraEnabled: Bool = true
    var auraIntensity: Double = 0.78
    var showVial: Bool = true
    var showPlant: Bool = true
    var onlyInClaudeSession: Bool = true
    /// 布局版本：用于从旧版右下角坐标平滑迁移到输入框顶线（102pt）
    var layoutVersion: Int = 2
    /// 默认停靠在 Claude Code 输入框顶线上方右侧（实测单行输入框顶线距底边 ~103pt）
    var dockOffsetRight: Double = 28.0
    var dockOffsetBottom: Double = 102.0
    var scale: Double = 1.0

    static var configURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/ghostty-prism/config.json")
    }

    static func load() -> AppPreferences {
        guard let data = try? Data(contentsOf: configURL),
              var prefs = try? JSONDecoder().decode(AppPreferences.self, from: data) else {
            return AppPreferences()
        }
        // 从 v1（右下角底栏）升级到 v2（输入框顶线栖息）时自动更新默认停靠位
        if prefs.layoutVersion < 2 {
            prefs.layoutVersion = 2
            prefs.dockOffsetRight = 28.0
            prefs.dockOffsetBottom = 102.0
            prefs.onlyInClaudeSession = true
            prefs.showPlant = true
            prefs.save()
        }
        return prefs
    }

    func save() {
        let dir = Self.configURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(self) {
            try? data.write(to: Self.configURL, options: .atomic)
        }
    }
}
