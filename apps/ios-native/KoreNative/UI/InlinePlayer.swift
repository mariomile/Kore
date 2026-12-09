import UIKit
import WebKit

/// A YouTube preview plays inside the note (links-7-previews.png): over the
/// card's picture while the card is on screen, in a small floating player
/// in the corner once it scrolls away (tap it to go back, × to stop). One
/// video plays at a time. YouTube's own iframe player, so its controls,
/// captions and full screen (with Picture in Picture) are the ones people know.
final class InlinePlayer: NSObject {
    let id: String
    /// Where the card's picture is now, in the text view; nil when the card is gone.
    var locate: () -> CGRect? = { nil }
    /// Scroll the card back into view.
    var reveal: () -> Void = {}
    var stopped: () -> Void = {}

    private weak var host: UITextView?
    private let frameView = UIView()
    private let web: WKWebView
    private let badge = UILabel()
    private let close = UIButton(type: .system)
    private let cover = UIView()
    private var floating = false
    private var clock: Timer?
    private(set) var seconds = 0

    init(id: String, start: Int, in host: UITextView) {
        self.id = id
        self.host = host
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsPictureInPictureMediaPlayback = true
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.isScrollEnabled = false
        frameView.backgroundColor = .black
        frameView.layer.cornerRadius = Tokens.radiusLg
        frameView.layer.cornerCurve = .continuous
        frameView.clipsToBounds = true
        frameView.accessibilityIdentifier = "inline-player"
        web.frame = frameView.bounds
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        frameView.addSubview(web)

        // "Playing in the note · 7:05": the note knows where the video is.
        badge.font = Tokens.inter(12, .medium)
        badge.textColor = .white
        badge.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        badge.layer.cornerRadius = 10
        badge.layer.masksToBounds = true
        badge.textAlignment = .center
        badge.isUserInteractionEnabled = false
        frameView.addSubview(badge)

        close.setImage(UIImage.kore("Close", size: 14)?.withTintColor(.white, renderingMode: .alwaysOriginal), for: .normal)
        // A 28pt disc in a 44pt target.
        let disc = CALayer()
        disc.frame = CGRect(x: 8, y: 8, width: 28, height: 28)
        disc.cornerRadius = 14
        disc.backgroundColor = UIColor.black.withAlphaComponent(0.6).cgColor
        close.layer.insertSublayer(disc, at: 0)
        close.accessibilityLabel = "Stop video"
        close.addTarget(self, action: #selector(stop), for: .touchUpInside)
        close.isHidden = true
        frameView.addSubview(close)

        // Floating, the player is a picture to tap back to the card: a cover
        // over the web view takes the tap (YouTube's own controls would).
        cover.backgroundColor = .clear
        cover.isHidden = true
        cover.accessibilityLabel = "Back to the video in the note"
        cover.isAccessibilityElement = true
        cover.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(backToCard)))
        frameView.addSubview(cover)

        web.loadHTMLString(Self.page(id: id, start: start), baseURL: URL(string: "https://app.kore.native"))
        clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
    }

    deinit { clock?.invalidate() }

    /// YouTube's iframe API in a page of its own (a referring origin, so
    /// the embed plays), its clock read once a second.
    private static func page(id: String, start: Int) -> String {
        """
        <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>html,body{margin:0;height:100%;background:#000;overflow:hidden}#p{width:100%;height:100%}</style></head>
        <body><div id="p"></div><script src="https://www.youtube.com/iframe_api"></script><script>
        var player;
        function onYouTubeIframeAPIReady(){player=new YT.Player('p',{width:'100%',height:'100%',videoId:'\(id)',
          playerVars:{playsinline:1,autoplay:1,start:\(start),rel:0},events:{onReady:function(e){e.target.playVideo()}}})}
        </script></body></html>
        """
    }

    func seek(_ to: Int) {
        seconds = to
        web.evaluateJavaScript("player&&player.seekTo(\(to),true);player&&player.playVideo()")
        if floating { backToCard() }
    }

    private func tick() {
        web.evaluateJavaScript("player&&player.getCurrentTime?Math.floor(player.getCurrentTime()):-1") { [weak self] value, _ in
            if let value = value as? Int, value >= 0 { self?.seconds = value }
            else if let value = value as? Double, value >= 0 { self?.seconds = Int(value) }
        }
        badge.text = "Playing in the note · \(LinkLooks.clock(seconds))"
        layoutChrome()
    }

    /// Over the card's picture while the card shows; in the corner once it scrolls away.
    func follow() {
        guard let host else { return }
        guard let rect = locate() else { stop(); return }
        let visible = host.bounds.inset(by: host.adjustedContentInset)
        let onScreen = visible.intersection(rect).height > rect.height * 0.4
        if onScreen {
            if floating || frameView.superview !== host {
                floating = false
                host.addSubview(frameView)
            }
            frameView.frame = rect
            frameView.layer.shadowOpacity = 0
            frameView.clipsToBounds = true
        } else if !floating, let window = host.window {
            floating = true
            window.addSubview(frameView)
            let width: CGFloat = 200
            let safe = window.safeAreaInsets
            let target = CGRect(x: window.bounds.maxX - width - Tokens.screenMargin, y: window.bounds.maxY - safe.bottom - 96 - width * 9 / 16,
                                width: width, height: width * 9 / 16)
            let start = host.convert(rect, to: window)
            frameView.frame = start
            let animate = !UIAccessibility.isReduceMotionEnabled
            UIView.animate(withDuration: animate ? 0.32 : 0, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0) {
                self.frameView.frame = target
            }
        }
        layoutChrome()
    }

    private func layoutChrome() {
        badge.isHidden = floating || seconds == 0
        let text = badge.text ?? ""
        let w = ceil((text as NSString).size(withAttributes: [.font: badge.font!]).width) + 16
        badge.frame = CGRect(x: 10, y: 10, width: w, height: 20)
        close.isHidden = !floating
        cover.isHidden = !floating
        cover.frame = frameView.bounds
        frameView.bringSubviewToFront(cover)
        close.frame = CGRect(x: frameView.bounds.width - 44, y: 0, width: 44, height: 44)
        frameView.bringSubviewToFront(badge)
        frameView.bringSubviewToFront(close)
    }

    @objc private func backToCard() {
        guard floating else { return }
        reveal()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.follow() }
    }

    @objc func stop() {
        clock?.invalidate()
        web.evaluateJavaScript("player&&player.stopVideo()")
        frameView.removeFromSuperview()
        stopped()
    }
}
