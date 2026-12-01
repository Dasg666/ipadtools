import UIKit
import WebKit

/// 对应 base(3).apk / com.ch9121.tool.MainActivity
/// 直接复用原 App 的 WebView 页面（index.html/app.js/style.css），仅替换原生桥
class CH9121ViewController: UIViewController {

    private var webView: WKWebView!
    private var bridge = CH9121Bridge()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        buildWebView()
    }

    private func buildWebView() {
        let contentController = WKUserContentController()
        contentController.add(bridge, name: "iOSBridge")

        // 移植 Android 桥：JS 里调用 Android.call(id, method, json) -> iOSBridge.postMessage
        let bridgeScript = WKUserScript(source: """
        (function(){
          window.Android = {
            call: function(id, method, payload){
              try {
                window.webkit.messageHandlers.iOSBridge.postMessage({
                  id: id, method: method, payload: payload || {}
                });
              } catch(e) {
                if (window.__bridgeResult) window.__bridgeResult(id, {ok:false, msg:String(e)});
              }
            }
          };
        })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        contentController.addUserScript(bridgeScript)

        let config = WKWebViewConfiguration()
        config.userContentController = contentController
        config.allowsInlineMediaPlayback = true

        let web = WKWebView(frame: .zero, configuration: config)
        web.translatesAutoresizingMaskIntoConstraints = false
        web.navigationDelegate = self
        view.addSubview(web)
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            web.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        self.webView = web
        bridge.webView = web

        if let url = Bundle.main.url(forResource: "index", withExtension: "html",
                                     subdirectory: "CH9121Web") {
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            web.loadHTMLString("<h3 style='font-family:sans-serif'>页面资源缺失：CH9121Web/index.html</h3>",
                               baseURL: nil)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }
}

extension CH9121ViewController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // 页面就绪
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = navigationAction.request.url, url.scheme == "http" || url.scheme == "https" {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }
}
