import Foundation
import WebKit

/// CH9121 WebView 原生桥 —— 对应 com.ch9121.tool.Bridge
/// 实现 app.js 中的 Android.call(id, method, payload) 全部 11 个方法
class CH9121Bridge: NSObject, WKScriptMessageHandler {

    weak var webView: WKWebView?
    private let engine = CH9121Engine()

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == "iOSBridge",
              let body = message.body as? [String: Any],
              let callId = body["id"] as? String,
              let method = body["method"] as? String else { return }
        let payload = body["payload"] as? [String: Any] ?? [:]

        DispatchQueue.global(qos: .userInitiated).async {
            let result = self.handle(method: method, payload: payload)
            DispatchQueue.main.async {
                self.callback(callId: callId, result: result)
            }
        }
    }

    private func callback(callId: String, result: [String: Any]) {
        guard let json = try? JSONSerialization.data(withJSONObject: result, options: []),
              let js = String(data: json, encoding: .utf8) else { return }
        webView?.evaluateJavaScript("window.__bridgeResult('\(callId)', \(js))", completionHandler: nil)
    }

    // MARK: - 方法分发

    private func handle(method: String, payload: [String: Any]) -> [String: Any] {
        switch method {
        case "interfaces": return ok(["interfaces": ifaces(), "root": false])
        case "search":     return doSearch(payload)
        case "get":        return doGet(payload)
        case "set":        return doSet(payload)
        case "reset":      return doReset(payload)
        case "env":        return doEnv()
        case "copy":       return doCopy(payload)
        case "setip":      return doSetIp(payload)
        case "dhcp":       return ok(["msg": "iOS 不支持修改网络配置，请在 设置→无线局域网 中手动配置"])
        case "ethsettings":
            UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!, options: [:]) { _ in }
            return ok(["opened": "系统设置"])
        case "tethersettings":
            UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!, options: [:]) { _ in }
            return ok(["opened": "系统设置"])
        default:
            return fail("未知方法 \(method)")
        }
    }

    private func ok(_ extra: [String: Any] = [:]) -> [String: Any] {
        var r: [String: Any] = ["ok": true]
        for (k, v) in extra { r[k] = v }
        return r
    }

    private func fail(_ msg: String) -> [String: Any] {
        return ["ok": false, "msg": msg]
    }

    // MARK: - 网卡枚举（iOS 用 getifaddrs）

    private func ifaces() -> [[String: Any]] {
        let addrs = NetUtil.localIPAddresses()
        var out: [[String: Any]] = []
        for a in addrs {
            let prefix = maskToPrefix(a.mask)
            let noIp = a.ip == "0.0.0.0" || a.ip.isEmpty
            let label = a.name.hasPrefix("en") ? "以太网 / Wi-Fi (\(a.name))" : a.name
            var bc = "255.255.255.255"
            if !noIp {
                let ip = NetUtil.ipBytes(a.ip), mask = NetUtil.ipBytes(a.mask)
                let b = zip(ip, mask).map { $0 | (~$1 & 0xff) }
                bc = b.map { String($0) }.joined(separator: ".")
            }
            out.append([
                "name": a.name,
                "label": label,
                "ip": a.ip,
                "prefix": NSNumber(value: prefix),
                "mask": a.mask,
                "broadcast": bc,
                "noIp": noIp,
                "mac": "\u{2014}",
                "kind": a.name.hasPrefix("en") ? "wired/wifi" : "virtual"
            ])
        }
        return out
    }

    private func maskToPrefix(_ mask: String) -> Int {
        let parts = mask.split(separator: ".").compactMap { UInt8($0) }
        var bits = 0
        for p in parts { bits += String(p, radix: 2).filter { $0 == "1" }.count }
        return bits
    }

    // MARK: - 搜索 / 读 / 写 / 复位

    private func broadcastAddr(from payload: [String: Any]) -> String {
        if let b = payload["bcast"] as? String, !b.isEmpty { return b }
        if let ip = payload["ifaceIp"] as? String, !ip.isEmpty {
            let parts = ip.split(separator: ".").compactMap { Int($0) }
            if parts.count == 4 { return "\(parts[0]).\(parts[1]).\(parts[2]).255" }
        }
        return "255.255.255.255"
    }

    private func doSearch(_ payload: [String: Any]) -> [String: Any] {
        let broadcast = broadcastAddr(from: payload)
        let wait = Int(payload["waitMs"] as? NSNumber ?? 3600)
        let devices = engine.search(broadcast: broadcast, waitMs: wait)
        return ok(["devices": devices, "diag": ["sent": 3, "frames": devices.count,
                                                  "flagFrames": devices.count, "channels": 1,
                                                  "targets": [broadcast]]])
    }

    private func doGet(_ payload: [String: Any]) -> [String: Any] {
        let mac = payload["mac"] as? String ?? "00:00:00:00:00:00"
        let bcast = broadcastAddr(from: payload)
        guard let cfg = engine.getConfig(mac: mac, broadcast: bcast) else {
            return fail("读取配置超时，请确认设备在线且 IP 同网段")
        }
        return ok(["config": cfg])
    }

    private func doSet(_ payload: [String: Any]) -> [String: Any] {
        let mac = payload["mac"] as? String ?? "00:00:00:00:00:00"
        let bcast = broadcastAddr(from: payload)
        let config = payload["config"] as? [String: Any] ?? [:]
        let success = engine.setConfig(mac: mac, broadcast: bcast, config: config)
        return success ? ok(["msg": "配置已下发"]) : fail("下发超时，设备可能未应答")
    }

    private func doReset(_ payload: [String: Any]) -> [String: Any] {
        let mac = payload["mac"] as? String ?? "00:00:00:00:00:00"
        let bcast = broadcastAddr(from: payload)
        let success = engine.reset(mac: mac, broadcast: bcast)
        return success ? ok(["msg": "已恢复出厂设置"]) : fail("复位超时")
    }

    // MARK: - 环境诊断 / 剪贴板 / 改 IP

    private func doEnv() -> [String: Any] {
        let addrs = NetUtil.localIPAddresses()
        let sysnet = addrs.map { ["name": $0.name, "ip": $0.ip, "mask": $0.mask] }
        return ok([
            "android": "iOS \(UIDevice.current.systemVersion)",
            "model": UIDevice.current.model,
            "root": false,
            "sysnet": sysnet,
            "usb": [],
            "notes": ["iOS 沙盒无法读取 /sys/class/net 与 USB 设备树，已用系统 API 枚举网络接口"]
        ])
    }

    private func doCopy(_ payload: [String: Any]) -> [String: Any] {
        if let text = payload["text"] as? String {
            UIPasteboard.general.string = text
            return ok()
        }
        return fail("无内容")
    }

    private func doSetIp(_ payload: [String: Any]) -> [String: Any] {
        let iface = payload["iface"] as? String ?? ""
        let ip = payload["ip"] as? String ?? ""
        let msg = "iOS 非越狱环境无法用代码修改 \(iface) 的 IP（\(ip)）。请到 设置 → 无线局域网 → 当前网络 → 配置 IP → 手动 中设置；或开启个人热点里的以太网共享。"
        let alert = UIAlertController(title: "需要手动设置 IP", message: msg, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "打开设置", style: .default) { _ in
            UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!, options: [:], completionHandler: nil)
        })
        alert.addAction(UIAlertAction(title: "知道了", style: .cancel, handler: nil))
        DispatchQueue.main.async {
            if let vc = UIApplication.shared.keyWindow?.rootViewController {
                vc.present(alert, animated: true, completion: nil)
            }
        }
        return ok(["msg": "已提示手动设置"])
    }
}
