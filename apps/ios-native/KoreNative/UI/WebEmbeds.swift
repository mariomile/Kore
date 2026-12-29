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
///
/// A card drawn in the text (a Show row, a file, a page) has no view of its
/// own: a `DrawnCardButton` over it is what VoiceOver finds and presses.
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

    /// Does what a tap on the drawn card of the paragraph at the offset does.
    var press: ((EmbedBlock.Tap, Int) -> Void)?
    /// Opens or closes the fold with this key.
    var turn: ((String) -> Void)?
    /// True while blocks are being selected: their marks speak for the cards.
    var isSelecting: () -> Bool = { false }

    private var cards: [String: any LiveCard] = [:]
    /// The buttons over the drawn cards, by their paragraph's offset.
    private var buttons: [Int: DrawnCardButton] = [:]
    /// The live and pressable cards of the text on screen and around it (`searched`),
    /// found again when the text changes or the page scrolls past them.
    private var specs: [(location: Int, card: any DrawnCard)] = []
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
            for key in [NSAttributedString.Key.koreBlock, .korePage] {
                host.textStorage.enumerateAttribute(key, in: near) { value, range, _ in
                    if let card = value as? any DrawnCard, (card as? EmbedBlock)?.web != nil || card.spoken != nil { self.specs.append((range.location, card)) }
                }
            }
        }
        var live: Set<String> = []
        var pressable: Set<Int> = []
        let selecting = isSelecting()
        let visible = CGRect(x: 0, y: host.contentOffset.y - host.bounds.height, width: host.bounds.width, height: host.bounds.height * 3)
        for (location, drawn) in specs {
            guard let start = content.location(content.documentRange.location, offsetBy: location),
                  let fragment = layout.textLayoutFragment(for: start) as? MarkerFragment, let place = fragment.blockFrame else { continue }
            let origin = fragment.layoutFragmentFrame.origin
            let frame = place.offsetBy(dx: host.textContainerInset.left + origin.x, dy: host.textContainerInset.top + origin.y)
            guard frame.intersects(visible) else { continue }
            guard let spec = (drawn as? EmbedBlock)?.web else {
                guard !selecting else { continue }
                pressable.insert(location)
                cover(drawn, fold: fragment.fold, at: location, frame: frame, in: host)
                continue
            }
            live.insert(spec.key)
            let card = cards[spec.key] ?? makeCard(spec)
            (card as? CollectionCard)?.location = location
            if card.superview == nil { host.addSubview(card) }
            if card.frame != frame { card.frame = frame }
            if card.isHidden { card.isHidden = false }
        }
        for (key, card) in cards where !live.contains(key) {
            // A running HTML embed scrolled away keeps what it holds, out of sight.
            if (card as? WebCard)?.holdsState == true, holds(key, in: host.textStorage) { card.isHidden = true; continue }
            card.removeFromSuperview()
            card.stop()
            cards[key] = nil
        }
        for (location, button) in buttons where !pressable.contains(location) {
            button.removeFromSuperview()
            buttons[location] = nil
        }
    }

    /// Puts the drawn card's button over it.
    private func cover(_ card: any DrawnCard, fold: FoldMark?, at location: Int, frame: CGRect, in host: NoteTextView) {
        let button = buttons[location] ?? DrawnCardButton()
        if button.superview == nil {
            buttons[location] = button
            host.addSubview(button)
        }
        if button.frame != frame { button.frame = frame }
        guard button.card !== card else { return }
        button.card = card
        button.onPress = { [weak self] in
            guard let tap = card.tap else { return }
            self?.press?(tap, location)
        }
        button.accessibilityCustomActions = fold.map { fold in
            [UIAccessibilityCustomAction(name: fold.folded ? "Expand page" : "Collapse page") { [weak self] _ in
                self?.turn?(fold.key)
                return true
            }]
        }
    }

    /// True while a line anywhere in the note stands for the card.
    private func holds(_ key: String, in storage: NSTextStorage) -> Bool {
        var found = false
        storage.enumerateAttribute(.koreBlock, in: NSRange(location: 0, length: storage.length)) { value, _, stop in
            guard (value as? EmbedBlock)?.web?.key == key else { return }
            found = true
            stop.pointee = true
        }
        return found
    }

    func tearDown() {
        cards.values.forEach { $0.removeFromSuperview(); $0.stop() }
        cards = [:]
        buttons.values.forEach { $0.removeFromSuperview() }
        buttons = [:]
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
            if web.holdsState { web.onHeight = { [weak self, weak web] _, _ in web.map { self?.resize($0, measured) } } }
            card = web
        }
        cards[spec.key] = card
        return card
    }

    /// A widget may change height at any time, above what is being read too.
    /// The page can't hold its place under a finger: there it waits for the
    /// scroll to end.
    private func resize(_ card: WebCard, _ measured: @escaping (String, CGFloat) -> Void) {
        guard let host, let height = card.fittedHeight else { return }
        guard host.isScrolling else { return host.keepingPlace { measured(card.spec.key, height) } }
        guard card.frame.maxY <= host.contentOffset.y + host.adjustedContentInset.top else { return measured(card.spec.key, height) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self, weak card] in card.map { self?.resize($0, measured) } }
    }

    /// Show starts the embed over: its page is measured again.
    static func forget(_ key: String) { heights[key] = nil }
}

/// What VoiceOver, Voice Control and Switch Control press on a card that is
/// only drawn. A finger's tap goes through it to the page, as with `BlockMark`.
final class DrawnCardButton: UIView {
    var onPress: (() -> Void)?
    var card: (any DrawnCard)? {
        didSet {
            accessibilityLabel = card?.spoken?.label
            accessibilityValue = card?.spoken?.value
        }
    }

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityIdentifier = "embed-card"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func accessibilityActivate() -> Bool {
        onPress?()
        return true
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
    /// An HTML embed's: the card is as tall as the markup.
    private var sizer: HTMLCardSizer?
    private(set) var fittedHeight: CGFloat?
    /// Markup the person chose to run: a reload would start it over.
    var holdsState: Bool { if case .html = spec.source { true } else { false } }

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
        // The card is as tall as its content; the page scrolls, not the card
        // (but for an HTML embed longer than its card may be, `fitted`).
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        web.navigationDelegate = self
        web.frame = bounds
        addSubview(web)
        if case .html = spec.source {
            // Out of sight, over the drawn row, until it is measured.
            web.alpha = 0
            web.scrollView.contentInsetAdjustmentBehavior = .never
            sizer = HTMLCardSizer(web, viewport: { [weak self] in self?.window?.bounds.height }) { [weak self] in self?.fitted($0, scrolls: $1) }
        } else {
            web.configuration.userContentController.add(WebEmbedPage.WeakMessages(self), name: WebEmbedPage.sizeHandler)
        }
        load()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        web.frame = sizer?.pageFrame(in: bounds) ?? bounds
    }

    private func fitted(_ height: CGFloat, scrolls: Bool) {
        let isNew = scrolls && !web.scrollView.isScrollEnabled
        web.scrollView.isScrollEnabled = scrolls
        web.alpha = 1
        fittedHeight = height
        setNeedsLayout()
        onHeight?(spec.key, height)
        // The bar shows for a moment that there is more under the edge.
        if isNew { web.scrollView.flashScrollIndicators() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func stop() {
        web.configuration.userContentController.removeScriptMessageHandler(forName: WebEmbedPage.sizeHandler)
        web.stopLoading()
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        switch spec.source {
        case .mermaid: web.evaluateJavaScript(WebEmbedPage.recolour(Self.variables(traitCollection)))
        case .math where traitCollection.hasDifferentColorAppearance(comparedTo: previous): load()
        case .html: ink()
        default: break
        }
    }

    // MARK: Content

    /// An HTML embed takes the theme's ink in place: a reload would lose what the widget holds.
    private func ink() {
        web.evaluateJavaScript(WebEmbedPage.ink(Self.hex(Tokens.text, traitCollection)))
    }

    private func load() {
        switch spec.source {
        case .page(let frame):
            web.loadHTMLString(WebEmbedPage.frame(url: frame.url, title: frame.name), baseURL: WebEmbedPage.videoOrigin)
        case .html(let html):
            web.loadHTMLString(WebEmbedPage.html(html, fontSize: 15, text: Self.hex(Tokens.text, traitCollection)), baseURL: nil)
        case .mermaid(let source):
            web.loadHTMLString(WebEmbedPage.diagram(source, variables: Self.variables(traitCollection), box: Self.diagramBox), baseURL: nil)
        case .math(let source):
            web.loadHTMLString(WebEmbedPage.formula(source, padding: Tokens.space3, fontSize: Tokens.bodySize, text: Self.hex(Tokens.text, traitCollection), error: Self.hex(Tokens.destructive, traitCollection)), baseURL: nil)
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
    private static func variables(_ traits: UITraitCollection) -> [String: String] {
        [
            "--pele-bg": hex(Tokens.surface, traits), "--pele-fg": hex(Tokens.text, traits), "--pele-muted": hex(Tokens.textMuted, traits),
            "--pele-line": hex(Tokens.textMuted, traits), "--pele-surface": hex(Tokens.surfaceActive, traits),
            "--pele-surface-alt": hex(Tokens.surface, traits), "--pele-border": hex(Tokens.rule, traits),
            "--pele-accent": hex(Tokens.accent, traits), "--pele-font": "-apple-system, system-ui, sans-serif",
        ]
    }

    /// The diagram's room on the card it is drawn on.
    private static let diagramBox = "#d { padding: 12px; box-sizing: border-box; overflow-x: auto; } #d svg { max-width: 100%; height: auto; }"

    // MARK: Delegates

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let height = message.body as? Double, height > 0 else { return }
        onHeight?(spec.key, CGFloat(height))
    }

    /// The theme may have changed (or the card joined its page) while it loaded.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if case .html = spec.source { ink() }
    }

    /// A tapped link leaves for the browser; the page's own scripts stay in the card.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = WebEmbedPage.pressedLink(action) {
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
        } else {
            decisionHandler(.allow)
        }
    }
}
