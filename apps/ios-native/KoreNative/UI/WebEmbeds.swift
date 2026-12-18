import UIKit
import WebKit

/// The live cards of a note: a Mermaid diagram, a snippet of HTML, a framed
/// page. Each is a web view laid over the room its paragraph keeps for the
/// card (the fragment draws the backdrop), in the text view's own
/// coordinates so it scrolls with the text. A diagram draws with Pele (MIT,
/// from Obsidian, the same renderer as the Tauri app) from a script bundled
/// with the app, so it needs no network, and a ` ```math ` block with KaTeX
/// (MIT, what Tauri's editor uses) the same way; HTML and pages run in a view with
/// no access to the app, and a link in them opens in the browser.
final class WebEmbeds: NSObject {
    weak var host: NoteTextView?
    /// Main thread: a diagram reported its height; the editor lays out again.
    var onHeight: ((String, CGFloat) -> Void)?

    /// The heights diagrams measured, by card key.
    private(set) static var heights: [String: CGFloat] = [:]

    /// Makes a collection fence's live card (the editor knows the vault);
    /// the card reports its height through the closure it is given.
    var makeCollection: ((CollectionFence, @escaping (CGFloat) -> Void) -> any LiveCard)?
    /// Makes an embedded base's card (`![[X.base#View]]`).
    var makeBase: ((String, String?, @escaping (CGFloat) -> Void) -> any LiveCard)?

    private var cards: [String: any LiveCard] = [:]
    /// The live cards of the text on screen and around it (`searched`),
    /// found again when the text changes or the page scrolls past them.
    private var specs: [(location: Int, block: EmbedBlock)] = []
    private var searched: NSRange?

    func textChanged() { searched = nil }

    /// True when `point` (in the text view) is on a live card.
    func contains(_ point: CGPoint) -> Bool {
        cards.values.contains { $0.frame.contains(point) }
    }

    /// Puts each live card where its paragraph draws it; makes the cards
    /// near the page and drops the ones whose text is gone.
    func place() {
        guard let host, let layout = host.textLayoutManager, let content = layout.textContentManager,
              let near = host.textOnScreen(around: MarkdownStyler.slice) else { return }
        if near != searched {
            searched = near
            specs = []
            host.textStorage.enumerateAttribute(.koreBlock, in: near) { value, range, _ in
                if let block = value as? EmbedBlock, block.web != nil { self.specs.append((range.location, block)) }
            }
        }
        var live: Set<String> = []
        let visible = CGRect(x: 0, y: host.contentOffset.y - host.bounds.height, width: host.bounds.width, height: host.bounds.height * 3)
        for (location, block) in specs {
            guard let spec = block.web,
                  let start = content.location(content.documentRange.location, offsetBy: location),
                  let fragment = layout.textLayoutFragment(for: start) else { continue }
            let origin = fragment.layoutFragmentFrame.origin
            let frame = CGRect(
                x: host.textContainerInset.left + host.textContainer.lineFragmentPadding,
                y: host.textContainerInset.top + origin.y + Tokens.space1,
                width: block.size.width, height: block.size.height)
            guard frame.intersects(visible) else { continue }
            live.insert(spec.key)
            let card = cards[spec.key] ?? makeCard(spec)
            if card.superview == nil { host.addSubview(card) }
            if card.frame != frame { card.frame = frame }
        }
        for (key, card) in cards where !live.contains(key) {
            card.removeFromSuperview()
            card.stop()
            cards[key] = nil
        }
    }

    func tearDown() {
        cards.values.forEach { $0.removeFromSuperview(); $0.stop() }
        cards = [:]
    }

    private func makeCard(_ spec: WebSpec) -> any LiveCard {
        let measured: (String, CGFloat) -> Void = { [weak self] key, height in
            guard Self.heights[key] != height else { return }
            Self.heights[key] = height
            self?.onHeight?(key, height)
        }
        let card: any LiveCard
        if case .media(let url, let video, let title) = spec.source {
            card = MediaCard(url: url, video: video, title: title) { measured(spec.key, $0) }
        } else if case .collection(let fence) = spec.source, let makeCollection {
            card = makeCollection(fence) { measured(spec.key, $0) }
        } else if case .base(let target, let view) = spec.source, let makeBase {
            card = makeBase(target, view) { measured(spec.key, $0) }
        } else {
            let web = WebCard(spec: spec)
            web.onHeight = measured
            card = web
        }
        cards[spec.key] = card
        return card
    }
}

/// A view laid over a card's room in the text: a web card or a collection.
protocol LiveCard: UIView {
    func stop()
}

/// One web view with rounded corners, the page's colours and a way to
/// report its content height.
final class WebCard: UIView, LiveCard, WKNavigationDelegate, WKScriptMessageHandler {
    let spec: WebSpec
    var onHeight: ((String, CGFloat) -> Void)?
    private let web: WKWebView

    /// Pele's script, read once.
    private static let pele: String = {
        Bundle.main.url(forResource: "pele.global", withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }()

    /// KaTeX's script, read once.
    private static let katex: String = {
        Bundle.main.url(forResource: "katex.min", withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }()

    init(spec: WebSpec) {
        self.spec = spec
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: .zero, configuration: config)
        super.init(frame: .zero)
        layer.cornerRadius = Tokens.radiusXl
        layer.cornerCurve = .continuous
        clipsToBounds = true
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        // The card is as tall as its content; the page scrolls, not the card.
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        web.navigationDelegate = self
        web.frame = bounds
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(web)
        web.configuration.userContentController.add(WeakHandler(self), name: "size")
        load()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func stop() {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "size")
        web.stopLoading()
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        switch spec.source {
        case .mermaid: web.evaluateJavaScript("document.documentElement.style.cssText = \(Self.quoted(Self.variables(traitCollection)));")
        case .math where traitCollection.hasDifferentColorAppearance(comparedTo: previous): load()
        default: break
        }
    }

    // MARK: Content

    private func load() {
        switch spec.source {
        case .page(let address):
            if let url = URL(string: address) { web.load(URLRequest(url: url)) }
        case .html(let html):
            web.loadHTMLString(Self.document(body: html, traits: traitCollection), baseURL: nil)
        case .mermaid(let source):
            web.loadHTMLString(Self.diagram(source, traits: traitCollection), baseURL: nil)
        case .math(let source):
            web.loadHTMLString(Self.formula(source, traits: traitCollection), baseURL: nil)
        case .collection, .base, .media:
            break
        }
    }

    private static func hex(_ color: UIColor, _ traits: UITraitCollection) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
        // The surface steps and the rule are the ink at a few percent: keep the alpha.
        return a >= 1 ? String(format: "#%02X%02X%02X", Int(r * 255 + 0.5), Int(g * 255 + 0.5), Int(b * 255 + 0.5))
            : String(format: "rgba(%d, %d, %d, %.3f)", Int(r * 255 + 0.5), Int(g * 255 + 0.5), Int(b * 255 + 0.5), a)
    }

    /// Kore's tokens as Pele's variables, for the appearance in force.
    private static func variables(_ traits: UITraitCollection) -> String {
        [
            "--pele-bg": hex(Tokens.surface, traits), "--pele-fg": hex(Tokens.text, traits), "--pele-muted": hex(Tokens.textMuted, traits),
            "--pele-line": hex(Tokens.textMuted, traits), "--pele-surface": hex(Tokens.surfaceActive, traits),
            "--pele-surface-alt": hex(Tokens.surface, traits), "--pele-border": hex(Tokens.rule, traits),
            "--pele-accent": hex(Tokens.accent, traits), "--pele-font": "-apple-system, system-ui, sans-serif",
        ].map { "\($0.key): \($0.value);" }.sorted().joined(separator: " ")
    }

    /// A JavaScript string literal.
    private static func quoted(_ s: String) -> String {
        (try? String(data: JSONSerialization.data(withJSONObject: [s], options: [.fragmentsAllowed]), encoding: .utf8))
            .map { String($0.dropFirst().dropLast()) } ?? "\"\""
    }

    private static func diagram(_ source: String, traits: UITraitCollection) -> String {
        """
        <!doctype html><html style="\(variables(traits))"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        :root { color-scheme: light dark; }
        html, body { margin: 0; background: transparent; }
        #d { padding: 12px; box-sizing: border-box; overflow-x: auto; }
        #d svg { max-width: 100%; height: auto; }
        html body .pele, html body #d { \(variables(traits)) }
        </style><script>\(pele)</script></head>
        <body><div id="d"></div><script>
        var host = document.getElementById('d');
        try { pele.mount(host, \(quoted(source)), { links: false, images: false, zoom: false }); }
        catch (e) { host.textContent = String(e && e.message || e); host.style.cssText += 'font: 14px -apple-system; color: var(--pele-muted);'; }
        function report() { webkit.messageHandlers.size.postMessage(Math.ceil(host.getBoundingClientRect().height)); }
        new ResizeObserver(report).observe(host); report();
        </script></body></html>
        """
    }

    /// A formula as Tauri draws it: KaTeX's MathML, which needs neither its
    /// stylesheet nor its fonts; a mistake in it shows in red.
    private static func formula(_ source: String, traits: UITraitCollection) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        :root { color-scheme: light dark; }
        html, body { margin: 0; background: transparent; }
        #f { padding: \(Tokens.space3)px; box-sizing: border-box; overflow-x: auto; font: \(Tokens.bodySize)px -apple-system, system-ui, sans-serif; color: \(hex(Tokens.text, traits)); }
        </style><script>\(katex)</script></head>
        <body><div id="f"></div><script>
        var host = document.getElementById('f');
        try { katex.render(\(quoted(source)), host, { displayMode: true, throwOnError: false, output: 'mathml', errorColor: '\(hex(Tokens.destructive, traits))' }); }
        catch (e) { host.textContent = String(e); }
        function report() { webkit.messageHandlers.size.postMessage(Math.ceil(host.getBoundingClientRect().height)); }
        new ResizeObserver(report).observe(host); report();
        </script></body></html>
        """
    }

    private static func document(body: String, traits: UITraitCollection) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        :root { color-scheme: light dark; }
        body { margin: 0; font: 15px -apple-system, system-ui, sans-serif; color: \(hex(Tokens.text, traits)); background: transparent; }
        iframe { border: 0; max-width: 100%; }
        </style></head><body>\(body)</body></html>
        """
    }

    // MARK: Delegates

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let height = message.body as? Double, height > 0 else { return }
        onHeight?(spec.key, CGFloat(height))
    }

    /// A tapped link leaves for the browser; the card never navigates away.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.navigationType == .linkActivated, let url = action.request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
        } else {
            decisionHandler(.allow)
        }
    }
}

/// Lets the web view's script handler reach the card without keeping it alive.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
