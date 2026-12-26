import Foundation
import WebKit

/// The pages a live web card loads, the same on the iPhone and the Mac: a
/// Mermaid diagram drawn with Pele (MIT, from Obsidian, the renderer the
/// Tauri app uses) and a ` ```math ` formula with KaTeX (MIT, what Tauri's
/// editor uses), both from scripts bundled with the app, so a card needs no
/// network. Each page posts its content height to `webkit.messageHandlers.size`.
/// Colours and sizes come in as CSS values: this file knows neither UIKit
/// nor AppKit, only WebKit.
enum WebEmbedPage {
    /// The name of the script handler a page reports its height to.
    static let sizeHandler = "size"

    /// Pele's script, read once.
    static let pele: String = script("pele.global")
    /// KaTeX's script, read once.
    static let katex: String = script("katex.min")

    private static func script(_ name: String) -> String {
        Bundle.main.url(forResource: name, withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }

    /// A JavaScript string literal.
    static func quoted(_ s: String) -> String {
        (try? String(data: JSONSerialization.data(withJSONObject: [s], options: [.fragmentsAllowed]), encoding: .utf8))
            .map { String($0.dropFirst().dropLast()) } ?? "\"\""
    }

    /// Pele's `--pele-*` variables as one inline style.
    static func css(_ variables: [String: String]) -> String {
        variables.map { "\($0.key): \($0.value);" }.sorted().joined(separator: " ")
    }

    /// The script that recolours a drawn diagram in place (light and dark).
    static func recolour(_ variables: [String: String]) -> String {
        "document.documentElement.style.cssText = \(quoted(css(variables)));"
    }

    /// A diagram: `source` mounted by Pele with links, images and zoom off
    /// (as Tauri's mermaid-diagram.tsx), `box` the CSS of its host `#d`. A
    /// diagram Pele cannot read shows its error, muted.
    static func diagram(_ source: String, variables: [String: String], box: String) -> String {
        let vars = css(variables)
        return """
        <!doctype html><html style="\(vars)"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        :root { color-scheme: light dark; }
        html, body { margin: 0; background: transparent; }
        \(box)
        html body .pele, html body #d { \(vars) }
        </style><script>\(pele)</script></head>
        <body><div id="d"></div><script>
        var host = document.getElementById('d');
        try { pele.mount(host, \(quoted(source)), { links: false, images: false, zoom: false }); }
        catch (e) { host.textContent = String(e && e.message || e); host.style.cssText += 'font: 14px -apple-system; color: var(--pele-muted);'; }
        \(reportHeight)
        </script></body></html>
        """
    }

    /// A formula as Tauri draws it: KaTeX's MathML, which needs neither its
    /// stylesheet nor its fonts; a mistake in it shows in `error`.
    static func formula(_ source: String, padding: CGFloat, fontSize: CGFloat, text: String, error: String) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        :root { color-scheme: light dark; }
        html, body { margin: 0; background: transparent; }
        #f { padding: \(padding)px; box-sizing: border-box; overflow-x: auto; font: \(fontSize)px -apple-system, system-ui, sans-serif; color: \(text); }
        </style><script>\(katex)</script></head>
        <body><div id="f"></div><script>
        var host = document.getElementById('f');
        try { katex.render(\(quoted(source)), host, { displayMode: true, throwOnError: false, output: 'mathml', errorColor: '\(error)' }); }
        catch (e) { host.textContent = String(e); }
        \(reportHeight)
        </script></body></html>
        """
    }

    /// An ` ```embed ` of raw HTML (Tauri's embedded-html-frame.tsx): the
    /// markup as the page's body, in the note's `text` ink on no background.
    /// The caller loads it with no base URL and a non-persistent store, so
    /// it runs in an opaque origin that reaches nothing of the app's.
    static func html(_ markup: String, fontSize: CGFloat, text: String) -> String {
        """
        <!doctype html><html style="\(inkVariable): \(text);"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        :root { color-scheme: light dark; overscroll-behavior: none; }
        body { margin: 0; font: \(fontSize)px -apple-system, system-ui, sans-serif; color: var(\(inkVariable)); background: transparent; }
        iframe { border: 0; max-width: 100%; }
        </style></head><body>\(markup)</body></html>
        """
    }

    // MARK: A pasted iframe

    /// What a pasted iframe's page may do (Tauri's `PLAYER_SANDBOX` and
    /// `PLAYER_ALLOW`, link-card-dom.ts): run its own scripts in its own
    /// origin and open its links elsewhere, never leave its frame.
    private static let frameSandbox = "allow-scripts allow-same-origin allow-popups allow-popups-to-escape-sandbox allow-presentation allow-forms"
    private static let frameAllow = "autoplay; accelerometer; clipboard-write; encrypted-media; picture-in-picture; fullscreen"

    /// The page at `url` in a sandboxed frame that fills the card. The caller
    /// loads it with `videoOrigin`: YouTube's frames ask who shows them.
    static func frame(url: String, title: String) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        :root { color-scheme: light dark; }
        html, body { margin: 0; height: 100%; background: transparent; }
        iframe { display: block; border: 0; width: 100%; height: 100%; }
        </style></head><body><iframe src="\(attribute(url))" title="\(attribute(title))" sandbox="\(frameSandbox)" allow="\(frameAllow)" allowfullscreen referrerpolicy="strict-origin-when-cross-origin"></iframe></body></html>
        """
    }

    /// `value` inside a double-quoted HTML attribute.
    private static func attribute(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "<", with: "&lt;")
    }

    // MARK: A YouTube video

    /// The page a YouTube player loads from: an embed plays only for a page
    /// with an origin of its own. A pasted iframe loads from it too.
    static let videoOrigin = URL(string: "https://app.kore.native")

    /// YouTube's iframe API in a page of its own, playing `id` from `start`
    /// in the player that keeps no cookies, as Tauri's.
    static func video(id: String, start: Int) -> String {
        """
        <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>html,body{margin:0;height:100%;background:#000;overflow:hidden}#p{width:100%;height:100%}</style></head>
        <body><div id="p"></div><script>
        var player, ready = false, start = \(start);
        function onYouTubeIframeAPIReady(){player=new YT.Player('p',{width:'100%',height:'100%',videoId:\(quoted(id)),host:'https://www.youtube-nocookie.com',
          playerVars:{playsinline:1,autoplay:1,start:start,rel:0},events:{onReady:function(){ready=true;if(start!==\(start))player.seekTo(start,true);player.playVideo()}}})}
        </script><script src="https://www.youtube.com/iframe_api"></script></body></html>
        """
    }

    /// The second the video is at; -1 until it has started.
    static let videoClock = "(function(){if(!ready)return -1;var s=player.getPlayerState();return s<0||s===5?-1:Math.floor(player.getCurrentTime())})()"

    /// Plays from `seconds`; before the player is ready, that is where it starts.
    static func videoSeek(_ seconds: Int) -> String {
        "start=\(seconds);if(ready){player.seekTo(start,true);player.playVideo()}"
    }

    /// The address of a link pressed in a card, to open in the browser; nil
    /// for what the page loads itself, which stays in its frame.
    @MainActor static func pressedLink(_ action: WKNavigationAction) -> URL? {
        guard action.navigationType == .linkActivated, let url = action.request.url,
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    /// The script that gives an HTML embed the theme's ink in place (light and dark).
    static func ink(_ text: String) -> String {
        "document.documentElement.style.setProperty(\(quoted(inkVariable)), \(quoted(text)));"
    }
    private static let inkVariable = "--kore-text"

    /// Posts `host`'s height now and on every change of it.
    private static let reportHeight = """
        function report() { webkit.messageHandlers.\(sizeHandler).postMessage(Math.ceil(host.getBoundingClientRect().height)); }
        new ResizeObserver(report).observe(host); report();
        """

    /// Lets a page's script handler reach its card without keeping it alive
    /// (a user content controller holds its handlers strongly).
    final class WeakMessages: NSObject, WKScriptMessageHandler {
        weak var target: WKScriptMessageHandler?
        init(_ target: WKScriptMessageHandler) { self.target = target }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            target?.userContentController(controller, didReceive: message)
        }
    }
}
