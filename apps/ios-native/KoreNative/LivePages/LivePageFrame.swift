import Foundation

/// What Kore puts around a live page, whatever the page says: its address,
/// the rules that keep it off the network, the `kore` object and the theme.
///
/// Several locks, each enough for most ways out, since no single one covers
/// them all: this policy (loads, frames, forms, popups), the block list
/// (every request), the refusal of any navigation, a data store with nothing
/// in it, and lockdown mode, the only one that turns WebRTC off.
/// `LivePageHostTests` proves them together, against a listener.
enum LivePageFrame {
    static let scheme = "kore-page"
    /// An address for a page that opens: the only one that ever loads in it.
    /// New each time, so nothing a page keeps (in memory, while the app runs)
    /// is there for another page, nor for itself the next time.
    static func address() -> URL { URL(string: "\(scheme)://\(UUID().uuidString.lowercased())/")! }

    /// Sent as a header, so it holds before the first byte of the page.
    /// `allow-same-origin` gives it nothing to reach, its address being its
    /// alone; without it WebKit calls every error of its script "Script error".
    static let policy = [
        "default-src 'none'", "script-src 'unsafe-inline'", "style-src 'unsafe-inline'", "img-src data: blob:", "media-src data: blob:",
        "font-src data:", "connect-src 'none'", "frame-src 'none'", "child-src 'none'", "worker-src 'none'", "object-src 'none'",
        "form-action 'none'", "base-uri 'none'", "webrtc 'block'", "sandbox allow-scripts allow-same-origin",
    ].joined(separator: "; ")

    static let headers = [
        "Content-Type": "text/html; charset=utf-8", "Content-Security-Policy": policy, "X-DNS-Prefetch-Control": "off",
        "Referrer-Policy": "no-referrer", "Cache-Control": "no-store",
    ]

    /// Every address but the page's own, of any kind.
    static let blockList = """
        [{"trigger":{"url-filter":".*"},"action":{"type":"block"}},
         {"trigger":{"url-filter":"^\(scheme)://[0-9a-f-]+/$"},"action":{"type":"ignore-previous-rules"}}]
        """

    /// The colours and sizes a page draws with, as CSS variables on its root.
    /// Values come from the app's own tokens; a page follows them live.
    struct Theme: Equatable {
        /// The colours a page has, by the name of their variable (`--kore-text-muted`).
        enum Ink: String, CaseIterable {
            case surface, hover, active, text, textSecondary = "text-secondary", textMuted = "text-muted"
            case accent, accentSoft = "accent-soft", line, lineStrong = "line-strong"
        }

        /// sRGB parts between 0 and 1.
        typealias Parts = (red: Double, green: Double, blue: Double, alpha: Double)

        let isDark: Bool
        /// By name, without `--kore-`.
        let values: [String: String]

        /// `size` is the body text's, and `top` what the app covers of the
        /// page's top edge, both in points.
        init(isDark: Bool, size: Double, top: Double = 0, color: (Ink) -> Parts) {
            self.isDark = isDark
            var values = ["font": "Inter, -apple-system, system-ui, sans-serif", "size": "\(size)px", "top": "\(top)px"]
            // Kore's steps of space, the same on both apps.
            for step in 1...8 { values["space-\(step)"] = "\(4 * step)px" }
            for ink in Ink.allCases { values[ink.rawValue] = Self.css(color(ink)) }
            self.values = values
        }

        static func css(_ color: Parts) -> String {
            let parts = [color.red, color.green, color.blue].map { String(Int((min(max($0, 0), 1) * 255).rounded())) }
            return "rgb(\(parts.joined(separator: " ")) / \((color.alpha * 1000).rounded() / 1000))"
        }

        /// The same as CSS, for a page out of the app: nothing covers its top.
        var declarations: String {
            let sets = values.merging(["top": "0px"]) { $1 }.sorted { $0.key < $1.key }.map { "--kore-\($0.key):\($0.value);" }
            return "color-scheme:\(isDark ? "dark" : "light");" + sets.joined()
        }

        /// Sets the theme; run at the start of the page and at every change.
        /// Its values are numbers and Kore's own font: none holds a quote.
        var script: String {
            let sets = values.sorted { $0.key < $1.key }.map { "s.setProperty('--kore-\($0.key)','\($0.value)')" }
            return "(()=>{const s=document.documentElement.style;s.colorScheme='\(isDark ? "dark" : "light")';\(sets.joined(separator: ";"))})()"
        }
    }

    /// Tells the page that what it read has changed.
    static let changed = "dispatchEvent(new Event('kore-change'))"
    /// Tells the page that the note it opened beside itself was closed.
    static let closed = "dispatchEvent(new Event('kore-close'))"

    /// Where the page is scrolled to, and how long it is with what it scrolls
    /// inside unrolled.
    static let place = """
        (() => {
          let inside = 0
          for (const part of document.body?.querySelectorAll('*') ?? []) {
            const more = part.scrollHeight - part.clientHeight
            if (more > inside && part.clientHeight && /auto|scroll/.test(getComputedStyle(part).overflowY)) inside = more
          }
          return [scrollY, document.documentElement.scrollHeight + inside]
        })()
        """

    /// Tells the page, in its own world, whether the person lets it act.
    static func acts(_ isActing: Bool) -> String { "window.kore&&(kore.acts=\(isActing))" }

    /// Tells Kore of a real tap or key, a VoiceOver press included: whether
    /// it ends or begins one, and what it is on. It runs where the page's
    /// script cannot reach it, before any of the page's own listeners, and an
    /// event the page made up is not trusted. The browser makes clicks of its
    /// own, trusted too: the second one of a label, on its control, and one
    /// for each repeat of a held key. Those begin nothing.
    static let hand = """
        (() => {
          let isDown = false, isHeld = false, isAnswered = false
          const hand = (event) => {
            if (!event.isTrusted) return
            const { type, key, repeat } = event
            // The finger went on to scroll: no click ends this one.
            if (type === 'pointercancel') return void (isDown = false)
            if (type === 'keyup') return void (isHeld = false)
            if (type === 'keydown') isHeld = repeat
            // A click ends the press that began it; VoiceOver's has none.
            const isPress = type === 'pointerdown' || (type === 'keydown' && !repeat && (key === 'Enter' || key === ' '))
            const begins = isPress || (type === 'click' && !isDown && !isHeld && !isAnswered)
            isDown = isPress || (isDown && type !== 'click')
            // A label's second click comes before anything else can.
            if (type === 'click') { isAnswered = true; setTimeout(() => { isAnswered = false }) }
            const on = event.composedPath()[0].closest?.('button,a,label,select,[role],[tabindex]')?.getBoundingClientRect() ?? { x: event.clientX ?? 0, y: event.clientY ?? 0, width: 0, height: 0 }
            const { offsetLeft, offsetTop, scale } = visualViewport
            webkit.messageHandlers.hand.postMessage({ begins, isTouch: type !== 'pointerdown', box: [(on.x - offsetLeft) * scale, (on.y - offsetTop) * scale, on.width * scale, on.height * scale] })
          }
          for (const type of ['pointerdown', 'pointerup', 'pointercancel', 'click', 'keydown', 'keyup']) addEventListener(type, hand, true)
        })()
        """
}
