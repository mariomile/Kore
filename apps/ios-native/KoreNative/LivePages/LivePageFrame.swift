import Foundation

/// What Kore puts around a live page, whatever the page says: its address,
/// the rules that keep it off the network, the `kore` object and the theme.
///
/// Several locks, each enough for most ways out, since no single one covers
/// them all: this policy (loads, frames, forms, popups), the block list
/// (every request), the refusal of any navigation, a data store with nothing
/// in it, and lockdown mode, the only one that turns WebRTC off.
/// `ci/live-page-network` proves them together, against a listening server.
enum LivePageFrame {
    static let scheme = "kore-page"
    /// The page's own address: the only one that ever loads.
    static let url = URL(string: "\(scheme)://page/")!

    /// Sent as a header, so it holds before the first byte of the page.
    /// `sandbox` without `allow-same-origin` also leaves the page no storage.
    static let policy = [
        "default-src 'none'", "script-src 'unsafe-inline'", "style-src 'unsafe-inline'", "img-src data: blob:", "media-src data: blob:",
        "font-src data:", "connect-src 'none'", "frame-src 'none'", "child-src 'none'", "worker-src 'none'", "object-src 'none'",
        "form-action 'none'", "base-uri 'none'", "webrtc 'block'", "sandbox allow-scripts",
    ].joined(separator: "; ")

    static let headers = [
        "Content-Type": "text/html; charset=utf-8", "Content-Security-Policy": policy, "X-DNS-Prefetch-Control": "off",
        "Referrer-Policy": "no-referrer", "Cache-Control": "no-store",
    ]

    /// Every address but the page's own, of any kind.
    static let blockList = """
        [{"trigger":{"url-filter":".*"},"action":{"type":"block"}},
         {"trigger":{"url-filter":"^\(scheme)://page/$"},"action":{"type":"ignore-previous-rules"}}]
        """

    /// The colours and sizes a page draws with, as CSS variables on its root.
    /// Values come from the app's own tokens; a page follows them live.
    struct Theme: Equatable {
        var isDark: Bool
        /// By name, without `--kore-`: `surface`, `text`, `accent`…
        var values: [String: String]

        /// The font every page draws with: Kore's own.
        static let font = "Inter, -apple-system, system-ui, sans-serif"

        /// A colour as CSS, from sRGB parts between 0 and 1.
        static func css(red: Double, green: Double, blue: Double, alpha: Double) -> String {
            let parts = [red, green, blue].map { String(Int((min(max($0, 0), 1) * 255).rounded())) }
            return "rgb(\(parts.joined(separator: " ")) / \((alpha * 1000).rounded() / 1000))"
        }

        /// Sets the theme; run at the start of the page and at every change.
        var script: String {
            let sets = values.sorted { $0.key < $1.key }.map { "s.setProperty('--kore-\($0.key)',\(LivePageFrame.quoted($0.value)))" }
            return "(()=>{const s=document.documentElement.style;s.colorScheme='\(isDark ? "dark" : "light")';\(sets.joined(separator: ";"))})()"
        }
    }

    /// Tells the page that what it read has changed.
    static let changed = "dispatchEvent(new Event('kore-change'))"
    /// Tells the page that the note it opened beside itself was closed.
    static let closed = "dispatchEvent(new Event('kore-close'))"

    /// Tells Kore of a real tap or key, a VoiceOver press included. It runs
    /// where the page's script cannot reach it, before any of the page's own
    /// listeners, and an event the page made up is not trusted.
    static let hand = """
        for (const kind of ['click','pointerup','keydown']) addEventListener(kind, (event) => { if (event.isTrusted) webkit.messageHandlers.hand.postMessage(kind) }, true)
        """

    private static func quoted(_ text: String) -> String {
        String(decoding: (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8), as: UTF8.self)
    }
}
