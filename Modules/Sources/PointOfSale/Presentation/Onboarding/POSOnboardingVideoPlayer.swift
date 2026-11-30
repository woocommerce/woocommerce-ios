import Foundation
import WebKit

/// Keeps YouTube's privacy-enhanced embed of the POS sale video loaded while the onboarding guide is open,
/// so the video starts without waiting for YouTube's player when the merchant taps play.
/// Opening youtube.com in Safari shows a cookie consent banner over the video in some regions; the embed doesn't.
@MainActor
final class POSOnboardingVideoPlayer: NSObject {
    private let embedURL: URL
    private var loadedWebView: WKWebView?

    init(embedURL: URL) {
        self.embedURL = embedURL
    }

    var webView: WKWebView {
        if let loadedWebView {
            return loadedWebView
        }
        let webView = makeWebView()
        loadedWebView = webView
        return webView
    }

    func preload() {
        _ = webView
    }

    /// Stops the video by loading the player again, which also retries a load that failed, e.g. while offline.
    func stop() {
        guard let loadedWebView else {
            return
        }
        loadPage(in: loadedWebView)
    }

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        // Nothing from the player needs to outlive the guide.
        configuration.websiteDataStore = .nonPersistent()

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.navigationDelegate = self
        loadPage(in: webView)
        return webView
    }

    private func loadPage(in webView: WKWebView) {
        // YouTube refuses to play embeds without a referrer (player error 153), so the page needs an https origin.
        webView.loadHTMLString(html, baseURL: Self.originURL)
    }

    private static var originURL: URL? {
        URL(string: "https://\(Bundle.main.bundleIdentifier ?? "com.automattic.woocommerce")")
    }

    private var html: String {
        """
        <!DOCTYPE html>
        <html>
        <head>
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html, body { margin: 0; height: 100%; background: #000; } iframe { border: 0; width: 100%; height: 100%; }</style>
        </head>
        <body>
        <iframe src="\(embedURL.absoluteString)"
                allow="encrypted-media; picture-in-picture; fullscreen"
                referrerpolicy="strict-origin-when-cross-origin"
                allowfullscreen></iframe>
        </body>
        </html>
        """
    }
}

extension POSOnboardingVideoPlayer: WKNavigationDelegate {
    /// Keeps the merchant in the player: links in it (the YouTube logo, the title) would load youtube.com,
    /// which brings back the cookie banner the embed avoids.
    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        let isMainFrameLink = navigationAction.navigationType == .linkActivated && navigationAction.targetFrame?.isMainFrame != false
        decisionHandler(isMainFrameLink ? .cancel : .allow)
    }

    /// iOS can end the web content process, e.g. while the app is in the background, which leaves the player blank.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loadPage(in: webView)
    }
}
