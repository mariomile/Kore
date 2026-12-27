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

/// Draws a web page as a PDF, the same on the Mac and the iPhone: its top for
/// a card, or the whole of it. Its scripts are off. One page at a time, never
/// on screen.
@MainActor
final class WebPagePicture: NSObject, WKNavigationDelegate {
    // [DEBUG-share]
    static var steps: [String] = [], began = Date()
    static func step(_ name: String) { steps.append("\(name) \(String(format: "%.1f", Date().timeIntervalSince(began)))") }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { Self.step("provisional") }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { Self.step("commit") }
    private static let card = CGSize(width: 960, height: 600)
    /// A page waits for WebKit to start, which a busy machine does slowly: it
    /// was seen to take over half a minute. A card can do without its picture;
    /// a whole page is asked for by someone who waits for it, and WebKit says
    /// by itself when it fails.
    private static let limit: Duration = .seconds(15), wholeLimit: Duration = .seconds(60)
    private static var last: Task<Data, Error>?

    enum Failure: Error { case noSandbox, tooSlow, processEnded }

    private var loaded: CheckedContinuation<Void, Error>?

    /// The page's top as a one-page PDF.
    static func pdf(of html: String) async throws -> Data { try await draw(html, in: card, isWhole: false) }

    /// The whole page on one sheet, however long, as it lies in a view of `size`.
    static func sheet(of html: String, in size: CGSize) async throws -> Data { try await draw(html, in: size, isWhole: true) }

    private static func draw(_ html: String, in size: CGSize, isWhole: Bool) async throws -> Data {
        let before = last
        let turn = Task { () async throws -> Data in
            _ = await before?.result
            Self.step("turn whole=\(isWhole)")
            try Task.checkCancellation()
            return try await WebPagePicture().draw(html, in: size, isWhole: isWhole)
        }
        last = turn
        return try await withTaskCancellationHandler { try await turn.value } onCancel: { turn.cancel() }
    }

    private func draw(_ html: String, in size: CGSize, isWhole: Bool) async throws -> Data {
        guard let rules = await WebSandbox.blockEveryLoad() else { throw Failure.noSandbox }
        Self.step("rules")
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.userContentController.add(rules)
        let web = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: config)
        web.navigationDelegate = self
        let timeout = Task { [weak self] in
            try? await Task.sleep(for: isWhole ? Self.wholeLimit : Self.limit)
            self?.finish(.failure(Failure.tooSlow))
        }
        defer { timeout.cancel() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            loaded = continuation
            web.loadHTMLString(html, baseURL: nil)
            Self.step("asked")
        }
        Self.step("loaded")
        let part = WKPDFConfiguration()
        let whole = isWhole ? try await web.evaluateJavaScript(Self.whole) as? [Double] : nil
        part.rect = CGRect(origin: .zero, size: whole.map { CGSize(width: max(1, $0[0]), height: max(1, $0[1])) } ?? size)
        Self.step("measured")
        let made = try await web.pdf(configuration: part)
        Self.step("drawn")
        return made
    }

    /// How wide and how long the page is: past its window, or shorter than
    /// it, with no scroll bar to take room on a Mac that always shows them.
    /// Kore's own scripts run though the page's are off.
    private static let whole = """
        (() => {
          const root = document.documentElement
          root.style.setProperty('scrollbar-width', 'none', 'important')
          if (root.scrollHeight > innerHeight) return [root.scrollWidth, root.scrollHeight]
          const ends = [root, ...document.body.querySelectorAll('*')].map((part) => part.getBoundingClientRect().bottom)
          return [root.scrollWidth, Math.min(innerHeight, Math.ceil(ends.reduce((most, end) => Math.max(most, end), 0)))]
        })()
        """

    private func finish(_ result: Result<Void, Error>) {
        loaded?.resume(with: result)
        loaded = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(.success(())) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(.failure(Failure.processEnded)) }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url?.absoluteString == "about:blank" ? .allow : .cancel
    }
}
