import UIKit

/// 对应 base(1).apk / com.ping.tool.MainActivity
class PingViewController: UIViewController, UITextFieldDelegate {

    private let targetText = UITextField()
    private let portText = UITextField()
    private let countText = UITextField()
    private let scanButton = UIButton(type: .system)
    private let output = UITextView()
    private let activity = UIActivityIndicatorView(style: .medium)
    private let summaryLabel = UILabel()
    private var running = false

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
        stack.spacing = 12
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
        title.text = "批量 Ping 探测"
        title.font = .boldSystemFont(ofSize: 22)
        stack.addArrangedSubview(title)

        let desc = UILabel()
        desc.text = "输入主机名/IP，多个用空格、逗号或换行分隔。支持网段简写（如 192.168.1.1-20）。iOS 无 root 权限，采用 TCP 连接探测判断在线状态与延迟。"
        desc.font = .systemFont(ofSize: 13)
        desc.textColor = .secondaryLabel
        desc.numberOfLines = 0
        stack.addArrangedSubview(desc)

        targetText.placeholder = "目标：192.168.1.1 192.168.1.2 router.local"
        targetText.borderStyle = .roundedRect
        targetText.font = .systemFont(ofSize: 15)
        targetText.heightAnchor.constraint(equalToConstant: 40).isActive = true
        stack.addArrangedSubview(targetText)

        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 10
        row.distribution = .fillEqually
        stack.addArrangedSubview(row)

        portText.placeholder = "端口 80"
        portText.text = "80"
        portText.keyboardType = .numberPad
        portText.borderStyle = .roundedRect
        countText.placeholder = "次数 2"
        countText.text = "2"
        countText.keyboardType = .numberPad
        countText.borderStyle = .roundedRect
        row.addArrangedSubview(portText)
        row.addArrangedSubview(countText)

        scanButton.setTitle("开始探测", for: .normal)
        scanButton.backgroundColor = UIColor(red: 0.0, green: 0.48, blue: 0.83, alpha: 1.0)
        scanButton.setTitleColor(.white, for: .normal)
        scanButton.layer.cornerRadius = 8
        scanButton.heightAnchor.constraint(equalToConstant: 44).isActive = true
        scanButton.addTarget(self, action: #selector(scan), for: .touchUpInside)
        stack.addArrangedSubview(scanButton)

        summaryLabel.font = .boldSystemFont(ofSize: 15)
        summaryLabel.numberOfLines = 0
        stack.addArrangedSubview(summaryLabel)

        output.font = UIFont(name: "Menlo", size: 12) ?? .systemFont(ofSize: 12)
        output.backgroundColor = .secondarySystemBackground
        output.layer.cornerRadius = 8
        output.isEditable = false
        output.heightAnchor.constraint(equalToConstant: 340).isActive = true
        stack.addArrangedSubview(output)

        activity.hidesWhenStopped = true
        stack.addArrangedSubview(activity)
    }

    private func expandTargets(_ raw: String) -> [String] {
        let tokens = raw.components(separatedBy: CharacterSet(charactersIn: " ,;\n\r"))
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var out: [String] = []
        for t in tokens {
            // 支持 192.168.1.1-20 简写
            if t.range(of: #"^(\d+\.\d+\.\d+)\.(\d+)-(\d+)$"#, options: .regularExpression) != nil {
                let parts = t.split(separator: "-")
                let base = parts[0].split(separator: ".")
                if base.count == 4, let start = Int(base[3]), let end = Int(parts[1]) {
                    let prefix = base[0...2].joined(separator: ".")
                    for i in start...min(end, start + 254) { out.append("\(prefix).\(i)") }
                    continue
                }
            }
            out.append(t)
        }
        return out
    }

    @objc private func scan() {
        let targets = expandTargets(targetText.text ?? "")
        guard !targets.isEmpty else {
            output.text = "请先输入目标地址"
            return
        }
        let port = UInt16(portText.text ?? "") ?? 80
        let count = Int(countText.text ?? "") ?? 2

        running = true
        scanButton.isEnabled = false
        activity.startAnimating()
        output.text = "正在探测 \(targets.count) 个目标…\n"
        summaryLabel.text = ""

        DispatchQueue.global(qos: .userInitiated).async {
            let results = PingUtil.probeBatch(hosts: targets, port: port, count: count) { done, total in
                DispatchQueue.main.async {
                    self.summaryLabel.text = "进度：\(done)/\(total)"
                }
            }
            DispatchQueue.main.async {
                self.render(results)
                self.running = false
                self.scanButton.isEnabled = true
                self.activity.stopAnimating()
            }
        }
    }

    private func render(_ results: [PingResult]) {
        var text = "时间：\(Date())\n"
        text += "────────────────────────\n"
        for r in results {
            text += r.summary + "\n"
            if !r.rawOutput.isEmpty { text += "  " + r.rawOutput + "\n" }
        }
        let online = results.filter { $0.online }.count
        let totalSent = results.reduce(0) { $0 + $1.packetsSent }
        let totalLost = results.reduce(0) { $0 + $1.packetsLost }
        text += "────────────────────────\n"
        text += "共 \(results.count) 个 IP，\(online) 个在线，丢包 \(totalLost)/\(totalSent)\n"
        output.text = text
        summaryLabel.text = String(format: "%d 个在线 / %d 个目标 · 丢包 %d/%d",
                                   online, results.count, totalLost, totalSent)
    }
}
