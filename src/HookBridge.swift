import Foundation
import Darwin

// 极速轻量 Claude Code Hook 桥接器（<3ms 执行，零网络，永不阻塞，不输出 stdout）
// 用法: prism-hook <EventName>

@main
struct PrismHookBridge {
    static func main() {
        let args = CommandLine.arguments
        let eventName = args.count > 1 ? args[1] : "Unknown"

        // 非阻塞/有限读取 stdin（最多 64KB）
        let stdinData = readStdinCapped(maxBytes: 65_536)
        var parsed: [String: Any] = [:]
        if !stdinData.isEmpty,
           let obj = try? JSONSerialization.jsonObject(with: stdinData) as? [String: Any] {
            parsed = obj
        }

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        var payload: [String: Any] = [
            "event": eventName,
            "ts": nowMs
        ]

        if let sessionId = parsed["session_id"] as? String {
            payload["session_id"] = sessionId
        }
        if let cwd = parsed["cwd"] as? String {
            payload["cwd"] = cwd
        }
        if let toolName = parsed["tool_name"] as? String {
            payload["tool_name"] = toolName
        }
        if let notificationType = parsed["notification_type"] as? String {
            payload["notification_type"] = notificationType
        }
        if let message = parsed["message"] as? String {
            payload["message"] = String(message.prefix(120))
        }
        if let agentType = parsed["agent_type"] as? String {
            payload["agent_type"] = agentType
        }
        if let agentId = parsed["agent_id"] as? String {
            payload["agent_id"] = agentId
        }
        if let isInterrupt = parsed["is_interrupt"] as? Bool {
            payload["is_interrupt"] = isInterrupt
        }

        guard let outData = try? JSONSerialization.data(withJSONObject: payload, options: []) else {
            return
        }

        // 1. 通过本机 Unix Domain Datagram Socket 零延迟推送给正在运行的 Companion App
        sendDatagram(outData)

        // 2. 原子写入本地状态文件作为兜底持久化
        writeAtomicEventFile(outData)
    }

    private static func readStdinCapped(maxBytes: Int) -> Data {
        // 如果 stdin 是 tty 则直接返回，避免手动调用时阻塞
        if isatty(STDIN_FILENO) != 0 {
            return Data()
        }
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while data.count < maxBytes {
            let n = read(STDIN_FILENO, &buf, min(buf.count, maxBytes - data.count))
            if n <= 0 { break }
            data.append(buf, count: n)
        }
        return data
    }

    private static func sendDatagram(_ data: Data) {
        let sockPath = "/tmp/ghostty-prism-\(getuid()).sock"
        let fd = socket(AF_UNIX, SOCK_DGRAM, 0)
        guard fd >= 0 else { return }
        defer { close(fd) }

        // 非阻塞模式，绝不拖慢 Claude Code
        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = sockPath.utf8CString
        let maxPathLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxPathLen else { return }

        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxPathLen) { cPtr in
                for i in 0..<pathBytes.count {
                    cPtr[i] = pathBytes[i]
                }
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        _ = data.withUnsafeBytes { rawBuf in
            withUnsafePointer(to: &addr) { addrPtr in
                addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockAddrPtr in
                    sendto(fd, rawBuf.baseAddress, rawBuf.count, 0, sockAddrPtr, addrLen)
                }
            }
        }
    }

    private static func writeAtomicEventFile(_ data: Data) {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let dir = "\(home)/.config/ghostty-prism"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let tmpPath = "\(dir)/.event.tmp.\(getpid())"
        let finalPath = "\(dir)/event.json"
        if FileManager.default.createFile(atPath: tmpPath, contents: data, attributes: nil) {
            _ = rename(tmpPath, finalPath)
        }
    }
}
