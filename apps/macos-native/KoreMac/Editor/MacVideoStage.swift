import AppKit
import SwiftUI
import WebKit

/// The second a video is at and where it plays, for the bar under it.
@MainActor @Observable private final class MacVideoState {
    var seconds: Int
    var docked = false
    init(seconds: Int) { self.seconds = seconds }
}

/// A playing YouTube video: YouTube's own player over a bar that says where
/// it is. It moves whole between its card and the window's corner
/// (`MacVideoDock`), so it never loads twice.
final class MacVideoStage: NSView, WKNavigationDelegate, WKUIDelegate {
    static let barHeight: CGFloat = 36

    var onSave: () -> Void = {}
    var onClose: () -> Void = {}
    /// Twice a second while it plays.
    var onTick: () -> Void = {}

    private let state: MacVideoState
    private let web: WKWebView
    private var bar: NSView!
    private var close: NSView!
    private var clock: Timer?

    var seconds: Int { state.seconds }
    var docked = false {
        didSet {
            state.docked = docked
            close.isHidden = !docked
        }
    }

    init(id: String, start: Int) {
        state = MacVideoState(seconds: start)
        let config = WKWebViewConfiguration()
        // YouTube's own script sets cookies; none outlives the player.
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = true
        web = MacPageWebView(frame: .zero, configuration: config)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = MacTokens.radiusXl
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        web.navigationDelegate = self
        web.uiDelegate = self
        web.setAccessibilityLabel("YouTube video")
        bar = NSHostingView(rootView: MacVideoBar(state: state) { [weak self] in self?.onSave() })
        close = NSHostingView(rootView: MacVideoClose { [weak self] in self?.onClose() })
        close.isHidden = true
        [web, bar, close].forEach(addSubview)
        web.loadHTMLString(WebEmbedPage.video(id: id, start: start), baseURL: WebEmbedPage.videoOrigin)
        let clock = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(clock, forMode: .common)
        self.clock = clock
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { clock?.invalidate() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        web.frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - Self.barHeight))
        bar.frame = CGRect(x: 0, y: web.frame.maxY, width: bounds.width, height: Self.barHeight)
        let side = MacTokens.space8
        close.frame = CGRect(x: bounds.width - side - MacTokens.space2, y: MacTokens.space2, width: side, height: side)
    }

    func seek(_ seconds: Int) {
        state.seconds = seconds
        web.evaluateJavaScript(WebEmbedPage.videoSeek(seconds), completionHandler: nil)
    }

    /// Silences the player for good.
    func end() {
        clock?.invalidate()
        web.stopLoading()
        web.loadHTMLString("", baseURL: nil)
    }

    private func tick() {
        web.evaluateJavaScript(WebEmbedPage.videoClock) { [weak self] value, _ in
            guard let self, let seconds = (value as? NSNumber)?.intValue, seconds >= 0, seconds != self.state.seconds else { return }
            self.state.seconds = seconds
        }
        onTick()
    }

    // MARK: Links in the player open in the browser

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let link = WebEmbedPage.pressedLink(action)
        if let link { NSWorkspace.shared.open(link) }
        decisionHandler(link == nil ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }
        return nil
    }
}

/// "Playing in the note · 7:05"; docked, the time and "+ Save moment".
private struct MacVideoBar: View {
    let state: MacVideoState
    let save: () -> Void

    var body: some View {
        HStack(spacing: MacTokens.space1) {
            if !state.docked { Text("Playing in the note ·") }
            Text(LinkLooks.clock(state.seconds)).monospacedDigit().accessibilityIdentifier("video.clock")
            Spacer(minLength: 0)
            if state.docked { MacSaveMomentPill(save: save) }
        }
        .font(MacTokens.control).foregroundStyle(MacTokens.textSecondary)
        .padding(.leading, MacTokens.space3).padding(.trailing, MacTokens.space1)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MacTokens.surfaceHover)
    }
}

private struct MacVideoClose: View {
    let close: () -> Void

    var body: some View {
        Button(action: close) {
            KoreIcon(name: "Close", size: 16).foregroundStyle(MacTokens.onScrim)
                .frame(width: MacTokens.space8, height: MacTokens.space8)
                .background(Circle().fill(MacTokens.scrim.opacity(0.55))).contentShape(Circle())
        }
        .buttonStyle(KorePress())
        .accessibilityLabel("Close player")
    }
}

/// The small player in the window's corner while its card is out of view: a
/// child window, so no pane clips it and it moves with its parent.
@MainActor final class MacVideoDock {
    private static let width: CGFloat = 320
    private static let bottom: CGFloat = 88

    private let panel: NSPanel
    private weak var parent: NSWindow?
    private var resized: NSObjectProtocol?

    init(_ stage: MacVideoStage, over window: NSWindow) {
        parent = window
        panel = NSPanel(contentRect: Self.frame(in: window), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        let holder = NSView(frame: CGRect(origin: .zero, size: panel.frame.size))
        panel.contentView = holder
        stage.frame = holder.bounds
        stage.autoresizingMask = [.width, .height]
        holder.addSubview(stage)
        stage.docked = true
        window.addChildWindow(panel, ordered: .above)
        resized = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let parent = self.parent else { return }
                self.panel.setFrame(Self.frame(in: parent), display: true)
            }
        }
    }

    /// Bottom right, 60% of a narrow window at most (Tauri's docked stage).
    private static func frame(in window: NSWindow) -> CGRect {
        let width = min(Self.width, (window.frame.width * 0.6).rounded())
        return CGRect(x: window.frame.maxX - MacTokens.space4 - width, y: window.frame.minY + bottom,
                      width: width, height: (width * 9 / 16).rounded() + MacVideoStage.barHeight)
    }

    func close() {
        if let resized { NotificationCenter.default.removeObserver(resized) }
        resized = nil
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }
}
