import Foundation

/// DL/T645-2007 电表协议 —— 对应 com.meter.collector.MeterProtocol / com.workbuddy.meterir.IrEncoder
///
/// 帧格式：FE FE FE FE | 68 | A0..A5(地址6字节,低字节在前) | 68 | CTRL | LEN | DATA(LEN) | CS | 16
/// 校验和 CS = (sum of all bytes from 68 start to DATA end) & 0xFF
enum MeterProtocol {

    static let wake = [UInt8](repeating: 0xFE, count: 4)

    /// 构造读取命令帧
    /// - Parameters:
    ///   - addr: 12位地址码（BCD，如 "000000000001"），低字节在前
    ///   - control: 控制码，如 0x11（读数据）
    ///   - dataId: 数据标识 4 字节，如 [0x00,0x01,0x00,0x00]（当前组合有功总电能）
    ///   - preamble: 前导唤醒字节 FE 的个数（红外常用 4，485 可 0）
    static func buildFrame(addr: String, control: UInt8, dataId: [UInt8], preamble: Int = 4) -> Data {
        var addrBytes = [UInt8](repeating: 0, count: 6)
        let clean = addr.replacingOccurrences(of: " ", with: "")
        // BCD 字符串 -> 6 字节，低字节在前
        var bcd = [UInt8]()
        var i = clean.startIndex
        while i < clean.endIndex && bcd.count < 6 {
            let next = clean.index(i, offsetBy: 2, limitedBy: clean.endIndex) ?? clean.endIndex
            let s = String(clean[i..<next])
            bcd.append(UInt8(s, radix: 16) ?? 0)
            i = next
        }
        for k in 0..<min(6, bcd.count) { addrBytes[k] = bcd[bcd.count - 1 - k] }

        var frame = [UInt8]()
        frame.append(contentsOf: [UInt8](repeating: 0xFE, count: max(0, preamble)))
        frame.append(0x68)
        frame.append(contentsOf: addrBytes)
        frame.append(0x68)
        frame.append(control)
        frame.append(UInt8(dataId.count))
        frame.append(contentsOf: dataId)
        let cs = checksum(Array(frame.dropFirst(max(0, preamble))))
        frame.append(cs)
        frame.append(0x16)
        return Data(frame)
    }

    /// 校验和：从第 1 个 68 到 DATA 末尾所有字节求和取低 8 位
    static func checksum(_ bytes: [UInt8]) -> UInt8 {
        var sum: UInt8 = 0
        for b in bytes { sum = sum &+ b }
        return sum
    }

    /// 校验应答帧（找到 68...68 结构并验证 CS）
    static func validate(_ data: Data) -> (ok: Bool, frame: [UInt8], error: String) {
        let b = [UInt8](data)
        guard let first = b.firstIndex(of: 0x68) else {
            return (false, [], "未找到帧头 0x68")
        }
        guard b.count > first + 12 else { return (false, [], "帧长度不足") }
        guard b[first + 7] == 0x68 else { return (false, [], "第二个 0x68 位置错误") }
        let len = Int(b[first + 9])
        guard b.count >= first + 10 + len + 2 else { return (false, [], "数据区长度不足") }
        let frame = Array(b[first...first + 9 + len])
        let csPos = first + 10 + len
        let expected = checksum(frame)
        let actual = b[csPos]
        if expected != actual {
            return (false, [], String(format: "校验和错误 期望 %02X 实际 %02X", expected, actual))
        }
        guard b[csPos + 1] == 0x16 else { return (false, [], "缺少结束符 0x16") }
        return (true, Array(b[first...csPos + 1]), "")
    }

    /// 解析读数据应答，返回数据区字节（已做减 0x33 处理）
    static func parseReadResponse(_ data: Data) -> (ok: Bool, control: UInt8, data: [UInt8], error: String) {
        let v = validate(data)
        if !v.ok { return (false, 0, [], v.error) }
        let f = v.frame
        guard f.count >= 12 else { return (false, 0, [], "帧过短") }
        let control = f[8]
        let len = Int(f[9])
        guard f.count >= 10 + len else { return (false, 0, [], "数据区越界") }
        var payload = Array(f[10..<10 + len])
        // DLT645 数据区加 33
        for i in 0..<payload.count { payload[i] = payload[i] &- 0x33 }
        return (true, control, payload, "")
    }

    /// 数据标识 -> 可读名称
    static func dataIdName(_ id: [UInt8]) -> String {
        let key = id.map { String(format: "%02X", $0) }.joined()
        let map: [String: String] = [
            "00010000": "当前组合有功总电能",
            "00010100": "当前组合有功尖电能",
            "00010200": "当前组合有功峰电能",
            "00010300": "当前组合有功平电能",
            "00010400": "当前组合有功谷电能",
            "00020000": "正向有功总电能",
            "00150000": "当前总需量",
            "02010100": "当前总电压A相",
            "02010200": "当前总电流A相",
            "02020100": "当前总功率",
            "02800002": "运行状态字",
        ]
        return map[key] ?? "数据标识 \(key)"
    }

    /// BCD 电能值解析（4 字节整数 + 2 字节小数，低字节在前）
    static func energyValue(_ bytes: [UInt8]) -> String {
        guard bytes.count >= 4 else { return "—" }
        var bcd = [UInt8]()
        for b in bytes.reversed() {
            bcd.append((b >> 4) & 0x0f)
            bcd.append(b & 0x0f)
        }
        let intPart = bcd.prefix(max(0, bcd.count - 2)).reversed().map { String($0) }.joined()
        let decPart = bcd.suffix(2).reversed().map { String($0) }.joined()
        return "\(intPart).\(decPart)"
    }

    /// 常用读数据命令预设
    static let presets: [(name: String, id: [UInt8], control: UInt8)] = [
        ("当前有功总电能", [0x00,0x01,0x00,0x00], 0x11),
        ("正向有功总电能", [0x00,0x02,0x00,0x00], 0x11),
        ("A相电压",       [0x02,0x01,0x01,0x00], 0x11),
        ("A相电流",       [0x02,0x01,0x02,0x00], 0x11),
        ("当前总功率",     [0x02,0x02,0x01,0x00], 0x11),
        ("运行状态字",     [0x02,0x80,0x00,0x02], 0x11),
    ]
}
