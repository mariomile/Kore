import AppKit
import SwiftUI
import WebKit

/// The row an ` ```embed ` stands as while it loads nothing (Tauri's
/// embedded-media.tsx and embedded-html-frame.tsx): a tile with the glyph,
/// a muted line, and Show when there is something to show. A press on the
/// row outside Show puts the caret in the fence, which shows it as typed.
struct MacEmbedNotice: View {
    let icon: String
    var eyebrow: String? = nil
    var title: String? = nil
    let caption: String
    var show: (() -> Void)? = nil
    let edit: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            KoreIcon(name: icon, size: 16).foregroundStyle(MacTokens.textMuted)
                .frame(width: MacTokens.space8, height: MacTokens.space8)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(MacTokens.surface))
            VStack(alignment: .leading, spacing: 0) {
                if let eyebrow {
                    Text(eyebrow.uppercased()).font(MacTokens.meta.weight(.medium)).tracking(0.4).foregroundStyle(MacTokens.textMuted)
                }
                if let title { Text(title).font(MacTokens.headline).foregroundStyle(MacTokens.text).lineLimit(1) }
                Text(caption).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textMuted).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let show {
                Button(action: show) {
                    Text("Show").font(MacTokens.control.weight(.medium)).foregroundStyle(MacTokens.text)
                        .padding(.horizontal, MacTokens.space3).frame(height: MacTokens.rowSingle)
                        .background(Capsule().fill(hovering ? MacTokens.surfaceActive : .clear)).contentShape(Capsule())
                }
                .buttonStyle(.korePlain)
                .onPointer { hovering = $0 }
            }
        }
        .padding(.horizontal, MacTokens.space3)
        .frame(maxWidth: .infinity, minHeight: MacEmbedBlock.noticeHeight, maxHeight: MacEmbedBlock.noticeHeight)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceHover))
        .contentShape(Rectangle())
        .onTapGesture(perform: edit)
        .accessibilityElement(children: .contain)
    }

    /// A private note's embed: nothing remote may render.
    static func locked(edit: @escaping () -> Void) -> MacEmbedNotice {
        MacEmbedNotice(icon: "Lock", caption: "Remote embeds are disabled for private notes.", edit: edit)
    }
}

/// A card that may hold something worth keeping (a page, a player): while it
/// does, scrolling it away hides it instead of throwing it away.
@MainActor protocol MacKeptCard: NSView {
    var isKept: Bool { get }
}

/// An ` ```embed ` of raw HTML or a pasted `<iframe>`: the row until Show,
/// then a web view that keeps nothing and cannot reach the app. The markup
/// has no base URL: an opaque origin, as Tauri's frame without
/// `allow-same-origin`. The iframe's page runs in a sandboxed frame of its
/// own origin (`WebEmbedPage.frame`). A link clicked in either opens in the
/// browser; their own scripts stay in the frame, as in Tauri's. Show holds
/// for this card while its note is open: a note opened again asks again.
final class MacFrameCard: NSView, WKNavigationDelegate, MacKeptCard {
    private let block: MacEmbedBlock
    private let edit: () -> Void
    /// Show was pressed: the card's line takes the frame's height.
    private let onShow: (CGFloat) -> Void
    private var content: NSView?

    init(block: MacEmbedBlock, edit: @escaping () -> Void, onShow: @escaping (CGFloat) -> Void) {
        self.block = block
        self.edit = edit
        self.onShow = onShow
        super.init(frame: .zero)
        if block.shown { showFrame() } else { showRow() }
        // The note turned private: the page goes at once, in a hidden tab too.
        block.onWithdraw = { [weak self] in self?.showRow() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// Shown markup holds what the person did in it. An iframe's page goes
    /// when scrolled away and loads again on the way back, as the iPhone's:
    /// no video plays on out of sight.
    var isKept: Bool { block.shown && iframe == nil }

    override func layout() {
        super.layout()
        content?.frame = bounds
    }

    override func removeFromSuperview() {
        super.removeFromSuperview()
        (content as? WKWebView)?.stopLoading()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if let web = content as? MacSurfaceWebView { ink(web) }
    }

    /// The iframe the card stands for; nil for raw HTML.
    private var iframe: EmbedSyntax.Iframe? { if case .page(let frame) = block.kind { frame } else { nil } }

    private func showRow() {
        let show: () -> Void = { [weak self] in self?.show() }
        if let iframe {
            let row = MacEmbedNotice(icon: "Globe", title: iframe.name, caption: "Embedded page. Nothing loads until you open it.", show: show, edit: edit)
            place(NSHostingView(rootView: row.contextMenu {
                Button("Open in browser") { if let url = URL(string: iframe.url) { NSWorkspace.shared.open(url) } }
            }))
        } else {
            place(NSHostingView(rootView: MacEmbedNotice(icon: "Layers", eyebrow: "HTML embed", caption: "Runs in a sandboxed frame. Nothing loads until you show it.", show: show, edit: edit)))
        }
    }

    private func show() {
        block.show()
        showFrame()
        onShow(iframe?.height(in: bounds.width) ?? MacEmbedBlock.htmlFrameHeight)
    }

    private func showFrame() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.isElementFullscreenEnabled = iframe != nil
        let diag = UserDefaults.standard.integer(forKey: "kore.diag.frame")
        var start = bounds
        if diag == 7 { start.size.height = 320 }
        let web: WKWebView = diag == 2 || diag == 8 ? MacPageWebView(frame: start, configuration: config) : MacSurfaceWebView(frame: start, configuration: config)
        if diag == 1 { web.alphaValue = 1 }
        web.navigationDelegate = self
        web.wantsLayer = true
        if diag != 4, diag != 8 {
            web.layer?.cornerRadius = MacTokens.radiusXl
            web.layer?.masksToBounds = true
        }
        web.setAccessibilityLabel(iframe?.name ?? "HTML embed")
        place(web)
        (web as? MacSurfaceWebView)?.takeSurface(css(.surface), under: MacTokens.ns(.surface))
        if let iframe {
            var html = WebEmbedPage.frame(url: iframe.url, title: iframe.name)
            if diag == 3 || diag == 8, let from = html.range(of: "sandbox=\""), let to = html.range(of: "\"", range: from.upperBound..<html.endIndex) {
                html.removeSubrange(from.lowerBound..<to.upperBound)
            }
            if diag == 5 || diag == 8 {
                html = html.replacingOccurrences(of: ":root { color-scheme: light dark; }", with: "").replacingOccurrences(of: "background: transparent", with: "background: #abc")
            }
            if diag == 6 { DispatchQueue.main.asyncAfter(deadline: .now() + 6) { web.setFrameSize(NSSize(width: web.frame.width, height: web.frame.height - 1)) } }
            web.loadHTMLString(html, baseURL: WebEmbedPage.videoOrigin)
        } else {
            web.loadHTMLString(WebEmbedPage.html(block.body, fontSize: MacMarkdownStyler.bodySize, text: css(.text)), baseURL: nil)
        }
    }

    private func place(_ view: NSView) {
        content?.removeFromSuperview()
        view.frame = bounds
        addSubview(view)
        content = view
    }

    /// The theme's ink in place: a reload would lose what the widget holds.
    private func ink(_ web: MacSurfaceWebView) {
        web.evaluateJavaScript(WebEmbedPage.ink(css(.text)), completionHandler: nil)
        web.takeSurface(css(.surface), under: MacTokens.ns(.surface))
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { (webView as? MacSurfaceWebView)?.showPage() }

    /// The theme may have changed (or the card joined its window) while it loaded.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let web = webView as? MacSurfaceWebView { ink(web) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = WebEmbedPage.pressedLink(action) {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
        } else {
            decisionHandler(.allow)
        }
    }
}
