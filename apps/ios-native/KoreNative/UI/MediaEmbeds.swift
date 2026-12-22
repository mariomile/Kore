import AVKit
import UIKit

/// Which vault files draw inline in a note, as D/editor/vault-media.tsx
/// (core's `vaultMediaKind`): a video or audio file plays in the note, a
/// PDF shows its first page. Anything else stays a file card.
enum VaultMedia {
    enum Kind { case video, audio, pdf }

    static func kind(_ path: String) -> Kind? {
        let file = path.split(whereSeparator: { "?#".contains($0) }).first.map(String.init) ?? path
        switch (file as NSString).pathExtension.lowercased() {
        case "mp4", "m4v", "mov", "webm": return .video
        case "mp3", "m4a", "aac", "wav", "flac": return .audio
        case "pdf": return .pdf
        default: return nil
        }
    }

    /// The file's name without its folder or `.pdf`: what a PDF card is titled
    /// (core's `pdfDisplayName`).
    static func pdfName(_ path: String) -> String {
        let name = (path as NSString).lastPathComponent
        let stem = (name as NSString).deletingPathExtension
        return name.lowercased().hasSuffix(".pdf") && !stem.isEmpty ? stem : name
    }
}

/// Tauri's large attachment warning (D/editor/use-asset-persistence.ts): a
/// file over 25 MB saves, then says what git will do with it.
enum AttachmentSize {
    static let largeBytes = 25 * 1024 * 1024

    /// Core's `formatBytes`: GB with a decimal, whole MB, whole KB.
    static func format(_ bytes: Int) -> String {
        if bytes >= 1024 * 1024 * 1024 { return String(format: "%.1f GB", Double(bytes) / (1024 * 1024 * 1024)) }
        if bytes >= 1024 * 1024 { return "\(Int((Double(bytes) / (1024 * 1024)).rounded())) MB" }
        return "\(max(1, Int((Double(bytes) / 1024).rounded()))) KB"
    }

    /// The warning for a saved file, nil when it is small enough.
    static func warning(name: String, bytes: Int) -> String? {
        guard bytes > largeBytes else { return nil }
        return "\u{201C}\(name)\u{201D} is \(format(bytes)). Git keeps every version forever; GitHub rejects files over 100 MB."
    }
}

/// A video or audio file playing inside the note, as the file's own player
/// in the card shape the other embeds use. Nothing but the file's header
/// loads until it plays; one file plays at a time across the note.
final class MediaCard: UIView, LiveCard {
    static let audioHeight: CGFloat = 112

    private static weak var playing: MediaCard?

    private let video: Bool
    private let player: AVPlayer
    private let controller = AVPlayerViewController()
    private var attached = false
    private var status: NSKeyValueObservation?
    private var aspect: CGFloat?
    /// The height the file's own shape asks for at the card's width.
    private let onHeight: (CGFloat) -> Void
    private var reported: CGFloat = 0

    init(url: URL, video: Bool, title: String, onHeight: @escaping (CGFloat) -> Void) {
        self.video = video
        self.onHeight = onHeight
        player = AVPlayer(url: url)
        super.init(frame: .zero)
        backgroundColor = Tokens.surfaceHover
        layer.cornerRadius = Tokens.radiusXl
        layer.cornerCurve = .continuous
        clipsToBounds = true
        controller.player = player
        controller.allowsPictureInPicturePlayback = video
        controller.videoGravity = .resizeAspect
        controller.view.backgroundColor = .clear
        controller.view.accessibilityLabel = title
        player.automaticallyWaitsToMinimizeStalling = true
        status = player.observe(\.timeControlStatus) { [weak self] player, _ in
            DispatchQueue.main.async {
                guard let self, player.timeControlStatus != .paused else { return }
                if Self.playing !== self { Self.playing?.player.pause(); Self.playing = self }
            }
        }
        if video { measure(url) } else { addName(title); addTransport() }
    }

    // Audio plays from a row of its own (the system player's controls
    // hide themselves and break at a card's height): play, the scrubber,
    // the time.
    private let play = UIButton(type: .system)
    private let scrubber = UISlider()
    private let time = UILabel()
    private var ticks: Any?

    private func addTransport() {
        play.tintColor = Tokens.text
        play.backgroundColor = Tokens.surfaceActive
        play.layer.cornerRadius = 22
        play.accessibilityLabel = "Play"
        play.setImage(UIImage(systemName: "play.fill"), for: .normal)
        play.addAction(UIAction { [weak self] _ in self?.toggle() }, for: .touchUpInside)
        scrubber.minimumTrackTintColor = Tokens.accent
        scrubber.maximumTrackTintColor = Tokens.surfaceActive
        scrubber.addAction(UIAction { [weak self] _ in
            guard let self, let duration = self.player.currentItem?.duration.seconds, duration.isFinite else { return }
            self.player.seek(to: CMTime(seconds: Double(self.scrubber.value) * duration, preferredTimescale: 600))
        }, for: .valueChanged)
        time.font = Tokens.mono(12)
        time.textColor = Tokens.textMuted
        time.textAlignment = .right
        time.text = "0:00"
        [play, scrubber, time].forEach(addSubview)
        ticks = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] now in
            MainActor.assumeIsolated { self?.tick(now) }
        }
    }

    private func toggle() {
        if player.timeControlStatus == .paused {
            if let item = player.currentItem, item.duration.isNumeric, player.currentTime() >= item.duration { player.seek(to: .zero) }
            player.play()
        } else {
            player.pause()
        }
    }

    private func tick(_ now: CMTime) {
        let playing = player.timeControlStatus != .paused
        play.setImage(UIImage(systemName: playing ? "pause.fill" : "play.fill"), for: .normal)
        play.accessibilityLabel = playing ? "Pause" : "Play"
        guard let duration = player.currentItem?.duration.seconds, duration.isFinite, duration > 0 else { return }
        if !scrubber.isTracking { scrubber.value = Float(now.seconds / duration) }
        time.text = Self.clock(playing || now.seconds > 0 ? now.seconds : duration)
    }

    private static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return "\(total / 60):" + String(format: "%02d", total % 60)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private let name = UILabel()

    private func addName(_ title: String) {
        name.text = title
        name.font = Tokens.inter(15, .semibold)
        name.textColor = Tokens.text
        name.lineBreakMode = .byTruncatingTail
        addSubview(name)
    }

    /// The video's shape, from its track, so a portrait clip stays portrait.
    private func measure(_ url: URL) {
        Task { [weak self] in
            let asset = AVURLAsset(url: url)
            guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                  let (size, transform) = try? await track.load(.naturalSize, .preferredTransform) else { return }
            let shown = size.applying(transform)
            guard abs(shown.width) > 0 else { return }
            let ratio = abs(shown.height) / abs(shown.width)
            await MainActor.run { self?.aspect = ratio; self?.setNeedsLayout() }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, !attached, video else { return }
        var responder: UIResponder? = next
        while let current = responder, !(current is UIViewController) { responder = current.next }
        guard let parent = responder as? UIViewController else { return }
        attached = true
        parent.addChild(controller)
        controller.view.frame = bounds
        addSubview(controller.view)
        controller.didMove(toParent: parent)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if video {
            controller.view.frame = bounds
            // Never taller than most of the screen, as Tauri's 70vh.
            if let aspect, bounds.width > 0 {
                let height = min((bounds.width * aspect).rounded(), (UIScreen.main.bounds.height * 0.7).rounded())
                if height != reported { reported = height; onHeight(height) }
            }
        } else {
            let pad = Tokens.space3
            name.frame = CGRect(x: Tokens.space4, y: Tokens.space4, width: bounds.width - 2 * Tokens.space4, height: 20)
            let row = name.frame.maxY + pad
            play.frame = CGRect(x: Tokens.space4, y: row, width: 44, height: 44)
            time.frame = CGRect(x: bounds.width - Tokens.space4 - 48, y: row, width: 48, height: 44)
            scrubber.frame = CGRect(x: play.frame.maxX + pad, y: row, width: max(0, time.frame.minX - pad - play.frame.maxX - pad), height: 44)
        }
    }

    func stop() {
        player.pause()
        if Self.playing === self { Self.playing = nil }
        status = nil
        if let ticks { player.removeTimeObserver(ticks); self.ticks = nil }
        if attached {
            controller.willMove(toParent: nil)
            controller.view.removeFromSuperview()
            controller.removeFromParent()
        }
        player.replaceCurrentItem(with: nil)
    }
}
