import Foundation
import WebKit

/// Keeps YouTube's privacy-enhanced embed of the POS sale video loaded while the onboarding guide is open,
/// so the video starts without waiting for YouTube's player when the merchant taps Learn more.
/// Opening youtube.com in Safari shows a cookie consent banner over the video in some regions; the embed doesn't.
@MainActor
final class POSOnboardingVideoPlayer: NSObject {
    private let embedURL: URL
    private var loadedWebView: WKWebView?
    private var isPageLoaded = false
    private var wantsToPlay = false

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

    /// Plays as soon as YouTube's player is ready, if it isn't yet.
    func play() {
        preload()
        wantsToPlay = true
        runPageScript("play();")
    }

    func pause() {
        wantsToPlay = false
        runPageScript("pause();")
    }

    /// The page's functions don't exist until it loads, so `didFinish` replays a play request made before that.
    private func runPageScript(_ script: String) {
        guard isPageLoaded else {
            return
        }
        loadedWebView?.evaluateJavaScript(script, completionHandler: nil)
    }

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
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
        isPageLoaded = false
        // YouTube refuses to play embeds without a referrer (player error 153), so the page needs an https origin.
        webView.loadHTMLString(html, baseURL: Self.originURL)
    }

    private static var originURL: URL? {
        URL(string: "https://\(Bundle.main.bundleIdentifier ?? "com.automattic.woocommerce")")
    }

    /// The embed only accepts commands once its player is ready, and only reports that after the page says it's listening.
    /// This is the message protocol YouTube's IFrame API uses, without loading its script from youtube.com.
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
        <iframe id="player"
                src="\(embedURL.absoluteString)"
                allow="autoplay; encrypted-media; picture-in-picture; fullscreen"
                referrerpolicy="strict-origin-when-cross-origin"
                allowfullscreen></iframe>
        <script>
        var player = document.getElementById('player');
        var isReady = false;
        var wantsToPlay = false;
        var listening = null;
        var loadedAt = null;

        function post(message) {
            player.contentWindow.postMessage(JSON.stringify(message), '*');
        }
        function command(name) {
            post({ event: 'command', func: name, args: [] });
        }
        function play() {
            wantsToPlay = true;
            if (isReady) {
                command('playVideo');
            } else if (loadedAt !== null && Date.now() - loadedAt > 5000) {
                // The embed loaded but its player never answered, e.g. it loaded while offline: load it again.
                loadedAt = null;
                player.src = player.src;
            }
        }
        function pause() {
            wantsToPlay = false;
            if (isReady) { command('pauseVideo'); }
        }

        window.addEventListener('message', function (event) {
            if (event.source !== player.contentWindow) { return; }
            var data;
            try { data = JSON.parse(event.data); } catch (error) { return; }
            if (data.event === 'onReady') {
                isReady = true;
                clearInterval(listening);
                if (wantsToPlay) { command('playVideo'); }
            }
        });
        player.addEventListener('load', function () {
            loadedAt = Date.now();
            clearInterval(listening);
            var attempts = 0;
            listening = setInterval(function () {
                attempts += 1;
                if (attempts > 40) {
                    clearInterval(listening);
                    return;
                }
                post({ event: 'listening', id: 1, channel: 'widget' });
            }, 250);
        });
        </script>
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

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isPageLoaded = true
        if wantsToPlay {
            runPageScript("play();")
        }
    }

    /// iOS can end the web content process, e.g. while the app is in the background, which leaves the player blank.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loadPage(in: webView)
    }
}
