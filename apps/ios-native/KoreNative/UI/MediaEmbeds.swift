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
        if video { measure(url) } else { addName(title) }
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
        guard window != nil, !attached else { return }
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
            name.frame = CGRect(x: pad, y: pad, width: bounds.width - 2 * pad, height: 20)
            controller.view.frame = CGRect(x: 0, y: name.frame.maxY, width: bounds.width, height: max(0, bounds.height - name.frame.maxY))
        }
    }

    func stop() {
        player.pause()
        if Self.playing === self { Self.playing = nil }
        status = nil
        if attached {
            controller.willMove(toParent: nil)
            controller.view.removeFromSuperview()
            controller.removeFromParent()
        }
        player.replaceCurrentItem(with: nil)
    }
}
