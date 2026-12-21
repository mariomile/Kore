import AppKit
import SwiftUI

/// A YouTube Preview as its line says it, and the moments the note saved of
/// it. The card keeps it while the words around it change, so a playing
/// video plays on.
final class MacVideoPreview {
    struct Source: Equatable {
        let url: String
        let video: VideoSnapshot
        /// Its poster may come from the web (never for a private note).
        let remote: Bool
    }

    var source: Source { didSet { if source != oldValue { onChange?() } } }
    var moments: [LinkLooks.Moment] = [] {
        didSet { if !moments.elementsEqual(oldValue, by: { $0 == $1 }) { onChange?() } }
    }
    var onChange: (() -> Void)?
    var id: String { source.video.id }

    init(_ source: Source) { self.source = source }
}

/// A YouTube Preview that plays inside the note (Tauri's youtube-preview.ts):
/// the poster until Play, then YouTube's player in its place, docked to the
/// window's corner while the card is out of view. Under it, the saved moments
/// as chips that play from there. Nothing loads from YouTube until Play.
final class MacVideoCard: NSView, MacKeptCard {
    nonisolated static func startHeight(width: CGFloat) -> CGFloat {
        pictureHeight(pictureWidth(width)) + MacTokens.space2 + MacTokens.rowSingle
    }
    private nonisolated static func pictureWidth(_ room: CGFloat) -> CGFloat { max(0, min(MacPostEmbed.maxWidth, room)) }
    private nonisolated static func pictureHeight(_ width: CGFloat) -> CGFloat { (width * 9 / 16).rounded() }

    private let preview: MacVideoPreview
    private let onHeight: (CGFloat) -> Void
    /// Writes the playing second into the note.
    private let saveMoment: (Int) -> Void
    private let poster = MacVideoPoster()
    private let chips = NSHostingView(rootView: MacMomentChips())
    private var stage: MacVideoStage?
    private var dock: MacVideoDock?
    /// Where the video plays in the card.
    private var slot = CGRect.zero
    private var watches: [NSObjectProtocol] = []
    private var drawnWidth: CGFloat = 0
    private var reported: CGFloat = 0

    init(preview: MacVideoPreview, onHeight: @escaping (CGFloat) -> Void, saveMoment: @escaping (Int) -> Void) {
        self.preview = preview
        self.onHeight = onHeight
        self.saveMoment = saveMoment
        super.init(frame: .zero)
        poster.target = self
        poster.action = #selector(playFromPoster)
        addSubview(poster)
        addSubview(chips)
        preview.onChange = { [weak self] in
            self?.drawnWidth = 0
            self?.needsLayout = true
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    var id: String { preview.id }
    var isKept: Bool { stage != nil }

    /// The player of the video `id`, when it is the one playing, in this
    /// note or another.
    static func playing(_ id: String) -> MacVideoStage? {
        guard let card = MacPlayback.owner as? MacVideoCard, card.id == id else { return nil }
        return card.stage
    }

    // MARK: Layout

    override func layout() {
        super.layout()
        let width = Self.pictureWidth(bounds.width)
        guard width > 0 else { return }
        if width != drawnWidth {
            drawnWidth = width
            poster.embed = MacPostEmbed(url: preview.source.url, content: .video(preview.source.video), column: width, indent: 0, remote: preview.source.remote)
            chips.rootView = MacMomentChips(moments: preview.moments, width: width,
                                            play: { [weak self] in self?.play(from: $0) }, save: { [weak self] in self?.save() })
        }
        let picture = CGRect(x: 0, y: 0, width: width, height: Self.pictureHeight(width))
        poster.frame = picture
        slot = picture
        if stage != nil { slot.size.height += MacVideoStage.barHeight }
        if dock == nil { stage?.frame = slot }
        chips.frame = CGRect(x: 0, y: slot.maxY + MacTokens.space2, width: width, height: chips.fittingSize.height)
        let height = chips.frame.maxY
        guard abs(height - reported) >= 0.5 else { return }
        reported = height
        // The line grows after this pass: it is the text that lays out then.
        DispatchQueue.main.async { [weak self] in self?.onHeight(height) }
    }

    // MARK: Playing

    /// A Preview's own address may name where it starts.
    @objc private func playFromPoster() { play(from: LinkLooks.moment(preview.source.url)?.seconds ?? 0) }

    /// Plays from `seconds`; a video already playing seeks.
    func play(from seconds: Int) {
        if let playing = Self.playing(id) { return playing.seek(seconds) }
        let made = MacVideoStage(id: id, start: seconds)
        made.onSave = { [weak self] in self?.save() }
        made.onClose = { [weak self] in self?.stop() }
        made.onTick = { [weak self] in self?.follow() }
        stage = made
        poster.isHidden = true
        addSubview(made)
        needsLayout = true
        MacPlayback.claim(self) { [weak self] in self?.stop() }
        watchScrolling()
        DispatchQueue.main.async { [weak self] in self?.follow() }
    }

    /// Saving needs a second to save: a video not playing starts first.
    private func save() {
        if let playing = Self.playing(id) { saveMoment(playing.seconds) } else { play(from: 0) }
    }

    private func stop() {
        guard let stage else { return }
        self.stage = nil
        stopWatching()
        stage.end()
        stage.removeFromSuperview()
        dock?.close()
        dock = nil
        poster.isHidden = false
        needsLayout = true
        MacPlayback.release(self)
    }

    // MARK: Docking

    /// Over its card while any of it shows, in the window's corner while none does.
    private func follow() {
        guard let stage, let window else { return }
        let away = isHiddenOrHasHiddenAncestor || !slot.intersects(visibleRect)
        guard away != (dock != nil) else { return }
        if away {
            dock = MacVideoDock(stage, over: window)
        } else {
            addSubview(stage)
            stage.docked = false
            dock?.close()
            dock = nil
            needsLayout = true
        }
    }

    /// The note may scroll by itself or inside a longer page (the daily stream).
    private func watchScrolling() {
        stopWatching()
        var ancestor = superview
        while let view = ancestor {
            if let clip = view as? NSClipView {
                clip.postsBoundsChangedNotifications = true
                watches.append(NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.follow() }
                })
            }
            ancestor = view.superview
        }
    }

    private func stopWatching() {
        watches.forEach(NotificationCenter.default.removeObserver)
        watches = []
    }

    override func viewDidHide() {
        super.viewDidHide()
        follow()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        follow()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard stage != nil else { return }
        if window != nil {
            watchScrolling()
        } else {
            // The note closed. A pane moving hands the card to its new window in the same turn.
            DispatchQueue.main.async { if self.window == nil { self.stop() } }
        }
    }

    override func removeFromSuperview() {
        super.removeFromSuperview()
        stop()
    }
}

/// The poster, one big Play button drawn as the Preview is (`MacPostEmbed`).
private final class MacVideoPoster: NSButton {
    var embed: MacPostEmbed? {
        didSet {
            needsDisplay = true
            guard case .video(let video) = embed?.content else { return }
            setAccessibilityLabel(video.title.isEmpty ? "Play video" : "Play \(video.title)")
        }
    }
    private var arrived: NSObjectProtocol?

    init() {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        arrived = NotificationCenter.default.addObserver(forName: MacWebImages.arrived, object: nil, queue: .main) { [weak self] note in
            guard let source = note.object as? String else { return }
            MainActor.assumeIsolated {
                if self?.embed?.pictures.contains(source) == true { self?.needsDisplay = true }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { if let arrived { NotificationCenter.default.removeObserver(arrived) } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let embed else { return }
        embed.draw(at: .zero, images: embed.images)
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        alphaValue = flag ? 0.85 : 1
    }

    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: MacTokens.radiusXl, yRadius: MacTokens.radiusXl).fill() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// The moments saved of a video, each a chip that plays from there, then
/// "+ Save moment" (Tauri's youtube-moments-plugin.ts).
struct MacMomentChips: View {
    var moments: [LinkLooks.Moment] = []
    var width: CGFloat = 0
    var play: (Int) -> Void = { _ in }
    var save: () -> Void = {}

    var body: some View {
        ChipFlow {
            ForEach(Array(moments.enumerated()), id: \.offset) { _, moment in
                let clock = LinkLooks.clock(moment.seconds)
                MacVideoPill(label: moment.label.isEmpty ? clock : "\(clock) \(moment.label)", ink: MacTokens.accentSoftText, fill: MacTokens.accentSoft) { play(moment.seconds) }
                    .accessibilityLabel("Play from \(clock)")
            }
            MacSaveMomentPill(save: save)
        }
        .frame(width: width, alignment: .leading)
    }
}

/// "+ Save moment", under a video and in its docked player.
struct MacSaveMomentPill: View {
    let save: () -> Void

    var body: some View {
        MacVideoPill(label: "+ Save moment", ink: MacTokens.textSecondary, fill: MacTokens.surfaceActive, action: save)
            .accessibilityLabel("Save this moment to the note")
    }
}

private struct MacVideoPill: View {
    let label: String
    let ink: Color
    let fill: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label).font(MacTokens.control.weight(.medium)).monospacedDigit().foregroundStyle(ink).lineLimit(1)
                .padding(.horizontal, MacTokens.space3).frame(height: MacTokens.rowSingle)
                .background(Capsule().fill(fill)).contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
    }
}
