import SwiftUI
import WebKit

/// Kore's built-in browser (Tauri's browser-pane.tsx): one page session the
/// whole app shares, so a link opens where the last one left off. Back,
/// Forward, Reload, an address bar that also searches, Clip to today's note,
/// and Open in default browser. Settings > Writing > Browser picks the search
/// engine and whether web links in notes open here (Option-click does the
/// opposite).
@MainActor @Observable final class MacBrowser: NSObject, WKNavigationDelegate, WKUIDelegate {
    static let shared = MacBrowser()

    static let engineKey = "kore.browserSearchEngine"
    static let inAppKey = "kore.browserOpenLinksInApp"

    enum Engine: String, CaseIterable, Identifiable {
        case duckduckgo, google, bing

        var id: String { rawValue }

        var label: String {
            switch self {
            case .duckduckgo: "DuckDuckGo"
            case .google: "Google"
            case .bing: "Bing"
            }
        }

        var detail: String {
            switch self {
            case .duckduckgo: "Private search, the default"
            case .google: "google.com"
            case .bing: "bing.com"
            }
        }

        var home: String {
            switch self {
            case .duckduckgo: "https://duckduckgo.com/"
            case .google: "https://www.google.com/"
            case .bing: "https://www.bing.com/"
            }
        }

        func search(_ query: String) -> String {
            let prefix = switch self {
            case .duckduckgo: "https://duckduckgo.com/?q="
            case .google: "https://www.google.com/search?q="
            case .bing: "https://www.bing.com/search?q="
            }
            // encodeURIComponent's set.
            let kept = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
            return prefix + (query.addingPercentEncoding(withAllowedCharacters: kept) ?? query)
        }

        static var chosen: Engine { Engine(rawValue: UserDefaults.standard.string(forKey: engineKey) ?? "") ?? .duckduckgo }
    }

    /// Whether web links in notes open here (on by default, as Tauri's).
    static var opensLinks: Bool { UserDefaults.standard.object(forKey: inAppKey) as? Bool ?? true }

    /// The address the page is on, the page's title, and its history.
    private(set) var url: String?
    private(set) var title = ""
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var loading = false
    /// Why the last page did not load, until the next one does.
    private(set) var problem: String?

    @ObservationIgnored private var view: WKWebView?
    @ObservationIgnored private var watches: [NSKeyValueObservation] = []

    /// The web view, made on first use (its process starts only when the
    /// browser is opened).
    var webView: WKWebView {
        if let view { return view }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        view.allowsMagnification = true
        watches = [
            view.observe(\.url) { [weak self] web, _ in Task { @MainActor in self?.url = web.url?.absoluteString ?? self?.url } },
            view.observe(\.title) { [weak self] web, _ in Task { @MainActor in self?.title = web.title ?? "" } },
            view.observe(\.canGoBack) { [weak self] web, _ in Task { @MainActor in self?.canGoBack = web.canGoBack } },
            view.observe(\.canGoForward) { [weak self] web, _ in Task { @MainActor in self?.canGoForward = web.canGoForward } },
            view.observe(\.isLoading) { [weak self] web, _ in Task { @MainActor in self?.loading = web.isLoading } },
        ]
        self.view = view
        if url == nil { load(Engine.chosen.home) }
        return view
    }

    /// Address-bar text as a page to load (Tauri's normalizeAddress): a web
    /// address as it is, `kore.app` as https, any other scheme refused, the
    /// rest a search.
    static func address(_ raw: String, engine: Engine = .chosen) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.range(of: #"^https?://"#, options: [.regularExpression, .caseInsensitive]) != nil { return text }
        if text.range(of: #"^[a-z][a-z0-9+.-]*:"#, options: [.regularExpression, .caseInsensitive]) != nil { return nil }
        if text.rangeOfCharacter(from: .whitespaces) == nil, text.contains(".") { return "https://" + text }
        return engine.search(text)
    }

    func load(_ address: String) {
        guard let page = URL(string: address), ["http", "https"].contains(page.scheme?.lowercased()) else { return }
        url = address
        problem = nil
        webView.load(URLRequest(url: page))
    }

    func back() { view?.goBack() }
    func forward() { view?.goForward() }
    func reload() { view?.reload() }

    /// The page as a capture (Tauri's browser clip): its address, title and
    /// up to 20,000 characters of what it shows, through the capture inbox,
    /// so it lands under today's Links once and is enriched like the extension's.
    @discardableResult func clip() async -> Bool {
        guard let view, let vault = MacSession.current?.store?.vault else { return false }
        let script = "(() => { const text = document.body ? document.body.innerText : ''; return [location.href, document.title, text.slice(0, \(Self.clipMaxChars))] })()"
        let read = ((try? await view.evaluateJavaScript(script)) as? [String]).flatMap { $0.count == 3 ? $0 : nil }
        guard let page = read?.first ?? url, URL(string: page).map({ ["http", "https"].contains($0.scheme?.lowercased()) }) == true else { return false }
        do {
            try CaptureInbox.enqueue(url: page, title: read?[1] ?? title, contentText: read?[2] ?? "", source: "in-app-browser", in: vault)
        } catch {
            return false
        }
        CaptureImport.shared.run()
        return true
    }

    static let clipMaxChars = 20_000

    // MARK: WebKit

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let target = action.request.url, let scheme = target.scheme?.lowercased() else { return .cancel }
        if ["http", "https", "about", "blob", "data"].contains(scheme) { return .allow }
        // mailto:, an app's own link: its app opens it.
        if action.navigationType == .linkActivated { NSWorkspace.shared.open(target) }
        return .cancel
    }

    /// A link that asks for a new window opens here, in the one session.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let target = action.request.url { webView.load(URLRequest(url: target)) }
        return nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }

    private func failed(_ error: Error) {
        // A click that starts another page cancels this one: not a failure.
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        problem = error.localizedDescription
    }
}

/// Opening a web address from a note, Tauri's one rule (openExternalUrl): a
/// web page opens in Kore's browser when that is on, Option-click (`flip`)
/// does the opposite, and any other scheme goes to its own app.
extension MacSession {
    func openWeb(_ url: URL, flip: Bool = false) {
        let scheme = url.scheme?.lowercased() ?? ""
        guard !["javascript", "vbscript", "data", "blob", "about", "file"].contains(scheme) else { return }
        guard ["http", "https"].contains(scheme), MacBrowser.opensLinks != flip else {
            NSWorkspace.shared.open(url)
            return
        }
        MacBrowser.shared.load(url.absoluteString)
        go(.browser)
    }

    /// A link in Markdown the app shows to read (an answer, a preview, an
    /// embed): a note or a day opens here, also by its path as agents write
    /// it (PR 937); one outside the vault does nothing. The rest is the web's.
    func openReadLink(_ url: URL) {
        if let target = ReplyLinks.target(of: url) {
            // The note whose title the link shows; a day, a heading or a note
            // not made yet as the editor opens them.
            if MacMarkdownStyler.isoDay(target) == nil, !target.contains("#"), let note = store?.resolve(target) {
                go(.note(note.path))
            } else {
                openLink(target)
            }
        } else if let scheme = url.scheme, scheme.lowercased() != "file" {
            openWeb(url, flip: NSEvent.modifierFlags.contains(.option))
        } else if let store, let path = AnswerLinks.note(for: url.absoluteString, roots: [store.vault.root.path], resolve: { self.linkedNote($0)?.path }) {
            go(.note(path))
        }
    }
}

struct BrowserPage: View {
    @State private var browser = MacBrowser.shared
    @State private var typed = ""
    @State private var clipped = false
    @FocusState private var editing: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: MacTokens.space1) {
                StripButton(icon: "ArrowLeft", size: 14, help: "Back") { browser.back() }.disabled(!browser.canGoBack)
                StripButton(icon: "ArrowRight", size: 14, help: "Forward") { browser.forward() }.disabled(!browser.canGoForward)
                StripButton(icon: "Refresh", size: 14, help: "Reload") { browser.reload() }
                HStack(spacing: MacTokens.space2) {
                    KoreIcon(name: browser.url?.hasPrefix("https://") == false ? "Globe" : "Lock", size: 12).foregroundStyle(MacTokens.textMuted)
                    TextField("Search or enter address", text: $typed)
                        .textFieldStyle(.plain)
                        .font(MacTokens.font(MacTokens.textXs))
                        .focused($editing)
                        .onSubmit {
                            guard let page = MacBrowser.address(typed) else { return }
                            browser.load(page)
                            editing = false
                        }
                    if browser.loading { ProgressView().controlSize(.mini) }
                }
                .padding(.horizontal, MacTokens.space3)
                .frame(height: 28)
                .background(Capsule().fill(MacTokens.surfaceHover))
                .padding(.horizontal, MacTokens.space1)
                StripButton(icon: clipped ? "Check" : "Sym-bookmark", size: 14, help: "Clip to note: saves this page to today’s daily note") {
                    Task {
                        let saved = await browser.clip()
                        MacSession.current?.notify(saved ? "Clipped to today’s daily note" : "Could not clip the page", failed: !saved)
                        clipped = saved
                        try? await Task.sleep(for: .seconds(1.5))
                        clipped = false
                    }
                }
                .disabled(browser.url == nil)
                StripButton(icon: "ExternalLink", size: 14, help: "Open in default browser") {
                    if let page = URL(string: browser.url ?? MacBrowser.Engine.chosen.home) { NSWorkspace.shared.open(page) }
                }
            }
            .padding(.horizontal, NotesTable.inset - MacTokens.space2)
            .padding(.trailing, 20)
            .frame(height: MacTokens.pageBar)
            ZStack {
                BrowserView(view: browser.webView)
                if let problem = browser.problem {
                    EmptyState(icon: "Globe", title: "This page didn’t load", detail: problem)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(MacTokens.surface)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(MacTokens.surface)
            .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).strokeBorder(MacTokens.border).allowsHitTesting(false))
            .padding(.leading, NotesTable.inset)
            .padding(.trailing, 28)
            .padding(.bottom, MacTokens.space6)
        }
        .onAppear { typed = browser.url ?? "" }
        // Abandoned edits snap back to the page's real address.
        .onChange(of: browser.url) { _, now in if !editing { typed = now ?? "" } }
        .onChange(of: editing) { _, now in if !now { typed = browser.url ?? "" } }
    }
}

/// The shared web view, hosted where the browser page is. It moves between
/// hosts (a tab kept aside, the next one shown) without reloading.
private struct BrowserView: NSViewRepresentable {
    let view: WKWebView

    func makeNSView(context: Context) -> NSView {
        let host = NSView()
        attach(to: host)
        return host
    }

    func updateNSView(_ host: NSView, context: Context) {
        if view.superview !== host { attach(to: host) }
    }

    private func attach(to host: NSView) {
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            view.topAnchor.constraint(equalTo: host.topAnchor),
            view.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
    }
}
