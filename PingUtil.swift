import Foundation

/// Ping 结果（对应 com.ping.tool.PingUtil.Result）
struct PingResult {
    var host: String = ""
    var ip: String = ""
    var online: Bool = false
    var latencyMs: Double = 0
    var packetsSent: Int = 0
    var packetsLost: Int = 0
    var error: String = ""
    var rawOutput: String = ""

    var summary: String {
        if online {
            return String(format: "%@  通  延迟 %.1f ms  丢包 %d/%d",
                          host, latencyMs, packetsLost, packetsSent)
        }
        return String(format: "%@  不通  %@", host, error)
    }
}

/// TCP connect 方式探测（iOS 沙盒内可用，无需 root）
class PingUtil {

    static func resolve(_ host: String) -> String? {
        let h = host.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty else { return nil }
        let hostRef = CFHostCreateWithName(nil, h as CFString).takeRetainedValue()
        _ = CFHostStartInfoResolution(hostRef, .addresses, nil)
        var success: Boolean = false
        guard let addresses = CFHostGetAddressing(hostRef, &success)?.takeRetainedValue(),
              success else { return nil }
        for i in 0..<CFArrayGetCount(addresses) {
            let addr = CFArrayGetValueAtIndex(addresses, i)
            let data = UnsafeRawPointer(addr).load(as: sockaddr_in.self)
            var sin = data
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &sin.sin_addr, &buffer, socklen_t(buffer.count))
            let ip = String(cString: buffer)
            if ip != "0.0.0.0" { return ip }
        }
        return nil
    }

    /// 单次 TCP 连接探测，返回延迟（毫秒）与是否连通
    static func probe(host: String, port: UInt16 = 80, timeout: TimeInterval = 2.0) -> PingResult {
        var r = PingResult()
        r.host = host
        r.packetsSent = 1
        let resolved = resolve(host)
        r.ip = resolved ?? "(解析失败)"
        let target = resolved ?? host

        let startDate = Date()
        var read: Unmanaged<CFReadStream>?
        var write: Unmanaged<CFWriteStream>?
        CFStreamCreatePairWithSocketToHost(nil, target as CFString, UInt32(port), &read, &write)
        guard let ins = read?.takeRetainedValue(), let outs = write?.takeRetainedValue() else {
            r.error = "无法创建连接"; r.packetsLost = 1; return r
        }
        ins.schedule(in: .main, forMode: .common)
        outs.schedule(in: .main, forMode: .common)
        ins.open()
        outs.open()

        let deadline = Date().addingTimeInterval(timeout)
        var connected = false
        while Date() < deadline {
            if outs.streamStatus == .open && outs.hasSpaceAvailable {
                connected = true
                break
            }
            if outs.streamStatus == .error { break }
            Thread.sleep(forTimeInterval: 0.02)
        }
        let elapsed = Date().timeIntervalSince(startDate) * 1000
        r.latencyMs = elapsed
        if connected {
            r.online = true
            r.rawOutput = String(format: "connect %@:%d success, time=%.1fms", target, port, elapsed)
        } else {
            r.packetsLost = 1
            r.error = "连接超时或拒绝"
            r.rawOutput = String(format: "connect %@:%d failed", target)
        }
        ins.close(); outs.close()
        return r
    }

    /// 批量探测（顺序执行，避免并发过高）
    static func probeBatch(hosts: [String], port: UInt16, count: Int,
                           progress: ((Int, Int) -> Void)? = nil) -> [PingResult] {
        var results: [PingResult] = []
        for (idx, host) in hosts.enumerated() {
            var agg = PingResult()
            agg.host = host
            var latencies: [Double] = []
            for _ in 0..<max(1, count) {
                let one = probe(host: host, port: port)
                agg.ip = one.ip
                agg.packetsSent += 1
                if one.online {
                    latencies.append(one.latencyMs)
                    agg.rawOutput = one.rawOutput
                } else {
                    agg.packetsLost += 1
                    if agg.error.isEmpty { agg.error = one.error }
                }
            }
            if !latencies.isEmpty {
                agg.online = true
                agg.latencyMs = latencies.reduce(0, +) / Double(latencies.count)
            }
            results.append(agg)
            progress?(idx + 1, hosts.count)
        }
        return results
    }
}
