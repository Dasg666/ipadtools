import Foundation
import SystemConfiguration

/// 公共网络工具：地址解析、字节序、IP 校验
enum NetUtil {

    static func isValidHost(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return false }
        if t.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil { return true }
        return false
    }

    /// "192.168.1.1" -> [192,168,1,1]
    static func ipBytes(_ s: String) -> [UInt8] {
        let p = s.split(separator: ".").map { UInt8($0) ?? 0 }
        var out = [UInt8](repeating: 0, count: 4)
        for i in 0..<min(4, p.count) { out[i] = p[i] }
        return out
    }

    static func macBytes(_ s: String) -> [UInt8] {
        let cleaned = s.replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
        var out = [UInt8](repeating: 0, count: 6)
        var idx = 0
        var i = cleaned.startIndex
        while i < cleaned.endIndex && idx < 6 {
            let next = cleaned.index(i, offsetBy: 2, limitedBy: cleaned.endIndex) ?? cleaned.endIndex
            let hex = String(cleaned[i..<next])
            out[idx] = UInt8(hex, radix: 16) ?? 0
            idx += 1
            i = next
        }
        return out
    }

    static func macString(_ b: [UInt8], _ off: Int = 0) -> String {
        guard b.count >= off + 6 else { return "00:00:00:00:00:00" }
        return (0..<6).map { String(format: "%02x", b[off + $0]) }.joined(separator: ":")
    }

    static func ipString(_ b: [UInt8], _ off: Int = 0) -> String {
        guard b.count >= off + 4 else { return "0.0.0.0" }
        return (0..<4).map { String(b[off + $0]) }.joined(separator: ".")
    }

    static func u16(_ b: [UInt8], _ off: Int) -> UInt16 {
        guard b.count >= off + 2 else { return 0 }
        return UInt16(b[off]) | (UInt16(b[off + 1]) << 8)
    }

    static func u32(_ b: [UInt8], _ off: Int) -> UInt32 {
        guard b.count >= off + 4 else { return 0 }
        var v: UInt32 = 0
        for i in 0..<4 { v |= UInt32(b[off + i]) << UInt32(8 * i) }
        return v
    }

    static func put16(_ b: inout [UInt8], _ off: Int, _ v: UInt16) {
        guard b.count >= off + 2 else { return }
        b[off] = UInt8(v & 0xff)
        b[off + 1] = UInt8((v >> 8) & 0xff)
    }

    static func put32(_ b: inout [UInt8], _ off: Int, _ v: UInt32) {
        guard b.count >= off + 4 else { return }
        for i in 0..<4 { b[off + i] = UInt8((v >> UInt32(8 * i)) & 0xff) }
    }

    static func hex(_ data: Data, separated: Bool = true) -> String {
        let arr = [UInt8](data)
        return arr.map { String(format: "%02X", $0) }.joined(separator: separated ? " " : "")
    }

    static func bytes(fromHex s: String) -> Data? {
        let cleaned = s.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: ":", with: "")
        guard cleaned.count % 2 == 0 else { return nil }
        var out = [UInt8]()
        var i = cleaned.startIndex
        while i < cleaned.endIndex {
            let next = cleaned.index(i, offsetBy: 2)
            guard let v = UInt8(cleaned[i..<next], radix: 16) else { return nil }
            out.append(v)
            i = next
        }
        return Data(out)
    }

    /// UDP 发送到指定主机:端口（一次性 socket）
    static func udpSend(_ data: Data, host: String, port: UInt16) -> Bool {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        if fd < 0 { return false }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr(host.cString(using: .utf8)!)
        let ap = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { $0 }
        }
        let sent = data.withUnsafeBytes { rawBuf -> ssize_t in
            sendto(fd, rawBuf.baseAddress, data.count, 0, ap, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
        return sent >= 0
    }

    static func localIPAddresses() -> [(name: String, ip: String, mask: String)] {
        var result: [(String, String, String)] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifaddr) == 0 {
            var ptr = ifaddr
            while ptr != nil {
                defer { ptr = ptr?.pointee.ifa_next }
                let interface = ptr!.pointee
                let addrFamily = interface.ifa_addr.pointee.sa_family
                if addrFamily == UInt8(AF_INET) {
                    let name = String(cString: interface.ifa_name)
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(interface.ifa_addr, socklen_t(interface.ifa_addr.pointee.sa_len),
                                &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                    let ip = String(cString: hostname)
                    var mask = ""
                    if let netmask = interface.ifa_netmask {
                        var maskHost = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                        getnameinfo(netmask, socklen_t(netmask.pointee.sa_len),
                                    &maskHost, socklen_t(maskHost.count), nil, 0, NI_NUMERICHOST)
                        mask = String(cString: maskHost)
                    }
                    result.append((name, ip, mask))
                }
            }
            freeifaddr(ifaddr)
        }
        return result
    }
}
