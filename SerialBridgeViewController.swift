import UIKit

/// 对应 base.apk / com.workbuddy.sscom.MainActivity
/// 串口转网口桥：iOS 无 USB 串口 API，实现网络侧 TCP Server/Client 与 UDP 转发 +
/// 十六进制数据收发，配合外部串口服务器使用
class SerialBridgeViewController: UIViewController, UITextFieldDelegate {

    private let modeControl = UISegmentedControl(items: ["TCP 客户端", "TCP 服务端", "UDP"])
    private let hostText = UITextField()
    private let portText = UITextField()
    private let connectButton = UIButton(type: .system)
    private let sendText = UITextField()
    private let sendButton = UIButton(type: .system)
    private let output = UITextView()
    private let statusLabel = UILabel()
    private var client: TcpClient?
    private var connected = false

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
        title.text = "串口网桥"
        title.font = .boldSystemFont(ofSize: 22)
        stack.addArrangedSubview(title)
        let desc = UILabel()
        desc.text = "网络侧透传工具。iOS 无法直接访问 USB 串口，需外接串口服务器（如 CH9121）把串口数据转到以太网，本模块负责 TCP/UDP 收发。"
        desc.font = .systemFont(ofSize: 13)
        desc.textColor = .secondaryLabel
        desc.numberOfLines = 0
        stack.addArrangedSubview(desc)

        modeControl.selectedSegmentIndex = 0
        stack.addArrangedSubview(modeControl)

        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 10
        row.distribution = .fillEqually
        hostText.placeholder = "目标 IP"
        hostText.text = "192.168.1.178"
        hostText.borderStyle = .roundedRect
        portText.placeholder = "端口"
        portText.text = "2000"
        portText.keyboardType = .numberPad
        portText.borderStyle = .roundedRect
        row.addArrangedSubview(hostText)
        row.addArrangedSubview(portText)
        stack.addArrangedSubview(row)

        statusLabel.text = "状态：未连接"
        statusLabel.font = .systemFont(ofSize: 14)
        stack.addArrangedSubview(statusLabel)

        connectButton.setTitle("连接", for: .normal)
        connectButton.backgroundColor = UIColor(red: 0.0, green: 0.48, blue: 0.83, alpha: 1.0)
        connectButton.setTitleColor(.white, for: .normal)
        connectButton.layer.cornerRadius = 8
        connectButton.heightAnchor.constraint(equalToConstant: 42).isActive = true
        connectButton.addTarget(self, action: #selector(toggleConnect), for: .touchUpInside)
        stack.addArrangedSubview(connectButton)

        let sendRow = UIStackView()
        sendRow.axis = .horizontal
        sendRow.spacing = 10
        sendText.placeholder = "十六进制，如 48 00 01 70 BB"
        sendText.borderStyle = .roundedRect
        sendButton.setTitle("发送", for: .normal)
        sendButton.backgroundColor = .systemGreen
        sendButton.setTitleColor(.white, for: .normal)
        sendButton.layer.cornerRadius = 8
        sendButton.widthAnchor.constraint(equalToConstant: 70).isActive = true
        sendButton.addTarget(self, action: #selector(sendData), for: .touchUpInside)
        sendRow.addArrangedSubview(sendText)
        sendRow.addArrangedSubview(sendButton)
        stack.addArrangedSubview(sendRow)

        output.font = UIFont(name: "Menlo", size: 12) ?? .systemFont(ofSize: 12)
        output.backgroundColor = .secondarySystemBackground
        output.layer.cornerRadius = 8
        output.isEditable = false
        output.text = "收发日志…"
        stack.addArrangedSubview(output)
    }

    @objc private func toggleConnect() {
        if connected {
            client?.close()
            connected = false
            statusLabel.text = "状态：未连接"
            connectButton.setTitle("连接", for: .normal)
            output.text += "\n已断开\n"
            return
        }
        let mode = modeControl.selectedSegmentIndex
        if mode == 2 {
            connected = true
            statusLabel.text = "状态：UDP 模式（无连接）"
            connectButton.setTitle("关闭", for: .normal)
            output.text += "\nUDP 模式就绪\n"
            return
        }
        let host = hostText.text ?? ""
        let port = UInt16(portText.text ?? "") ?? 2000
        client = TcpClient()
        if let err = client?.connect(host: host, port: port) {
            output.text += "连接失败：\(err)\n"
            return
        }
        connected = true
        statusLabel.text = "状态：已连接 \(host):\(port)"
        connectButton.setTitle("断开", for: .normal)
        output.text += "\n已连接 \(host):\(port)\n"
    }

    @objc private func sendData() {
        guard let hex = sendText.text, let data = NetUtil.bytes(fromHex: hex) else {
            output.text += "\n十六进制格式错误\n"
            return
        }
        let mode = modeControl.selectedSegmentIndex
        if mode == 2 {
            let ok = NetUtil.udpSend(data, host: hostText.text ?? "", port: UInt16(portText.text ?? "") ?? 2000)
            output.text += ok ? "\nTX(UDP)：\(NetUtil.hex(data))\n" : "\nUDP 发送失败\n"
            return
        }
        guard connected, let c = client else {
            output.text += "\n请先连接\n"; return
        }
        c.sendAndWait(data, timeout: 2) { [weak self] result in
            DispatchQueue.main.async {
                self?.output.text += "\nTX：\(NetUtil.hex(data))\n"
                switch result {
                case .failure(let e): self?.output.text += "RX 失败：\(e)\n"
                case .success(let d): self?.output.text += "RX：\(NetUtil.hex(d))\n"
                }
            }
        }
    }
}
