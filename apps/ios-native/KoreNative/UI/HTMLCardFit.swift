import WebKit

/// How tall a shown HTML embed stands: as its content, up to `cap`. The page
/// is measured in two rooms before the card opens: content that follows them
/// (a map as tall as the room it is given) has no height of its own, and
/// keeps `standard`.
struct HTMLCardFit {
    /// Tauri's frame (`h-96`): the first room, and the height of content with none.
    static let standard: CGFloat = 384
    /// The second room.
    static let probe: CGFloat = 584
    /// Under this the content is out of the page's flow, not short.
    private static let least: CGFloat = 8

    private var firstRoom: CGFloat?
    private var isFrameSized = false
    /// Times in a row the content of an open card went with its frame.
    private var followed = 0
    /// The card's height is known.
    private(set) var isOpen = false
    /// The room the page is measured in until then.
    var room: CGFloat { firstRoom == nil ? Self.standard : Self.probe }

    /// The card's height for `content`, measured in a `frame`. `share` is how
    /// much of the frame's own last change the content took. Nil before the
    /// page is measured in both rooms.
    mutating func height(content: CGFloat, frame: CGFloat, share: CGFloat, cap: CGFloat) -> CGFloat? {
        if !isOpen {
            guard frame > 0 else { return nil }
            guard let firstRoom else { self.firstRoom = frame; return nil }
            guard frame != firstRoom else { return nil }
        }
        if isOpen {
            // The frame's changes are small now: a line that lands in the same
            // moment looks like one of them, but not five times in a row.
            followed = share > 0.4 ? followed + 1 : 0
            if followed >= 5 { isFrameSized = true }
        } else {
            isFrameSized = share > 0.1
            isOpen = true
        }
        guard !isFrameSized, content.isFinite, content >= Self.least else { return Self.standard }
        return min(content, cap)
    }

    /// The page takes too long to answer: it opens in the standard room.
    mutating func open() { isOpen = true }
}

/// Measures the page of a shown HTML embed and says how tall its card
/// stands, on the iPhone and the Mac. Until then the card keeps the page out
/// of sight in `pageFrame`, and so opens once, at its own height. The script
/// runs in a world of its own: the markup's scripts can neither see nor speak
/// for it. Make it before the page loads.
@MainActor final class HTMLCardSizer: NSObject, WKScriptMessageHandler {
    private static let handler = "fit"
    private weak var web: WKWebView?
    private var fit = HTMLCardFit()
    private var told: (height: CGFloat, scrolls: Bool)?
    /// The height of the window: a card stands at most two thirds of it.
    private let viewport: () -> CGFloat?
    /// The card's new height, and whether some of the page is out of sight in it.
    private let onFit: (_ height: CGFloat, _ scrolls: Bool) -> Void
    var isFitted: Bool { fit.isOpen }

    init(_ web: WKWebView, viewport: @escaping () -> CGFloat?, onFit: @escaping (_ height: CGFloat, _ scrolls: Bool) -> Void) {
        self.web = web
        self.viewport = viewport
        self.onFit = onFit
        super.init()
        let page = web.configuration.userContentController
        page.add(WebEmbedPage.WeakMessages(self), contentWorld: .defaultClient, name: Self.handler)
        page.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
        // A page that never answers still opens.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, !isFitted else { return }
            fit.open()
            tell(HTMLCardFit.standard, scrolls: true)
        }
    }

    /// The page's place in its card.
    func pageFrame(in card: CGRect) -> CGRect {
        isFitted ? card : CGRect(x: 0, y: 0, width: card.width, height: fit.room)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let content = body["content"] as? Double, let frame = body["frame"] as? Double,
              let share = body["share"] as? Double, let overflows = body["overflows"] as? Bool else { return }
        let cap = viewport().map { ($0 * 2 / 3).rounded() } ?? HTMLCardFit.standard
        guard let height = fit.height(content: content, frame: frame, share: share, cap: cap) else {
            web?.frame.size.height = fit.room
            return
        }
        // What overflowed another frame says nothing of this one: its own report follows.
        tell(height, scrolls: content > height || (overflows && abs(frame - height) < 1))
    }

    private func tell(_ height: CGFloat, scrolls: Bool) {
        if let told, told == (height, scrolls) { return }
        told = (height, scrolls)
        onFit(height, scrolls)
    }

    /// The root element's box: it holds the margins and floats inside it and
    /// gets shorter with them, as `scrollHeight` doesn't. Reported once the
    /// page has loaded (or takes long to), when it has been still for a
    /// moment, so a part that opens in an animation moves the note once; one
    /// that never rests, every 400 ms. `share` is judged as the frame changes,
    /// against the height a frame before: what else grows doesn't count.
    private static let script = """
        (function () {
          var root, width, frame, height, share = 0, timer = 0, since = 0, started = false;
          function tall() { return Math.ceil(root.getBoundingClientRect().height); }
          function report() {
            timer = since = 0;
            webkit.messageHandlers.\(handler).postMessage({
              content: tall(), frame: root.clientHeight, share: share,
              overflows: root.scrollHeight > root.clientHeight + 1 || root.scrollWidth > root.clientWidth + 1
            });
            share = 0;
          }
          function soon() {
            var now = Date.now();
            since = since || now;
            clearTimeout(timer);
            timer = setTimeout(report, Math.max(0, Math.min(60, since + 400 - now)));
          }
          function start() {
            if (started) return;
            started = true;
            root = document.documentElement;
            width = root.clientWidth; frame = root.clientHeight; height = tall();
            new ResizeObserver(function () { height = tall(); soon(); }).observe(root);
            addEventListener('resize', function () {
              var now = tall(), change = root.clientHeight - frame;
              if (change && root.clientWidth === width) share = (now - height) / change;
              width = root.clientWidth; frame = root.clientHeight; height = now;
              soon();
            });
            soon();
          }
          addEventListener('load', start);
          setTimeout(start, 1500);
        })();
        """
}
