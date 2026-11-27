import Cocoa
import Foundation
import Darwin

private struct PerSessionState {
    var sessionId: String
    var sessionName: String = ""
    var mood: CompanionMood = .idle
    var moodChangedAt: TimeInterval = Date().timeIntervalSince1970
    var lastEventAt: TimeInterval = 0
    var lastHookAt: TimeInterval = 0
    var activeTool: String = ""
    var statusDetail: String = ""
    var activeSubagentIDs = Set<String>()
    var activeSubagentsCount: Int = 0
    var lastKnownProcStatus: String = "idle"

    // 独立上下文遥测（不与其他会话串台）
    var modelName: String = "Claude Code"
    var effortLevel: String = ""
    var contextPercent: Double = 0.0
    var contextTokens: Int = 0
    var contextWindowSize: Int = 1_000_000
    var cacheHitRatio: Double? = nil
    var fiveHourPercent: Double? = nil
    var sevenDayPercent: Double? = nil
    var hasLiveTelemetry: Bool = false

    var transcriptPath: String = ""
    var lastTranscriptSize: UInt64 = 0
    var lastTranscriptMtime: Date? = nil
}

final class TelemetryMonitor {
    var onUpdate: ((TelemetrySnapshot) -> Void)?

    private(set) var snapshot = TelemetrySnapshot()
    private(set) var liveSessions: [TrackedSessionInfo] = []
    private(set) var focusedTerminal = GhosttyFocusedTerminal()
    var onlyInClaudeSession: Bool = true
    var ghosttyWindowVisible: Bool = false

    private var statesBySession: [String: PerSessionState] = [:]
    private var sockFD: Int32 = -1
    private var readSource: DispatchSourceRead?
    private var pollTimer: Timer?
    private var demoTimer: Timer?
    private var lastEventFileMtime: Date?
    private var lastHeartbeatMtime: Date?

    // 编译缓存一份 NSAppleScript，进程内极速查询 Ghostty 当前聚焦 Tab（零子进程 fork）
    private var ghosttyScript: NSAppleScript?
    private var automationBlocked: Bool = false
    private var lastScriptQueryAt: TimeInterval = 0

    private let sockPath = "/tmp/ghostty-prism-\(getuid()).sock"
    private let homeDir = FileManager.default.homeDirectoryForCurrentUser.path

    func start() {
        setupAppleScript()
        setupUnixSocket()
        refreshAll(force: true)

        // 0.45s 轻轮询：切换 Ghostty Tab 时不到半秒即精准切换/隐显
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(pollTimer!, forMode: .common)
    }

    func stop() {
        pollTimer?.invalidate()
        demoTimer?.invalidate()
        readSource?.cancel()
        readSource = nil
        if sockFD >= 0 {
            var fdStat = stat()
            var pathStat = stat()
            let ownsSocketPath = (fstat(sockFD, &fdStat) == 0)
                && (lstat(sockPath, &pathStat) == 0)
                && (fdStat.st_dev == pathStat.st_dev)
                && (fdStat.st_ino == pathStat.st_ino)
            close(sockFD)
            sockFD = -1
            if ownsSocketPath {
                unlink(sockPath)
            }
        }
    }

    func triggerImmediateRefresh() {
        lastScriptQueryAt = 0
        refreshAll(force: false)
    }

    func startDemoShowcase() {
        demoTimer?.invalidate()
        let stages: [(CompanionMood, String, Int, Double)] = [
            (.thinking, "分析需求与代码结构", 0, 28),
            (.reading,  "Read · AppMain.swift", 0, 34),
            (.coding,   "Edit · PetSprites.swift", 1, 46),
            (.running,  "Bash · swiftc build", 2, 62),
            (.waiting,  "等待确认发布操作", 0, 74),
            (.error,    "Bash · exit code 1", 0, 82),
            (.done,     "全部检查通过", 0, 91),
            (.idle,     "", 0, 37)
        ]

        var idx = 0
        snapshot.isDemoMode = true
        snapshot.hasActiveSession = true

        func applyStage() {
            let (mood, detail, subs, pct) = stages[idx]
            let now = Date().timeIntervalSince1970
            snapshot.hasActiveSession = true
            snapshot.mood = mood
            snapshot.moodChangedAt = now
            snapshot.lastEventAt = now
            snapshot.activeTool = detail
            snapshot.statusDetail = detail
            snapshot.activeSubagents = subs
            snapshot.contextPercent = pct
            snapshot.contextTokens = Int(pct * 10_000)
            snapshot.hasLiveTelemetry = true
            onUpdate?(snapshot)
            idx += 1
            if idx >= stages.count {
                demoTimer?.invalidate()
                demoTimer = nil
                snapshot.isDemoMode = false
                refreshAll(force: true)
            }
        }

        applyStage()
        demoTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { _ in
            applyStage()
        }
        RunLoop.main.add(demoTimer!, forMode: .common)
    }

    // MARK: - Ghostty 原生 AppleScript 探测当前聚焦 Tab (TTY & PID)

    private func setupAppleScript() {
        let src = """
        tell application "Ghostty"
            if (count of windows) is 0 then return ""
            set w to front window
            set tb to selected tab of w
            set tm to focused terminal of tb
            return (id of tm) & "\t" & (pid of tm) & "\t" & (tty of tm) & "\t" & (name of tm)
        end tell
        """
        let script = NSAppleScript(source: src)
        var err: NSDictionary?
        script?.compileAndReturnError(&err)
        ghosttyScript = script
    }

    private func queryGhosttyFocusedTerminal() -> GhosttyFocusedTerminal? {
        guard !automationBlocked else { return nil }
        // 确认 Ghostty 正在运行，避免 AppleScript 意外拉起已关闭的 Ghostty
        let ghosttyRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.mitchellh.ghostty").isEmpty
        guard ghosttyRunning, let script = ghosttyScript else { return nil }

        var err: NSDictionary?
        let desc = script.executeAndReturnError(&err)
        if let err = err {
            if let code = err[NSAppleScript.errorNumber] as? Int, code == -1743 {
                // 用户在系统弹窗中拒绝了 Automation 授权，不重复骚扰
                automationBlocked = true
            }
            return nil
        }

        guard let raw = desc.stringValue, !raw.isEmpty else { return nil }
        let parts = raw.components(separatedBy: "\t")
        guard parts.count >= 3 else { return nil }

        let tid = parts[0]
        let pid = Int32(parts[1]) ?? 0
        let tty = parts[2]
        let title = parts.count >= 4 ? parts[3] : ""
        let dev = ttyDeviceNumber(path: tty)
        return GhosttyFocusedTerminal(terminalID: tid, pid: pid, ttyPath: tty, ttyDev: dev, title: title)
    }

    private func ttyDeviceNumber(path: String) -> Int32 {
        guard !path.isEmpty else { return 0 }
        var st = stat()
        guard stat(path, &st) == 0 else { return 0 }
        return Int32(st.st_rdev)
    }

    private func controllingTTYDevice(for pid: Int32) -> Int32 {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        let res = sysctl(&mib, u_int(mib.count), &info, &size, nil, 0)
        guard res == 0, size > 0 else { return 0 }
        return Int32(info.kp_eproc.e_tdev)
    }

    // MARK: - Unix Datagram Listener

    private func setupUnixSocket() {
        unlink(sockPath)
        let fd = socket(AF_UNIX, SOCK_DGRAM, 0)
        guard fd >= 0 else { return }

        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = sockPath.utf8CString
        let maxPathLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxPathLen else {
            close(fd)
            return
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxPathLen) { cPtr in
                for i in 0..<pathBytes.count {
                    cPtr[i] = pathBytes[i]
                }
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let res = withUnsafePointer(to: &addr) { addrPtr in
            addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockAddrPtr in
                bind(fd, sockAddrPtr, addrLen)
            }
        }
        guard res == 0 else {
            close(fd)
            return
        }

        sockFD = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in
            self?.drainSocket()
        }
        source.resume()
        readSource = source
    }

    private func drainSocket() {
        guard sockFD >= 0 else { return }
        var buf = [UInt8](repeating: 0, count: 16_384)
        while true {
            let n = recv(sockFD, &buf, buf.count, 0)
            if n <= 0 { break }
            let data = Data(buf[0..<n])
            handleEventJSON(data)
        }
    }

    // MARK: - Periodic Reconciliation

    private func tick() {
        if snapshot.isDemoMode { return }
        // Ghostty 不在当前屏幕可见时跳过无意义查询，极低能耗
        if !ghosttyWindowVisible && !snapshot.hasActiveSession {
            return
        }
        refreshAll(force: false)
    }

    private func refreshAll(force: Bool) {
        readEventFileIfChanged()
        readHeartbeatIfNeeded(force: force)

        let sessions = scanLiveSessions()
        liveSessions = sessions

        // 1. 查询当前 Ghostty 聚焦 Tab 的 TTY / PID
        let now = Date().timeIntervalSince1970
        if force || (now - lastScriptQueryAt) >= 0.40 {
            lastScriptQueryAt = now
            if let ft = queryGhosttyFocusedTerminal() {
                focusedTerminal = ft
            } else {
                focusedTerminal = GhosttyFocusedTerminal()
            }
        }

        // 2. 精确匹配「当前这个 Tab」对应的唯一 Claude Code 会话
        let matchedSession: TrackedSessionInfo?
        if !automationBlocked && (!focusedTerminal.ttyPath.isEmpty || focusedTerminal.pid > 0) {
            // 优先匹配 TTY 设备号（即使 claude 正在执行子进程命令也 100% 稳固匹配）
            // 次选匹配直接 PID
            matchedSession = sessions.first(where: { s in
                (focusedTerminal.ttyDev != 0 && s.ttyDev == focusedTerminal.ttyDev)
                || (focusedTerminal.pid > 0 && s.pid == focusedTerminal.pid)
            })
        } else if automationBlocked {
            // 仅当用户明确拒绝了 AppleScript 授权时，降级回匹配 heartbeat / 活跃会话
            matchedSession = sessions.first(where: { $0.sessionId == snapshot.sessionId }) ?? sessions.first
        } else {
            matchedSession = nil
        }

        // 3. 若当前聚焦 Tab 没有跑 Claude Code 会话
        guard let active = matchedSession else {
            var next = TelemetrySnapshot()
            next.hasActiveSession = false
            next.automationBlocked = automationBlocked
            next.isDemoMode = false
            snapshot = next
            onUpdate?(snapshot)
            return
        }

        // 4. 仅同步并展示当前这一个会话的状态与上下文（与其他 Tab 100% 隔离）
        reconcileSingleSession(active, force: force)
        publishSnapshot(for: active.sessionId)
    }

    private func reconcileSingleSession(_ session: TrackedSessionInfo, force: Bool) {
        let sid = session.sessionId
        var st = statesBySession[sid] ?? PerSessionState(sessionId: sid)
        let dirName = session.cwd.isEmpty ? session.name : URL(fileURLWithPath: session.cwd).lastPathComponent
        if !dirName.isEmpty { st.sessionName = dirName }

        let now = Date().timeIntervalSince1970
        let prevProcStatus = st.lastKnownProcStatus
        st.lastKnownProcStatus = session.status
        let hasFreshHook = (now - st.lastHookAt) < 5.5

        // 从 busy -> idle 的瞬间：老会话无 Hook 时也触发完工欢呼光潮
        if prevProcStatus == "busy" && session.status == "idle" && !hasFreshHook {
            st.activeSubagentIDs.removeAll()
            st.activeSubagentsCount = 0
            st.mood = .done
            st.moodChangedAt = now
            st.lastEventAt = now
            st.activeTool = ""
            st.statusDetail = "本轮任务已完成"
        } else if session.status == "idle" {
            if !hasFreshHook && st.mood != .idle && st.mood != .done {
                st.activeSubagentIDs.removeAll()
                st.activeSubagentsCount = 0
                st.mood = .idle
                st.moodChangedAt = now
                st.activeTool = ""
                st.statusDetail = ""
            }
        } else {
            // session.status == "busy"
            st.lastEventAt = now
            if !hasFreshHook {
                if let inferred = inferLiveMoodFromTranscript(session: session, state: &st, force: force) {
                    if st.mood != inferred.mood {
                        st.mood = inferred.mood
                        st.moodChangedAt = now
                    }
                    st.activeTool = inferred.tool
                    st.statusDetail = inferred.detail
                } else if st.mood == .idle || st.mood == .done {
                    st.mood = .thinking
                    st.moodChangedAt = now
                    st.statusDetail = "正在处理任务"
                }
            }
        }

        // 定时状态衰减（done 欢呼 4.2s 后回 idle，error 3.5s 后过渡）
        if st.mood == .done && (now - st.moodChangedAt) > 4.2 {
            st.mood = .idle
            st.moodChangedAt = now
            st.activeTool = ""
            st.statusDetail = ""
        } else if st.mood == .error && (now - st.moodChangedAt) > 3.5 {
            st.mood = (session.status == "busy") ? .thinking : .idle
            st.moodChangedAt = now
        }

        // 若该会话还没有独立的 claude-hud heartbeat 数据，从其专属 transcript.jsonl 独立读取上下文占比
        if !st.hasLiveTelemetry || force {
            updateContextFromTranscriptIfNeeded(session: session, state: &st)
        }

        statesBySession[sid] = st
    }

    private func publishSnapshot(for sessionId: String) {
        guard let st = statesBySession[sessionId] else { return }
        var next = TelemetrySnapshot()
        next.hasActiveSession = true
        next.automationBlocked = automationBlocked
        next.sessionId = st.sessionId
        next.sessionName = st.sessionName
        next.mood = st.mood
        next.moodChangedAt = st.moodChangedAt
        next.lastEventAt = st.lastEventAt
        next.activeTool = st.activeTool
        next.activeSubagents = st.activeSubagentsCount
        next.statusDetail = st.statusDetail
        next.modelName = st.modelName
        next.effortLevel = st.effortLevel
        next.contextPercent = st.contextPercent
        next.contextTokens = st.contextTokens
        next.contextWindowSize = st.contextWindowSize
        next.cacheHitRatio = st.cacheHitRatio
        next.fiveHourPercent = st.fiveHourPercent
        next.sevenDayPercent = st.sevenDayPercent
        next.hasLiveTelemetry = st.hasLiveTelemetry
        next.isDemoMode = false

        snapshot = next
        onUpdate?(snapshot)
    }

    // MARK: - Hook Event Processing (Per-Session Isolated)

    private func readEventFileIfChanged() {
        let path = "\(homeDir)/.config/ghostty-prism/event.json"
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let mtime = attrs[.modificationDate] as? Date else {
            return
        }
        if let prev = lastEventFileMtime, prev >= mtime { return }
        lastEventFileMtime = mtime
        if Date().timeIntervalSince(mtime) > 15 { return }
        if let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
            handleEventJSON(data)
        }
    }

    private func handleEventJSON(_ data: Data) {
        guard !snapshot.isDemoMode,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = obj["event"] as? String else {
            return
        }

        let sid = (obj["session_id"] as? String) ?? ""
        guard !sid.isEmpty else { return }

        let now = Date().timeIntervalSince1970
        let toolName = (obj["tool_name"] as? String) ?? ""
        let message = (obj["message"] as? String) ?? ""
        let agentId = (obj["agent_id"] as? String) ?? ""

        var st = statesBySession[sid] ?? PerSessionState(sessionId: sid)
        if let cwd = obj["cwd"] as? String, !cwd.isEmpty {
            st.sessionName = URL(fileURLWithPath: cwd).lastPathComponent
        }
        st.lastEventAt = now
        st.lastHookAt = now

        func setMood(_ mood: CompanionMood, tool: String, detail: String) {
            if st.mood != mood {
                st.mood = mood
                st.moodChangedAt = now
            }
            st.activeTool = tool
            st.statusDetail = detail
        }

        switch event {
        case "UserPromptSubmit":
            setMood(.thinking, tool: "", detail: "正在构思方案")
        case "PreToolUse":
            let mood = classifyTool(toolName)
            let detail = toolName == "AskUserQuestion" ? "等待你的回答" : (toolName.isEmpty ? "调用工具" : "使用 \(toolName)")
            setMood(mood, tool: toolName, detail: detail)
        case "PostToolUse":
            setMood(.thinking, tool: toolName, detail: toolName.isEmpty ? "处理结果中" : "\(toolName) 完成，继续推理")
        case "PostToolUseFailure":
            let isInterrupt = (obj["is_interrupt"] as? Bool) ?? false
            if isInterrupt {
                setMood(.idle, tool: "", detail: "已中断")
            } else {
                setMood(.error, tool: toolName, detail: toolName.isEmpty ? "工具执行失败" : "\(toolName) 异常")
            }
        case "SubagentStart":
            if !agentId.isEmpty {
                st.activeSubagentIDs.insert(agentId)
                st.activeSubagentsCount = st.activeSubagentIDs.count
            } else {
                st.activeSubagentsCount += 1
            }
            if st.mood == .idle {
                setMood(.thinking, tool: "Subagent", detail: "子任务并行处理中")
            }
        case "SubagentStop":
            if !agentId.isEmpty {
                st.activeSubagentIDs.remove(agentId)
                st.activeSubagentsCount = st.activeSubagentIDs.count
            } else {
                st.activeSubagentsCount = max(0, st.activeSubagentsCount - 1)
            }
        case "Notification":
            setMood(.waiting, tool: "", detail: message.isEmpty ? "等待你的输入或确认" : message)
        case "Stop":
            st.activeSubagentIDs.removeAll()
            st.activeSubagentsCount = 0
            setMood(.done, tool: "", detail: "本轮任务已完成")
        case "SessionStart":
            if st.mood == .idle { st.statusDetail = "" }
        case "SessionEnd":
            st.activeSubagentIDs.removeAll()
            st.activeSubagentsCount = 0
            setMood(.idle, tool: "", detail: "")
        default:
            break
        }

        statesBySession[sid] = st

        // 仅当收到事件的会话正好是当前正在展示的会话时才立即刷新 UI（彻底隔离其他后台 Tab）
        if snapshot.hasActiveSession && snapshot.sessionId == sid {
            publishSnapshot(for: sid)
        }
    }

    private func classifyTool(_ tool: String) -> CompanionMood {
        let lower = tool.lowercased()
        if lower == "askuserquestion" || lower.contains("ask_question") {
            return .waiting
        }
        if lower.contains("bash") || lower.contains("shell") || lower.contains("exec") || lower.contains("run") {
            return .running
        }
        if lower.contains("edit") || lower.contains("write") || lower.contains("notebook") || lower.contains("patch") {
            return .coding
        }
        if lower.contains("read") || lower.contains("grep") || lower.contains("glob") || lower.contains("search") || lower.contains("fetch") || lower.contains("list") || lower.contains("get") {
            return .reading
        }
        if lower.contains("agent") || lower.contains("task") {
            return .thinking
        }
        return .coding
    }

    // MARK: - Passive claude-hud heartbeat.json reader (Routed Strictly by session_id)

    private func readHeartbeatIfNeeded(force: Bool) {
        let path = "\(homeDir)/.claude/plugins/claude-hud/heartbeat.json"
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let mtime = attrs[.modificationDate] as? Date else {
            return
        }
        if !force, let prev = lastHeartbeatMtime, prev >= mtime { return }
        lastHeartbeatMtime = mtime

        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let stdin = root["stdin"] as? [String: Any],
              let sid = stdin["session_id"] as? String,
              !sid.isEmpty else {
            return
        }

        var st = statesBySession[sid] ?? PerSessionState(sessionId: sid)
        if let tp = stdin["transcript_path"] as? String, !tp.isEmpty {
            st.transcriptPath = tp
        }
        if let cwd = stdin["cwd"] as? String, !cwd.isEmpty {
            st.sessionName = URL(fileURLWithPath: cwd).lastPathComponent
        }
        if let model = stdin["model"] as? [String: Any] {
            st.modelName = (model["display_name"] as? String)
                ?? (model["id"] as? String)
                ?? st.modelName
        }
        if let effort = stdin["effort"] as? [String: Any],
           let level = effort["level"] as? String {
            st.effortLevel = level
        }
        if let ctx = stdin["context_window"] as? [String: Any] {
            let size = (ctx["context_window_size"] as? Int) ?? 1_000_000
            st.contextWindowSize = max(1, size)
            var tokens = 0
            if let cur = ctx["current_usage"] as? [String: Any] {
                tokens = ((cur["input_tokens"] as? Int) ?? 0)
                    + ((cur["cache_creation_input_tokens"] as? Int) ?? 0)
                    + ((cur["cache_read_input_tokens"] as? Int) ?? 0)
            }
            if tokens == 0 {
                tokens = (ctx["total_input_tokens"] as? Int) ?? 0
            }
            st.contextTokens = tokens
            if let pct = ctx["used_percentage"] as? Double {
                st.contextPercent = min(100, max(0, pct))
            } else if let pctInt = ctx["used_percentage"] as? Int {
                st.contextPercent = min(100, max(0, Double(pctInt)))
            } else if size > 0 {
                st.contextPercent = min(100, max(0, Double(tokens) * 100.0 / Double(size)))
            }
        }
        if let pc = stdin["prompt_cache"] as? [String: Any],
           let ratio = pc["hit_ratio"] as? Double {
            st.cacheHitRatio = ratio
        }
        if let rl = stdin["rate_limits"] as? [String: Any] {
            if let fh = rl["five_hour"] as? [String: Any] {
                st.fiveHourPercent = (fh["used_percentage"] as? Double)
                    ?? (fh["used_percentage"] as? Int).map(Double.init)
            }
            if let sd = rl["seven_day"] as? [String: Any] {
                st.sevenDayPercent = (sd["used_percentage"] as? Double)
                    ?? (sd["used_percentage"] as? Int).map(Double.init)
            }
        }
        st.hasLiveTelemetry = true
        statesBySession[sid] = st
    }

    // MARK: - Live Sessions & Transcript Tail Helpers

    private func scanLiveSessions() -> [TrackedSessionInfo] {
        let dir = "\(homeDir)/.claude/sessions"
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return [] }
        var results: [TrackedSessionInfo] = []

        for f in files where f.hasSuffix(".json") {
            let full = "\(dir)/\(f)"
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: full)),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let pidInt = obj["pid"] as? Int,
                  let sid = obj["sessionId"] as? String else {
                continue
            }
            let pid = Int32(pidInt)
            if kill(pid, 0) != 0 { continue }

            let status = (obj["status"] as? String) ?? "idle"
            let cwd = (obj["cwd"] as? String) ?? ""
            let name = (obj["name"] as? String) ?? URL(fileURLWithPath: cwd).lastPathComponent
            let updatedAt = (obj["statusUpdatedAt"] as? Int64) ?? (obj["updatedAt"] as? Int64) ?? 0
            let ttyDev = controllingTTYDevice(for: pid)

            results.append(TrackedSessionInfo(
                sessionId: sid,
                pid: pid,
                name: name,
                cwd: cwd,
                status: status,
                updatedAt: updatedAt,
                ttyDev: ttyDev
            ))
        }
        return results
    }

    private func resolveTranscriptPath(for session: TrackedSessionInfo, state: inout PerSessionState) -> String? {
        if !state.transcriptPath.isEmpty && FileManager.default.fileExists(atPath: state.transcriptPath) {
            return state.transcriptPath
        }
        let encoded = session.cwd.replacingOccurrences(of: "/", with: "-")
        let direct = "\(homeDir)/.claude/projects/\(encoded)/\(session.sessionId).jsonl"
        if FileManager.default.fileExists(atPath: direct) {
            state.transcriptPath = direct
            return direct
        }
        return nil
    }

    private func inferLiveMoodFromTranscript(
        session: TrackedSessionInfo,
        state: inout PerSessionState,
        force: Bool
    ) -> (mood: CompanionMood, tool: String, detail: String)? {
        guard let path = resolveTranscriptPath(for: session, state: &state),
              let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attrs[.size] as? UInt64,
              let mtime = attrs[.modificationDate] as? Date else {
            return nil
        }

        if !force,
           size == state.lastTranscriptSize,
           state.lastTranscriptMtime == mtime,
           state.mood != .idle && state.mood != .done {
            return (state.mood, state.activeTool, state.statusDetail)
        }
        state.lastTranscriptSize = size
        state.lastTranscriptMtime = mtime

        let tailLines = readTailLines(atPath: path, maxBytes: 40_960)
        for line in tailLines.reversed() {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = obj["type"] as? String else {
                continue
            }
            if type == "api-request" {
                return (.thinking, "", "深度思考中")
            }
            if let msg = obj["message"] as? [String: Any] {
                if let content = msg["content"] as? [[String: Any]] {
                    for block in content.reversed() {
                        let bType = (block["type"] as? String) ?? ""
                        if bType == "tool_use" {
                            let name = (block["name"] as? String) ?? "Tool"
                            let mood = classifyTool(name)
                            let detail = name == "AskUserQuestion" ? "等待你的回答" : "执行 \(name)"
                            return (mood, name, detail)
                        }
                        if bType == "tool_result" {
                            let isErr = (block["is_error"] as? Bool) ?? false
                            return (.thinking, "", isErr ? "分析工具异常中" : "处理工具结果中")
                        }
                        if bType == "thinking" {
                            return (.thinking, "", "深度推理中")
                        }
                        if bType == "text" && type == "assistant" {
                            return (.thinking, "", "输出回复中")
                        }
                    }
                } else if type == "user" {
                    return (.thinking, "", "正在理解指令")
                }
            }
        }
        return (.thinking, "", "处理任务中")
    }

    private func updateContextFromTranscriptIfNeeded(session: TrackedSessionInfo, state: inout PerSessionState) {
        guard let path = resolveTranscriptPath(for: session, state: &state) else {
            // 全新空会话还没有 transcript 文件，明确显示 0% 而不串用其他会话数据
            state.contextTokens = 0
            state.contextPercent = 0
            state.hasLiveTelemetry = true
            return
        }
        let tailLines = readTailLines(atPath: path, maxBytes: 65_536)
        for line in tailLines.reversed() {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let msg = obj["message"] as? [String: Any],
                  let usage = msg["usage"] as? [String: Any] else {
                continue
            }
            let total = ((usage["input_tokens"] as? Int) ?? 0)
                + ((usage["cache_creation_input_tokens"] as? Int) ?? 0)
                + ((usage["cache_read_input_tokens"] as? Int) ?? 0)
            if total > 0 {
                state.contextTokens = total
                let winSize = state.contextWindowSize > 0 ? state.contextWindowSize : 1_000_000
                state.contextPercent = min(100, max(0, Double(total) * 100.0 / Double(winSize)))
                if let model = msg["model"] as? String {
                    state.modelName = friendlyModelName(model)
                }
                state.hasLiveTelemetry = true
            }
            return
        }
        state.contextTokens = 0
        state.contextPercent = 0
        state.hasLiveTelemetry = true
    }

    private func friendlyModelName(_ raw: String) -> String {
        if raw.contains("opus-5-5") { return "Opus 5.5" }
        if raw.contains("fable-5-2") { return "Fable 5.2" }
        if raw.contains("sonnet") { return "Sonnet" }
        if raw.contains("haiku") { return "Haiku" }
        return raw
    }

    private func readTailLines(atPath path: String, maxBytes: UInt64) -> [String] {
        guard let fh = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? fh.close() }
        let fileSize = (try? fh.seekToEnd()) ?? 0
        let offset = fileSize > maxBytes ? (fileSize - maxBytes) : 0
        try? fh.seek(toOffset: offset)
        let data = fh.readDataToEndOfFile()
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        if offset > 0 && !lines.isEmpty {
            lines.removeFirst()
        }
        return lines
    }
}
