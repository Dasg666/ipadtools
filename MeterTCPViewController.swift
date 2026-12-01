import UIKit

/// 对应 base(4).apk / com.meter.collector.MainActivity（TCP 抄表）
class MeterTCPViewController: UIViewController {

    private let hostText = UITextField()
    private let portText = UITextField()
    private let addrText = UITextField()
    private let presetPicker = UISegmentedControl(items: ["总电能", "A相电压", "A相电流", "总功率"])
    private let readButton = UIButton(type: .system)
    private let scanButton = UIButton(type: .system)
    private let output = UITextView()
    private var client: TcpClient?
    private var presetIndex = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        buildUI()
    }

    private func buildUI() {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16)
        ])

        let title = UILabel()
        title.text = "TCP 电表采集"
        title.font = .boldSystemFont(ofSize: 22)
        stack.addArrangedSubview(title)
        let desc = UILabel()
        desc.text = "DL/T645-2007 协议，经 TCP 透传（CH9121/串口服务器）。填写设备 IP 与 12 位电表地址。"
        desc.font = .systemFont(ofSize: 13)
        desc.textColor = .secondaryLabel
        desc.numberOfLines = 0
        stack.addArrangedSubview(desc)

        hostText.placeholder = "设备 IP，如 192.168.1.178"
        hostText.text = "192.168.1.178"
        hostText.borderStyle = .roundedRect
        hostText.heightAnchor.constraint(equalToConstant: 40).isActive = true
        stack.addArrangedSubview(hostText)

        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 10
        row.distribution = .fillEqually
        portText.placeholder = "端口"
        portText.text = "2000"
        portText.keyboardType = .numberPad
        portText.borderStyle = .roundedRect
        addrText.placeholder = "电表地址(12位)"
        addrText.text = "000000000001"
        addrText.borderStyle = .roundedRect
        row.addArrangedSubview(portText)
        row.addArrangedSubview(addrText)
        stack.addArrangedSubview(row)

        presetPicker.selectedSegmentIndex = 0
        presetPicker.addTarget(self, action: #selector(presetChanged), for: .valueChanged)
        stack.addArrangedSubview(presetPicker)

        let btnRow = UIStackView()
        btnRow.axis = .horizontal
        btnRow.spacing = 10
        btnRow.distribution = .fillEqually
        readButton.setTitle("读取", for: .normal)
        readButton.backgroundColor = UIColor(red: 0.0, green: 0.48, blue: 0.83, alpha: 1.0)
        readButton.setTitleColor(.white, for: .normal)
        readButton.layer.cornerRadius = 8
        readButton.heightAnchor.constraint(equalToConstant: 42).isActive = true
        readButton.addTarget(self, action: #selector(readMeter), for: .touchUpInside)
        scanButton.setTitle("批量扫描", for: .normal)
        scanButton.backgroundColor = .systemGreen
        scanButton.setTitleColor(.white, for: .normal)
        scanButton.layer.cornerRadius = 8
        scanButton.heightAnchor.constraint(equalToConstant: 42).isActive = true
        scanButton.addTarget(self, action: #selector(scanMeters), for: .touchUpInside)
        btnRow.addArrangedSubview(readButton)
        btnRow.addArrangedSubview(scanButton)
        stack.addArrangedSubview(btnRow)

        output.font = UIFont(name: "Menlo", size: 12) ?? .systemFont(ofSize: 12)
        output.backgroundColor = .secondarySystemBackground
        output.layer.cornerRadius = 8
        output.isEditable = false
        output.text = "结果将显示在这里…"
        stack.addArrangedSubview(output)
    }

    @objc private func presetChanged() { presetIndex = presetPicker.selectedSegmentIndex }

    private func currentPreset() -> (name: String, id: [UInt8], control: UInt8) {
        let all = MeterProtocol.presets
        let map = [0, 4, 5, 6] // 对应 presets 数组索引
        let idx = min(presetIndex, map.count - 1)
        return all[map[idx]]
    }

    @objc private func readMeter() {
        guard let host = hostText.text, !host.isEmpty else { return }
        let port = UInt16(portText.text ?? "") ?? 2000
        let addr = addrText.text ?? ""
        let preset = currentPreset()

        output.text = "连接 \(host):\(port) …\n"
        client?.close()
        client = TcpClient()
        if let err = client?.connect(host: host, port: port) {
            output.text += "连接失败：\(err)\n"
            return
        }
        let frame = MeterProtocol.buildFrame(addr: addr, control: preset.control, dataId: preset.id)
        output.text += "发送 [\(preset.name)]：\(NetUtil.hex(frame))\n"

        client?.sendAndWait(frame, timeout: 3.0) { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case .failure(let e):
                    self?.output.text += "失败：\(e)\n"
                case .success(let data):
                    self?.output.text += "收到：\(NetUtil.hex(data))\n"
                    let parsed = MeterProtocol.parseReadResponse(data)
                    if parsed.ok {
                        self?.output.text += "控制码：\(String(format: "%02X", parsed.control))\n"
                        let name = MeterProtocol.dataIdName(preset.id)
                        let val = MeterProtocol.energyValue(parsed.data)
                        self?.output.text += "\(name)：\(val)\n"
                    } else {
                        self?.output.text += "解析失败：\(parsed.error)\n"
                    }
                }
            }
        }
    }

    @objc private func scanMeters() {
        guard let host = hostText.text, !host.isEmpty else { return }
        output.text = "扫描电表地址 1-20…\n"
        let port = UInt16(portText.text ?? "") ?? 2000
        let base = hostText.text!

        DispatchQueue.global(qos: .userInitiated).async {
            for i in 1...20 {
                let addr = String(format: "%012d", i)
                let frame = MeterProtocol.buildFrame(addr: addr, control: 0x11, dataId: [0,1,0,0])
                let c = TcpClient()
                if c.connect(host: base, port: port) == nil {
                    let sem = DispatchSemaphore(value: 0)
                    c.sendAndWait(frame, timeout: 0.8) { result in
                        if case .success(let d) = result, MeterProtocol.validate(d).ok {
                            DispatchQueue.main.async {
                                self.output.text += "✓ 在线：\(addr)\n"
                            }
                        }
                        sem.signal()
                    }
                    _ = sem.wait(timeout: .now() + 1.2)
                    c.close()
                }
                DispatchQueue.main.async {
                    self.output.text += "已测 \(addr)\n"
                }
            }
        }
    }
}
