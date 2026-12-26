import AVKit
import SwiftUI
import WebKit

/// A video or audio file playing in the note, over the line that embeds it
/// (Tauri's vault-media-plugin.ts): a video takes its own shape, never taller
/// than most of the window; audio is its name over play, the scrubber and the
/// time. Only the file's header loads until it plays. Nothing leaves the Mac,
/// so a private note's files play too.
final class MacMediaCard: NSView, MacKeptCard {
    private nonisolated static let audioHeight: CGFloat = 92

    /// The room a card takes before its file said its shape.
    nonisolated static func startHeight(_ kind: VaultMedia.Kind, width: CGFloat) -> CGFloat {
        kind == .audio ? audioHeight : (width * 9 / 16).rounded()
    }

    private let player: MacFilePlayer
    private let content: NSView
    private let onHeight: (CGFloat) -> Void
    private var ratio: CGFloat?
    private var reported: CGFloat = 0

    init(file: URL, kind: VaultMedia.Kind, name: String, onHeight: @escaping (CGFloat) -> Void) {
        self.onHeight = onHeight
        if kind == .audio {
            let playback = MacFilePlayback(file)
            player = playback
            content = NSHostingView(rootView: MacAudioCard(name: name, playback: playback))
        } else {
            // AVFoundation does not read WebM; WebKit does.
            let video: MacVideoPlayer = file.pathExtension.lowercased() == "webm" ? MacWebVideo(file) : MacFilePlayback(file)
            player = video
            content = video.picture()
        }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = MacTokens.radiusXl
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        content.frame = bounds
        addSubview(content)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(name)
        setAccessibilityIdentifier(kind == .audio ? "embed.audio" : "embed.video")
        guard kind == .video else { return }
        (player as? MacVideoPlayer)?.measure { [weak self] in self?.shape($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// Scrolled away, it keeps its place, and is not made again on the way back.
    let isKept = true

    private func shape(_ ratio: CGFloat) {
        self.ratio = ratio
        needsLayout = true
    }

    override func layout() {
        super.layout()
        content.frame = bounds
        guard let ratio, bounds.width > 0, let window else { return }
        let height = min(bounds.width * ratio, window.contentLayoutRect.height * 0.7).rounded()
        guard height != reported else { return }
        reported = height
        // The line grows after this pass: it is the text that lays out then.
        DispatchQueue.main.async { [weak self] in self?.onHeight(height) }
    }

    override func removeFromSuperview() {
        super.removeFromSuperview()
        player.pause()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // The note closed. A pane moving hands the card to its new window in the same turn.
        guard window == nil else { return }
        DispatchQueue.main.async { if self.window == nil { self.player.pause() } }
    }
}

/// What plays a file: AVFoundation, or WebKit for the formats it does not read.
@MainActor private protocol MacFilePlayer: AnyObject {
    func pause()
}

@MainActor private protocol MacVideoPlayer: MacFilePlayer {
    /// The video with its controls.
    func picture() -> NSView
    /// Its height over its width, once the file says it.
    func measure(_ done: @escaping (CGFloat) -> Void)
}

/// The page scrolls past a video under the pointer; AVKit would scrub it.
private final class MacVideoView: AVPlayerView {
    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
}

/// A file AVFoundation plays: its state, for the controls Kore draws.
@MainActor @Observable final class MacFilePlayback: MacVideoPlayer {
    private let file: URL
    @ObservationIgnored private let player: AVPlayer
    private(set) var playing = false
    private(set) var seconds: Double = 0
    private(set) var duration: Double = 0
    var muted = false { didSet { player.isMuted = muted } }
    @ObservationIgnored private var status: NSKeyValueObservation?
    @ObservationIgnored private var ticks: Any?

    init(_ file: URL) {
        self.file = file
        player = AVPlayer(url: file)
        status = player.observe(\.timeControlStatus) { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.statusChanged() } }
        }
        Task { [weak self] in
            guard let length = try? await AVURLAsset(url: file).load(.duration).seconds, length.isFinite else { return }
            self?.duration = length
        }
    }

    func picture() -> NSView {
        let view = MacVideoView()
        view.player = player
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        view.allowsPictureInPicturePlayback = true
        return view
    }

    func measure(_ done: @escaping (CGFloat) -> Void) {
        Task { [file] in
            if let ratio = await VaultMedia.videoRatio(file) { done(ratio) }
        }
    }

    func pause() {
        player.pause()
        stopTicking()
    }

    func toggle() {
        guard !playing else { return pause() }
        if duration > 0, seconds >= duration - 0.05 { player.seek(to: .zero) }
        player.play()
    }

    /// Moves to `fraction` of the file.
    func seek(to fraction: Double) {
        guard duration > 0 else { return }
        seconds = min(max(0, fraction), 1) * duration
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func statusChanged() {
        playing = player.timeControlStatus != .paused
        if playing {
            MacPlayback.claim(self) { [weak self] in self?.pause() }
            ticks = ticks ?? player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] now in
                MainActor.assumeIsolated { self?.seconds = now.seconds }
            }
        } else {
            stopTicking()
            seconds = player.currentTime().seconds
            MacPlayback.release(self)
        }
    }

    /// The clock runs only while the file plays: AVPlayer must not go with an observer on it.
    private func stopTicking() {
        if let ticks { player.removeTimeObserver(ticks) }
        ticks = nil
    }
}

/// An audio file: its name over play, the scrubber, the time and mute.
private struct MacAudioCard: View {
    let name: String
    let playback: MacFilePlayback

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space1) {
            Text(name).font(MacTokens.headline).foregroundStyle(MacTokens.text).lineLimit(1)
            HStack(spacing: MacTokens.space3) {
                button(playback.playing ? "Pause" : "Play", label: playback.playing ? "Pause" : "Play", fill: MacTokens.surfaceActive) { playback.toggle() }
                MacScrubber(playback: playback)
                Text(LinkLooks.clock(Int(playback.playing || playback.seconds > 0 ? playback.seconds : playback.duration.rounded())))
                    .font(MacTokens.secondary).monospacedDigit().foregroundStyle(MacTokens.textMuted)
                    .accessibilityIdentifier("audio.time")
                button(playback.muted ? "VolumeOff" : "Volume", label: playback.muted ? "Unmute" : "Mute", fill: .clear) { playback.muted.toggle() }
            }
            .frame(height: MacTokens.space10)
        }
        .padding(.horizontal, MacTokens.space4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MacTokens.surfaceHover)
    }

    private func button(_ icon: String, label: String, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            KoreIcon(name: icon, size: 16).foregroundStyle(MacTokens.text)
                .frame(width: MacTokens.space8, height: MacTokens.space8)
                .background(Circle().fill(fill)).contentShape(Circle())
        }
        .buttonStyle(KorePress())
        .accessibilityLabel(label)
    }
}

/// How far the file is: press or drag to move.
private struct MacScrubber: View {
    let playback: MacFilePlayback
    @State private var hovering = false

    private var fraction: Double { playback.duration > 0 ? min(1, playback.seconds / playback.duration) : 0 }

    var body: some View {
        GeometryReader { area in
            let filled = area.size.width * fraction
            ZStack(alignment: .leading) {
                Capsule().fill(MacTokens.surfaceActive).frame(height: MacTokens.space1)
                Capsule().fill(MacTokens.accent).frame(width: filled, height: MacTokens.space1)
                Circle().fill(MacTokens.accent).frame(width: MacTokens.space3, height: MacTokens.space3)
                    .offset(x: min(max(0, filled - MacTokens.space3 / 2), max(0, area.size.width - MacTokens.space3)))
                    .opacity(hovering ? 1 : 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { playback.seek(to: $0.location.x / max(1, area.size.width)) })
        }
        .onPointer { hovering = $0 }
        .toneFade(hovering)
        .accessibilityRepresentation {
            Slider(value: Binding(get: { fraction }, set: { playback.seek(to: $0) })) { Text("Position") }
        }
    }
}

/// A WebM video in WebKit's own player, read straight from the vault.
private final class MacWebVideo: MacPageWebView, MacVideoPlayer, WKScriptMessageHandler {
    private static let handler = "media"
    private var measured: ((CGFloat) -> Void)?

    init(_ file: URL) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.preferences.isElementFullscreenEnabled = true
        config.userContentController.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        super.init(frame: .zero, configuration: config)
        config.userContentController.add(WebEmbedPage.WeakMessages(self), name: Self.handler)
        loadFileURL(file, allowingReadAccessTo: file)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static let script = """
        var video = document.querySelector('video');
        if (video) {
          var tell = function (body) { webkit.messageHandlers.\(handler).postMessage(body); };
          var shape = function () { if (video.videoWidth) tell({ ratio: video.videoHeight / video.videoWidth }); };
          video.autoplay = false; video.pause();
          document.body.style.margin = '0';
          video.style.cssText += ';width:100%;height:100%;max-width:none;max-height:none';
          video.addEventListener('play', function () { tell({ playing: true }); });
          video.addEventListener('pause', function () { tell({ playing: false }); });
          video.addEventListener('loadedmetadata', shape); shape();
        }
        """

    func picture() -> NSView { self }
    func measure(_ done: @escaping (CGFloat) -> Void) { measured = done }
    func pause() { evaluateJavaScript("document.querySelector('video')?.pause()", completionHandler: nil) }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        if let ratio = body["ratio"] as? Double, ratio > 0 { measured?(ratio) }
        guard let playing = body["playing"] as? Bool else { return }
        if playing {
            MacPlayback.claim(self) { [weak self] in self?.pause() }
        } else {
            MacPlayback.release(self)
        }
    }
}

/// A web player in the note: the page scrolls past it.
class MacPageWebView: WKWebView {
    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
}
