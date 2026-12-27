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
/// Raw HTML is as tall as it draws (`HTMLCardSizer`); the row stays until
/// that is known, so the card opens once, at its own height.
final class MacFrameCard: NSView, WKNavigationDelegate, MacKeptCard {
    private let block: MacEmbedBlock
    private let edit: () -> Void
    /// The page is shown, or its markup changed height: the card's line takes it.
    private let onHeight: (CGFloat) -> Void
    private var row: NSView?
    private var page: MacFramePage?
    /// Raw HTML's: how tall its page draws.
    private var sizer: HTMLCardSizer?

    init(block: MacEmbedBlock, edit: @escaping () -> Void, onHeight: @escaping (CGFloat) -> Void) {
        self.block = block
        self.edit = edit
        self.onHeight = onHeight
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
        page?.frame = sizer?.pageFrame(in: bounds) ?? bounds
        row?.frame = bounds
    }

    override func removeFromSuperview() {
        super.removeFromSuperview()
        page?.stopLoading()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if let page { ink(page) }
    }

    /// The iframe the card stands for; nil for raw HTML.
    private var iframe: EmbedSyntax.Iframe? { if case .page(let frame) = block.kind { frame } else { nil } }

    private func showRow() {
        let show: () -> Void = { [weak self] in self?.show() }
        if let iframe {
            let row = MacEmbedNotice(icon: "Globe", title: iframe.name, caption: "Embedded page. Nothing loads until you open it.", show: show, edit: edit)
            place(row: NSHostingView(rootView: row.contextMenu {
                Button("Open in browser") { if let url = URL(string: iframe.url) { NSWorkspace.shared.open(url) } }
            }))
        } else {
            place(row: NSHostingView(rootView: MacEmbedNotice(icon: "Layers", eyebrow: "HTML embed", caption: "Runs in a sandboxed frame. Nothing loads until you show it.", show: show, edit: edit)))
        }
    }

    private func show() {
        guard !block.shown else { return }
        block.show()
        showFrame()
        if let iframe { onHeight(iframe.height(in: bounds.width)) }
    }

    private func showFrame() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.isElementFullscreenEnabled = iframe != nil
        let web = MacFramePage(frame: bounds, configuration: config)
        web.navigationDelegate = self
        web.wantsLayer = true
        web.layer?.cornerRadius = MacTokens.radiusXl
        web.layer?.masksToBounds = true
        web.setAccessibilityLabel(iframe?.name ?? "HTML embed")
        page = web
        addSubview(web, positioned: .below, relativeTo: row)
        web.takeSurface(css(.surface), under: MacTokens.ns(.surface))
        if let iframe {
            dropRow()
            web.loadHTMLString(WebEmbedPage.frame(url: iframe.url, title: iframe.name), baseURL: WebEmbedPage.videoOrigin)
        } else {
            sizer = HTMLCardSizer(web, viewport: { [weak self] in self?.window?.contentView?.bounds.height }) { [weak self] height, _ in self?.fitted(height) }
            web.askWheel()
            needsLayout = true
            web.loadHTMLString(WebEmbedPage.html(block.body, fontSize: MacMarkdownStyler.bodySize, text: css(.text)), baseURL: nil)
        }
    }

    private func fitted(_ height: CGFloat) {
        dropRow()
        page?.showPage()
        needsLayout = true
        guard let note = superview as? MacNoteTextView else { return onHeight(height) }
        note.keepingPlace(under: frame) { onHeight(height) }
    }

    private func dropRow() {
        row?.removeFromSuperview()
        row = nil
    }

    private func place(row view: NSView) {
        sizer = nil
        page?.stopLoading()
        page?.removeFromSuperview()
        page = nil
        dropRow()
        view.frame = bounds
        addSubview(view)
        row = view
    }

    /// The theme's ink in place: a reload would lose what the widget holds.
    private func ink(_ web: MacSurfaceWebView) {
        web.evaluateJavaScript(WebEmbedPage.ink(css(.text)), completionHandler: nil)
        web.takeSurface(css(.surface), under: MacTokens.ns(.surface))
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        // Raw HTML's shows once it is measured.
        if sizer == nil { page?.showPage() }
    }

    /// The theme may have changed (or the card joined its window) while it loaded.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let page { ink(page) }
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

/// The page of a shown embed. A web view takes every scroll over it, with
/// nothing to scroll too: the note stood still under the pointer. Raw HTML
/// is asked at the start of each scroll, and one nothing in it takes goes to
/// the note, from its first event.
final class MacFramePage: MacSurfaceWebView, WKScriptMessageHandler {
    private static let handler = "wheel"
    /// An answer comes within a frame or two; none comes from a page framed in the markup.
    private static let patience: TimeInterval = 0.2
    private enum Wheel { case page, note, asked([NSEvent]) }
    private var wheel = Wheel.page
    /// The page answers (raw HTML; an iframe's can't).
    private var isAsked = false

    /// Before the page loads: from then on it says who takes a scroll.
    func askWheel() {
        isAsked = true
        let page = configuration.userContentController
        page.add(WebEmbedPage.WeakMessages(self), contentWorld: .defaultClient, name: Self.handler)
        page.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
    }

    override func scrollWheel(with event: NSEvent) {
        guard isAsked else { return super.scrollWheel(with: event) }
        let isStep = event.phase.isEmpty && event.momentumPhase.isEmpty // a mouse's wheel has no gesture
        if event.phase.contains(.mayBegin) || event.phase.contains(.began) {
            wheel = .asked([])
        } else if isStep {
            if case .asked = wheel {} else { wheel = .asked([]) }
        }
        switch wheel {
        case .page: super.scrollWheel(with: event)
        case .note: nextResponder?.scrollWheel(with: event)
        case .asked(let events):
            wheel = .asked(events.filter { event.timestamp - $0.timestamp < Self.patience } + [event])
            super.scrollWheel(with: event)
        }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let taken = message.body as? Bool, case .asked(let events) = wheel else { return }
        wheel = taken ? .page : .note
        if !taken { events.forEach { nextResponder?.scrollWheel(with: $0) } }
    }

    /// Says of each wheel whether something in the page takes it.
    private static let script = """
        (function () {
          // Whether something under the pointer scrolls the wheel's way, or stands at that end.
          function scroller(event) {
            var sideways = Math.abs(event.deltaX) > Math.abs(event.deltaY), by = sideways ? event.deltaX : event.deltaY, atEnd = false;
            for (var at = event.target; at instanceof Element; at = at.parentElement) {
              var style = getComputedStyle(at), flow = sideways ? style.overflowX : style.overflowY;
              if (at === document.scrollingElement ? flow === 'hidden' : flow !== 'auto' && flow !== 'scroll') continue;
              var from = sideways ? at.scrollLeft : at.scrollTop;
              var room = sideways ? at.scrollWidth - at.clientWidth : at.scrollHeight - at.clientHeight;
              if (by > 0 ? from < room - 1 : from > 0) return 'moves';
              atEnd = atEnd || room > 1;
            }
            return atEnd ? 'atEnd' : 'none';
          }
          var scrolls = 0;
          addEventListener('scroll', function () { scrolls++; }, { capture: true, passive: true });
          addEventListener('wheel', function (event) {
            var found = scroller(event), before = scrolls;
            // Once the page's own listeners have run; at an end, once this very
            // wheel may have brought it there, as pages scroll before they tell.
            setTimeout(function () {
              webkit.messageHandlers.\(handler).postMessage(found === 'moves' || event.defaultPrevented || scrolls > before);
            }, found === 'atEnd' ? 40 : 0);
          }, { capture: true, passive: true });
        })();
        """
}
