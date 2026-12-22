import WebKit

/// A web page that reaches nothing outside its own text.
enum WebSandbox {
    /// Every load but the page's own document is blocked: no images, scripts,
    /// fonts, fetches or sockets from anywhere.
    private static let rules = #"[{"trigger":{"url-filter":".*","resource-type":["image","style-sheet","script","font","raw","svg-document","media","popup","ping","fetch","websocket","other"]},"action":{"type":"block"}}]"#

    @MainActor
    static func blockEveryLoad() async -> WKContentRuleList? {
        try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "kore-sandbox", encodedContentRuleList: rules)
    }
}

/// Draws the top of a web page for its card where Quick Look has no picture
/// of one (the iPhone). Its scripts are off. One page at a time, never on screen.
@MainActor
final class WebPagePicture: NSObject, WKNavigationDelegate {
    private static let size = CGSize(width: 960, height: 600)
    private static let limit: Duration = .seconds(5)
    private static var last: Task<Data?, Never>?

    private var loaded: CheckedContinuation<Bool, Never>?

    /// The page's top as a one-page PDF; nil when it does not load.
    static func pdf(of html: String) async -> Data? {
        let before = last
        let turn = Task { () -> Data? in
            _ = await before?.value
            guard !Task.isCancelled else { return nil }
            return await WebPagePicture().draw(html)
        }
        last = turn
        return await withTaskCancellationHandler { await turn.value } onCancel: { turn.cancel() }
    }

    private func draw(_ html: String) async -> Data? {
        guard let rules = await WebSandbox.blockEveryLoad() else { return nil }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.userContentController.add(rules)
        let web = WKWebView(frame: CGRect(origin: .zero, size: Self.size), configuration: config)
        web.navigationDelegate = self
        let timeout = Task { [weak self] in
            try? await Task.sleep(for: Self.limit)
            self?.finish(false)
        }
        defer { timeout.cancel() }
        let isLoaded = await withCheckedContinuation { continuation in
            loaded = continuation
            web.loadHTMLString(html, baseURL: nil)
        }
        guard isLoaded else { return nil }
        let top = WKPDFConfiguration()
        top.rect = CGRect(origin: .zero, size: Self.size)
        return try? await web.pdf(configuration: top)
    }

    private func finish(_ isLoaded: Bool) {
        loaded?.resume(returning: isLoaded)
        loaded = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(false) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(false) }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url?.absoluteString == "about:blank" ? .allow : .cancel
    }
}
