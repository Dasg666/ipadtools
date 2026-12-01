import UIKit

/// 对应 base(2).apk / com.workbuddy.meterir.MainActivity
/// 红外调制帧构造 + 状态解析。iOS 无法直接访问 USB-485 串口，提供 TCP/UDP 透传通道
class MeterIRViewController: UIViewController {

    private let addrText = UITextField()
    private let channelControl = UISegmentedControl(items: ["TCP 透传", "UDP 透传", "仅生成帧"])
    private let hostText = UITextField()
    private let portText = UITextField()
    private let output = UITextView()
    private let noteLabel = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        buildUI()
    }

    private func buildUI() {
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: scroll.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: scroll.bottomAnchor, constant: -16),
            stack.widthAnchor.constraint(equalTo: scroll.widthAnchor, constant: -32)
        ])

        let title = UILabel()
        title.text = "红外 / RS485 抄表"
        title.font = .boldSystemFont(ofSize: 22)
        stack.addArrangedSubview(title)

        noteLabel.text = "说明：iOS 沙盒不开放 USB Host 串口（CH340/FTDI/CP210x），原 Android App 的 USB-485 直连通道在 iPad 上不可用。本模块保留全部红外帧编码与状态解析，改为经 TCP/UDP 透传（配 CH9121 等串口服务器）发送。"
        noteLabel.font = .systemFont(ofSize: 12)
        noteLabel.textColor = .systemOrange
        noteLabel.numberOfLines = 0
        stack.addArrangedSubview(noteLabel)

        addrText.placeholder = "电表地址(12位)，如 000000000001"
        addrText.text = "000000000001"
        addrText.borderStyle = .roundedRect
        addrText.heightAnchor.constraint(equalToConstant: 40).isActive = true
        stack.addArrangedSubview(addrText)

        channelControl.selectedSegmentIndex = 2
        stack.addArrangedSubview(channelControl)

        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 10
        row.distribution = .fillEqually
        hostText.placeholder = "串口服务器 IP"
        hostText.text = "192.168.1.178"
        hostText.borderStyle = .roundedRect
        portText.placeholder = "端口"
        portText.text = "2000"
        portText.keyboardType = .numberPad
        portText.borderStyle = .roundedRect
        row.addArrangedSubview(hostText)
        row.addArrangedSubview(portText)
        stack.addArrangedSubview(row)

        let cmdStack = UIStackView()
        cmdStack.axis = .vertical
        cmdStack.spacing = 8
        for preset in MeterProtocol.presets {
            let b = UIButton(type: .system)
            b.setTitle("发送：\(preset.name)", for: .normal)
            b.backgroundColor = .secondarySystemBackground
            b.layer.cornerRadius = 6
            b.heightAnchor.constraint(equalToConstant: 38).isActive = true
            b.tag = MeterProtocol.presets.firstIndex(where: { $0.name == preset.name }) ?? 0
            b.addTarget(self, action: #selector(sendPreset(_:)), for: .touchUpInside)
            cmdStack.addArrangedSubview(b)
        }
        stack.addArrangedSubview(cmdStack)

        output.font = UIFont(name: "Menlo", size: 12) ?? .systemFont(ofSize: 12)
        output.backgroundColor = .secondarySystemBackground
        output.layer.cornerRadius = 8
        output.isEditable = false
        output.text = "帧与应答将显示在这里…"
        output.heightAnchor.constraint(equalToConstant: 280).isActive = true
        stack.addArrangedSubview(output)
    }

    @objc private func sendPreset(_ sender: UIButton) {
        let preset = MeterProtocol.presets[sender.tag]
        let frame = MeterProtocol.buildFrame(addr: addrText.text ?? "",
                                             control: preset.control, dataId: preset.id)
        output.text = "【\(preset.name)】\n发送帧：\(NetUtil.hex(frame))\n"

        let mode = channelControl.selectedSegmentIndex
        if mode == 2 {
            output.text += "（仅生成帧模式，未发送）\n"
            return
        }
        let host = hostText.text ?? ""
        let port = UInt16(portText.text ?? "") ?? 2000
        if mode == 0 {
            let c = TcpClient()
            if let err = c.connect(host: host, port: port) {
                output.text += "连接失败：\(err)\n"; return
            }
            c.sendAndWait(frame, timeout: 3) { [weak self] result in
                DispatchQueue.main.async {
                    switch result {
                    case .failure(let e): self?.output.text += "失败：\(e)\n"
                    case .success(let d): self?.showResponse(d)
                    }
                }
            }
        } else {
            sendUDP(frame, host: host, port: port)
        }
    }

    private func sendUDP(_ frame: Data, host: String, port: UInt16) {
        let ok = NetUtil.udpSend(frame, host: host, port: port)
        output.text += ok ? "UDP 已发送\n" : "UDP 发送失败\n"
    }

    private func showResponse(_ data: Data) {
        output.text += "应答：\(NetUtil.hex(data))\n"
        let parsed = MeterProtocol.parseReadResponse(data)
        if parsed.ok {
            output.text += "控制码：\(String(format: "%02X", parsed.control))\n"
            output.text += "数据区：\(NetUtil.hex(Data(parsed.data)))\n"
            output.text += "解析值：\(MeterProtocol.energyValue(parsed.data))\n"
        } else {
            output.text += "解析失败：\(parsed.error)\n"
        }
    }
}
