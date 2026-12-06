import SwiftUI
import UIKit
import WebKit

/// Local Code root screen: the chat app (same as the web app) inside a native web view.
/// Uploads use the system file picker; files the agent sends open in the share sheet,
/// so they can be opened in another app or saved to Files.
struct LocalCodeWebRoot: UIViewRepresentable {
    static let appURL = URL(string: "https://jontehettesheimer5-collab.github.io/32e4-mobile-opencode/")!

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.userContentController.add(context.coordinator, name: "localcodeFile")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = false
        view.isOpaque = false
        view.backgroundColor = .systemBackground
        view.scrollView.contentInsetAdjustmentBehavior = .never
        context.coordinator.webView = view
        view.load(URLRequest(url: Self.appURL, cachePolicy: .reloadRevalidatingCacheData))
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        weak var webView: WKWebView?

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any],
                  let rawName = body["name"] as? String,
                  let base64 = body["data"] as? String,
                  let data = Data(base64Encoded: base64) else { return }
            let name = (rawName as NSString).lastPathComponent.isEmpty ? "file" : (rawName as NSString).lastPathComponent
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LocalCodeFiles", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(name)
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                return
            }
            presentShare(url)
        }

        private func presentShare(_ url: URL) {
            guard let view = webView, let top = Self.topController(from: view.window?.rootViewController) else { return }
            let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            if let pop = sheet.popoverPresentationController {
                pop.sourceView = view
                pop.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
                pop.permittedArrowDirections = []
            }
            top.present(sheet, animated: true)
        }

        private static func topController(from root: UIViewController?) -> UIViewController? {
            var current = root
            while let next = current?.presentedViewController { current = next }
            return current
        }

        // Links that leave the app (target=_blank or other hosts) open in Safari.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url { UIApplication.shared.open(url) }
            return nil
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url,
               url.host != LocalCodeWebRoot.appURL.host {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            showOffline(webView)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            showOffline(webView)
        }

        private func showOffline(_ webView: WKWebView) {
            let html = """
            <meta name="viewport" content="width=device-width,initial-scale=1">
            <body style="font-family:-apple-system;display:flex;flex-direction:column;align-items:center;justify-content:center;height:90vh;color:#888;background:transparent">
            <h3>No connection</h3><p>Check your internet and try again.</p>
            <button onclick="location.href='\(LocalCodeWebRoot.appURL.absoluteString)'" style="font-size:17px;padding:10px 22px;border-radius:20px;border:0;background:#D97757;color:#fff">Retry</button></body>
            """
            webView.loadHTMLString(html, baseURL: nil)
        }

        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) {
            guard let top = Self.topController(from: webView.window?.rootViewController) else { completionHandler(); return }
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
            top.present(alert, animated: true)
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) {
            guard let top = Self.topController(from: webView.window?.rootViewController) else { completionHandler(false); return }
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
            top.present(alert, animated: true)
        }
    }
}
