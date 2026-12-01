import Foundation

/// CH9121 配置协议引擎 —— 对应 com.ch9121.tool.Ch9121
/// 协议来源：沁恒官方 CH9121 网络配置协议 + 反编译常量
class CH9121Engine {

    static let flag: [UInt8] = Array("CH9121_CFG_FLAG".utf8) + [0] // 16 字节
    static let devPort: UInt16 = 50000
    static let pcPort: UInt16 = 60000
    static let cmdSet: UInt8 = 0x01
    static let cmdGet: UInt8 = 0x02
    static let cmdReset: UInt8 = 0x03
    static let cmdSearch: UInt8 = 0x04
    static let ackSet: UInt8 = 0x81
    static let ackGet: UInt8 = 0x82
    static let ackReset: UInt8 = 0x83
    static let ackSearch: UInt8 = 0x84
    static let cfgLen = 74 + 65 * 2 // 204

    private var socketFd: Int32 = -1
    private let queue = DispatchQueue(label: "ch9121.udp")

    // MARK: - 帧构造

    /// NET_COMM: flag[16] cmd[1] id[6] pcid[6] len[1] data[255]
    private func build(cmd: UInt8, devMac: [UInt8], pcMac: [UInt8], data: [UInt8]) -> [UInt8] {
        var p = [UInt8]()
        p.append(contentsOf: CH9121Engine.flag)
        p.append(cmd)
        p.append(contentsOf: devMac.isEmpty ? [UInt8](repeating: 0, count: 6) : devMac)
        p.append(contentsOf: pcMac.isEmpty ? [UInt8](repeating: 0, count: 6) : pcMac)
        p.append(UInt8(min(255, data.count)))
        p.append(contentsOf: data)
        // 补齐到固定长度 16+1+6+6+1+255 = 285
        if p.count < 285 { p.append(contentsOf: [UInt8](repeating: 0, count: 285 - p.count)) }
        return p
    }

    // MARK: - UDP 收发

    private func openSocket() -> Int32? {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        if fd < 0 { return nil }
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("0.0.0.0")
        addr.sin_port = CH9121Engine.pcPort.bigEndian
        let p = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { $0 } }
        if bind(fd, p, socklen_t(MemoryLayout<sockaddr_in>.size)) < 0 {
            close(fd); return nil
        }
        // 允许广播
        var broadcast: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &broadcast, socklen_t(MemoryLayout<Int32>.size))
        return fd
    }

    private func sendAndCollect(_ packet: [UInt8], broadcast: String,
                                waitMs: Int, expect: UInt8) -> [[UInt8]] {
        guard let fd = openSocket() else { return [] }
        defer { close(fd) }

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = CH9121Engine.devPort.bigEndian
        addr.sin_addr.s_addr = inet_addr(broadcast.cString(using: .utf8)!)
        let ap = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { $0 } }

        // 连续发 3 次提高命中率
        for _ in 0..<3 {
            _ = packet.withUnsafeBytes { (buf: UnsafeRawBufferPointer) -> ssize_t in
                sendto(fd, buf.baseAddress, packet.count, 0, ap,
                       socklen_t(MemoryLayout<sockaddr_in>.size))
            }
            Thread.sleep(forTimeInterval: 0.1)
        }

        var frames = [[UInt8]]()
        var buf = [UInt8](repeating: 0, count: 2048)
        let deadline = Date().addingTimeInterval(Double(waitMs) / 1000.0)
        while Date() < deadline {
            var tv = timeval(tv_sec: 0, tv_usec: 200_000)
            var rfds = fd_set()
            FD_ZERO(&rfds)
            FD_SET(fd, &rfds)
            let n = select(fd + 1, &rfds, nil, nil, &tv)
            if n > 0 {
                let len = recv(fd, &buf, buf.count, 0)
                if len > 22 {
                    let pkt = Array(buf[0..<len])
                    if checkFlag(pkt) && pkt[16] == expect {
                        if !frames.contains(where: { $0.count == pkt.count && $0 == pkt }) {
                            frames.append(pkt)
                        }
                    }
                }
            }
        }
        return frames
    }

    private func checkFlag(_ p: [UInt8]) -> Bool {
        guard p.count >= 16 else { return false }
        return Array(p[0..<16]) == CH9121Engine.flag
    }

    // MARK: - 搜索设备

    /// 返回设备数组，每项 ["mac","ip","name","ver"]
    func search(broadcast: String, waitMs: Int = 3600) -> [[String: Any]] {
        let pkt = build(cmd: CH9121Engine.cmdSearch, devMac: [], pcMac: [], data: [])
        let frames = sendAndCollect(pkt, broadcast: broadcast, waitMs: waitMs, expect: CH9121Engine.ackSearch)
        var devices: [[String: Any]] = []
        for p in frames {
            guard p.count >= 30 else { continue }
            let mac = NetUtil.macString(p, 17)
            let dataLen = Int(p[29])
            var ip = "0.0.0.0"
            var name = "CH9121"
            var ver: UInt8 = 0
            if dataLen >= 4 && p.count >= 34 {
                ip = NetUtil.ipString(p, 30)
                // data[4..] 为名称，直到 0x00
                var nameBytes = [UInt8]()
                var idx = 34
                while idx < p.count && p[idx] != 0 && nameBytes.count < 21 {
                    nameBytes.append(p[idx]); idx += 1
                }
                if !nameBytes.isEmpty {
                    name = String(bytes: nameBytes, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? "CH9121"
                }
                if idx < p.count { ver = p[idx + 1] }
            }
            if !devices.contains(where: { ($0["mac"] as? String) == mac }) {
                devices.append(["mac": mac, "ip": ip, "name": name, "ver": NSNumber(value: ver)])
            }
        }
        return devices
    }

    // MARK: - 获取配置

    func getConfig(mac: String, broadcast: String) -> [String: Any]? {
        let pkt = build(cmd: CH9121Engine.cmdGet, devMac: NetUtil.macBytes(mac), pcMac: [], data: [])
        let frames = sendAndCollect(pkt, broadcast: broadcast, waitMs: 2200, expect: CH9121Engine.ackGet)
        guard let p = frames.first, p.count >= 30 else { return nil }
        let data = Array(p.dropFirst(30))
        return parseConfig(data)
    }

    /// 解析 204 字节配置区（HWCfg 74 + PortCfg[0/1] 各 65）
    private func parseConfig(_ d: [UInt8]) -> [String: Any] {
        var cfg: [String: Any] = [:]
        guard d.count >= 74 else { return cfg }

        // HWCfg
        cfg["devType"] = NSNumber(value: d[0])
        cfg["auxType"] = NSNumber(value: d[1])
        cfg["index"] = NSNumber(value: d[2])
        cfg["hwVer"] = NSNumber(value: d[3])
        cfg["swVer"] = NSNumber(value: d[4])
        let nameBytes = Array(d[5..<min(26, d.count)])
        cfg["name"] = String(bytes: nameBytes.filter { $0 != 0 }, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "CH9121"
        cfg["mac"] = NetUtil.macString(d, 26)
        cfg["ip"] = NetUtil.ipString(d, 32)
        cfg["gw"] = NetUtil.ipString(d, 36)
        cfg["mask"] = NetUtil.ipString(d, 40)
        cfg["dhcp"] = d[44] == 1
        cfg["comcfg"] = d.count > 59 ? (d[59] == 1) : false

        cfg["port0"] = parsePort(d, 74)
        cfg["port1"] = parsePort(d, 74 + 65)
        return cfg
    }

    private func parsePort(_ d: [UInt8], _ off: Int) -> [String: Any] {
        guard d.count >= off + 50 else { return [:] }
        var p: [String: Any] = [:]
        p["index"] = NSNumber(value: d[off])
        p["enable"] = (d[off + 1] == 1)
        p["netmode"] = NSNumber(value: d[off + 2])
        p["randport"] = (d[off + 3] == 1)
        p["localport"] = NSNumber(value: NetUtil.u16(d, off + 4))
        p["destip"] = NetUtil.ipString(d, off + 6)
        p["destport"] = NSNumber(value: NetUtil.u16(d, off + 10))
        p["baud"] = NSNumber(value: NetUtil.u32(d, off + 12))
        p["databits"] = NSNumber(value: d[off + 16])
        p["stopbits"] = NSNumber(value: d[off + 17])
        p["parity"] = NSNumber(value: d[off + 18])
        p["phychange"] = (d[off + 19] == 1)
        p["rxlen"] = NSNumber(value: NetUtil.u32(d, off + 20))
        p["rxto"] = NSNumber(value: NetUtil.u32(d, off + 24))
        p["resetctrl"] = (d[off + 29] == 1)
        p["dnsflag"] = (d[off + 30] == 1)
        let dom = Array(d[off + 31..<min(off + 51, d.count)]).filter { $0 != 0 }
        p["domain"] = String(bytes: dom, encoding: .utf8) ?? ""
        return p
    }

    // MARK: - 设置配置

    func setConfig(mac: String, broadcast: String, config: [String: Any]) -> Bool {
        // 先读取现有配置作为基底
        guard var base = getConfig(mac: mac, broadcast: broadcast) else { return false }
        applyConfig(&base, from: config)
        let cfgBytes = buildConfigBytes(base)

        var pkt = build(cmd: CH9121Engine.cmdSet,
                        devMac: NetUtil.macBytes(mac),
                        pcMac: [UInt8](repeating: 0, count: 6),
                        data: cfgBytes)
        // build 内会把 len 设为 min(255, count)，这里配置区 204 字节
        let frames = sendAndCollect(pkt, broadcast: broadcast, waitMs: 1800, expect: CH9121Engine.ackSet)
        return !frames.isEmpty
    }

    private func applyConfig(_ base: inout [String: Any], from c: [String: Any]) {
        for k in ["name", "ip", "gw", "mask", "mac"] {
            if let v = c[k] { base[k] = v }
        }
        if let v = c["dhcp"] as? Bool { base["dhcp"] = v }
        if let v = c["comcfg"] as? Bool { base["comcfg"] = v }
        for key in ["port0", "port1"] {
            if let np = c[key] as? [String: Any], var op = base[key] as? [String: Any] {
                for (k, v) in np { op[k] = v }
                base[key] = op
            }
        }
    }

    private func buildConfigBytes(_ cfg: [String: Any]) -> [UInt8] {
        var d = [UInt8](repeating: 0, count: CH9121Engine.cfgLen)

        // HWCfg
        d[0] = UInt8(truncating: cfg["devType"] as? NSNumber ?? 0x21)
        d[1] = UInt8(truncating: cfg["auxType"] as? NSNumber ?? 0x21)
        d[2] = UInt8(truncating: cfg["index"] as? NSNumber ?? 1)
        d[3] = UInt8(truncating: cfg["hwVer"] as? NSNumber ?? 2)
        d[4] = UInt8(truncating: cfg["swVer"] as? NSNumber ?? 6)
        if let name = cfg["name"] as? String {
            let nb = Array(name.utf8).prefix(21)
            for (i, b) in nb.enumerated() { d[5 + i] = b }
        }
        let macB = NetUtil.macBytes(cfg["mac"] as? String ?? "00:00:00:00:00:00")
        for i in 0..<6 { d[26 + i] = macB[i] }
        let ipB = NetUtil.ipBytes(cfg["ip"] as? String ?? "192.168.1.2")
        let gwB = NetUtil.ipBytes(cfg["gw"] as? String ?? "192.168.1.1")
        let mkB = NetUtil.ipBytes(cfg["mask"] as? String ?? "255.255.255.0")
        for i in 0..<4 { d[32 + i] = ipB[i]; d[36 + i] = gwB[i]; d[40 + i] = mkB[i] }
        d[44] = (cfg["dhcp"] as? Bool ?? false) ? 1 : 0
        d[59] = (cfg["comcfg"] as? Bool ?? false) ? 1 : 0

        writePort(&d, 74, cfg["port0"] as? [String: Any] ?? [:])
        writePort(&d, 74 + 65, cfg["port1"] as? [String: Any] ?? [:])
        return d
    }

    private func writePort(_ d: inout [UInt8], _ off: Int, _ p: [String: Any]) {
        d[off] = UInt8(truncating: p["index"] as? NSNumber ?? 0)
        d[off + 1] = (p["enable"] as? Bool ?? false) ? 1 : 0
        d[off + 2] = UInt8(truncating: p["netmode"] as? NSNumber ?? 0)
        d[off + 3] = (p["randport"] as? Bool ?? false) ? 1 : 0
        NetUtil.put16(&d, off + 4, UInt16(truncating: p["localport"] as? NSNumber ?? 0))
        let di = NetUtil.ipBytes(p["destip"] as? String ?? "192.168.1.100")
        for i in 0..<4 { d[off + 6 + i] = di[i] }
        NetUtil.put16(&d, off + 10, UInt16(truncating: p["destport"] as? NSNumber ?? 0))
        NetUtil.put32(&d, off + 12, UInt32(truncating: p["baud"] as? NSNumber ?? 9600))
        d[off + 16] = UInt8(truncating: p["databits"] as? NSNumber ?? 8)
        d[off + 17] = UInt8(truncating: p["stopbits"] as? NSNumber ?? 1)
        d[off + 18] = UInt8(truncating: p["parity"] as? NSNumber ?? 4)
        d[off + 19] = (p["phychange"] as? Bool ?? false) ? 1 : 0
        NetUtil.put32(&d, off + 20, UInt32(truncating: p["rxlen"] as? NSNumber ?? 1024))
        NetUtil.put32(&d, off + 24, UInt32(truncating: p["rxto"] as? NSNumber ?? 0))
        d[off + 29] = (p["resetctrl"] as? Bool ?? false) ? 1 : 0
        d[off + 30] = (p["dnsflag"] as? Bool ?? false) ? 1 : 0
        if let dom = p["domain"] as? String {
            let db = Array(dom.utf8).prefix(20)
            for (i, b) in db.enumerated() { d[off + 31 + i] = b }
        }
    }

    // MARK: - 恢复出厂

    func reset(mac: String, broadcast: String) -> Bool {
        let pkt = build(cmd: CH9121Engine.cmdReset,
                        devMac: NetUtil.macBytes(mac), pcMac: [], data: [])
        let frames = sendAndCollect(pkt, broadcast: broadcast, waitMs: 1500, expect: CH9121Engine.ackReset)
        return !frames.isEmpty
    }
}
