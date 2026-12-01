import UIKit

/// 主入口：5 个工具对应 5 个原始 Android App
class RootTabBarController: UITabBarController {

    override func viewDidLoad() {
        super.viewDidLoad()

        let ping = PingViewController()
        ping.title = "Ping 探测"

        let meterTCP = MeterTCPViewController()
        meterTCP.title = "TCP 抄表"

        let ch9121 = CH9121ViewController()
        ch9121.title = "CH9121 配置"

        let meterIR = MeterIRViewController()
        meterIR.title = "红外/485"

        let bridge = SerialBridgeViewController()
        bridge.title = "串口网桥"

        let tabs: [UIViewController] = [ping, meterTCP, ch9121, meterIR, bridge]
        let icons = ["waveform.path.ecg", "bolt.horizontal", "network", "antenna.radiowaves.left.and.right", "arrow.left.arrow.right"]

        viewControllers = tabs.enumerated().map { idx, vc in
            let nav = UINavigationController(rootViewController: vc)
            nav.tabBarItem = UITabBarItem(
                title: vc.title,
                image: UIImage(systemName: icons[idx]),
                tag: idx
            )
            if #available(iOS 13.0, *) {
                nav.tabBarItem.selectedImage = UIImage(systemName: icons[idx] + ".fill")
            }
            return nav
        }

        tabBar.tintColor = UIColor(red: 0.0, green: 0.48, blue: 0.83, alpha: 1.0)
        if #available(iOS 13.0, *) {
            let appearance = UITabBarAppearance()
            appearance.configureWithOpaqueBackground()
            tabBar.standardAppearance = appearance
            tabBar.scrollEdgeAppearance = appearance
        }
    }
}
