import AppKit
import WebKit

/// A ` ```mermaid ` or ` ```math ` fence drawn in the note, as Tauri draws
/// it (mermaid-diagram.tsx, `.kore-diagram`): the drawing straight on the
/// page, centred, in the theme's inks. The page is the iPhone's own
/// (`WebEmbedPage`: Pele and KaTeX bundled with the app, no network), laid
/// over the line the fence keeps for it. It reports its height, the fence's
/// line takes it, and a click on it shows the fence as typed, as Tauri's
/// does. The web view never takes the mouse: the page scrolls past it.
final class MacWebCard: NSView, WKScriptMessageHandler, WKNavigationDelegate {
    /// The room a card takes before it has measured itself.
    static let diagramHeight: CGFloat = 200
    static let formulaHeight: CGFloat = 80
    private let block: MacEmbedBlock
    private let edit: () -> Void
    /// Main thread: the drawing reported a new height.
    private let onHeight: (CGFloat) -> Void
    private let web: MacSurfaceWebView

    init(block: MacEmbedBlock, edit: @escaping () -> Void, onHeight: @escaping (CGFloat) -> Void) {
        self.block = block
        self.edit = edit
        self.onHeight = onHeight
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        web = MacSurfaceWebView(frame: .zero, configuration: config)
        super.init(frame: .zero)
        web.navigationDelegate = self
        web.autoresizingMask = [.width, .height]
        addSubview(web)
        web.configuration.userContentController.add(WebEmbedPage.WeakMessages(self), name: WebEmbedPage.sizeHandler)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(block.kind.isMath ? "Formula" : "Mermaid diagram")
        load()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        web.frame = bounds
    }

    override func removeFromSuperview() {
        super.removeFromSuperview()
        web.configuration.userContentController.removeScriptMessageHandler(forName: WebEmbedPage.sizeHandler)
        web.stopLoading()
    }

    // MARK: Mouse

    /// The card is one solid block: the web view under it never takes a click or a scroll.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, frame.contains(point) else { return nil }
        return self
    }

    override func mouseDown(with event: NSEvent) { edit() }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .iBeam) }

    // MARK: Appearance

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        // A diagram takes its new inks in place; a formula draws again.
        // The surface goes on after the inks, which replace the root's style.
        if !block.kind.isMath { web.evaluateJavaScript(WebEmbedPage.recolour(variables()), completionHandler: nil) }
        web.takeSurface(css(.surface), under: MacTokens.ns(.surface))
        if block.kind.isMath { load() }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { web.showPage() }

    private func load() {
        web.takeSurface(css(.surface), under: MacTokens.ns(.surface))
        let page = block.kind.isMath
            ? WebEmbedPage.formula(block.body, padding: MacTokens.space2, fontSize: MacMarkdownStyler.bodySize,
                                   text: css(.text), error: css(NSColor(MacTokens.destructive)))
            : WebEmbedPage.diagram(block.body, variables: variables(), box: Self.diagramBox)
        web.loadHTMLString(page, baseURL: nil)
    }

    /// Tauri's `.kore-diagram`: a little air above and below, the drawing centred.
    private static let diagramBox = """
        #d { padding: 4px 0; box-sizing: border-box; overflow-x: auto; }
        #d svg { display: block; max-width: 100%; height: auto; margin-inline: auto; }
        """

    /// Kore's inks as Pele's variables, as Tauri maps them (index.css `.kore-diagram`).
    private func variables() -> [String: String] {
        [
            "--pele-bg": css(.surface), "--pele-fg": css(.text), "--pele-muted": css(.textMuted),
            "--pele-line": css(.textSecondary), "--pele-surface": css(.surfaceActive),
            "--pele-surface-alt": css(.surfaceHover), "--pele-border": css(.textMuted),
            "--pele-accent": css(.accent), "--pele-critical": css(NSColor(MacTokens.destructive)), "--pele-error": css(NSColor(MacTokens.destructive)),
            "--pele-font": "-apple-system, system-ui, sans-serif",
        ]
    }


    // MARK: Height

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let reported = message.body as? Double, reported > 0 else { return }
        let height = CGFloat(reported)
        MacEmbedBlock.measured[block.key] = height
        // Against its own room: a twin with the same text may have measured first.
        guard block.height != height else { return }
        onHeight(height)
    }
}

/// A web view that lies on the note as if it were clear. It paints the note's
/// own surface instead: on macOS 27 a web view with `drawsBackground` off
/// draws nothing at all, its words and pictures included (2026-12-22).
class MacSurfaceWebView: WKWebView {
    override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        // Out of sight until its page starts: an empty web view is white, in the dark too.
        alphaValue = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Puts `css`, the note's surface, behind the page: the one that is
    /// loaded, and any page loaded after, from its first frame.
    func takeSurface(_ css: String, under color: NSColor) {
        let target = "document.documentElement.style.backgroundColor"
        let paint = "\(target) = \(WebEmbedPage.quoted(css));"
        let scripts = configuration.userContentController
        let others = scripts.userScripts.filter { !$0.source.hasPrefix(target) }
        scripts.removeAllUserScripts()
        others.forEach(scripts.addUserScript)
        scripts.addUserScript(WKUserScript(source: paint, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        evaluateJavaScript(paint, completionHandler: nil)
        underPageBackgroundColor = color
    }

    func showPage() { alphaValue = 1 }
}

private extension MacEmbedBlock.Kind {
    var isMath: Bool { if case .math = self { true } else { false } }
}

extension NSView {
    func css(_ ink: MacTokens.Ink) -> String { css(MacTokens.ns(ink)) }

    /// `color` as this view's appearance draws it, as a CSS colour (alpha kept).
    func css(_ color: NSColor) -> String {
        var resolved = color
        effectiveAppearance.performAsCurrentDrawingAppearance { resolved = color.usingColorSpace(.sRGB) ?? color }
        let r = Int(resolved.redComponent * 255 + 0.5), g = Int(resolved.greenComponent * 255 + 0.5), b = Int(resolved.blueComponent * 255 + 0.5)
        let a = resolved.alphaComponent
        return a >= 1 ? String(format: "#%02X%02X%02X", r, g, b) : String(format: "rgba(%d, %d, %d, %.3f)", r, g, b, a)
    }
}
