import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A note's card as one AppKit view: its picture, its words drawn once
/// (`CardDrawing`) and the surface under them, on layers that only move while
/// the page scrolls. A click opens the note, a drag carries it to a folder.
struct CardFace: NSViewRepresentable {
    let path: String
    let content: CardContent
    let open: () -> Void
    let menu: () -> NSMenu

    func makeNSView(context: Context) -> CardFaceView { CardFaceView() }

    func updateNSView(_ view: CardFaceView, context: Context) {
        view.path = path
        view.open = open
        view.actions = menu
        view.show(content)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: CardFaceView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        guard width > 0 else { return .zero }
        return CGSize(width: width, height: view.height(of: content, at: width))
    }
}

/// A hover, a press and a drag are AppKit's; `PointerSense.Sensor` says when
/// the pointer is on the card and not on something over the window.
final class CardFaceView: PointerSense.Sensor, NSDraggingSource {
    var path = ""
    var open: () -> Void = {}
    var actions: () -> NSMenu = { NSMenu() }

    private var content: CardContent?
    private var drawing: CardDrawing?
    /// The width it was last measured at, and the one it is drawn at.
    private var measured: CGFloat = 0, drawn: CGFloat = 0
    /// Everything that sinks when the card is pressed.
    private let card = CALayer()
    /// The two shadows of grid-card-classes.ts, the lifted one faded in over
    /// the resting one: only an opacity moves, never a blur.
    private let lifted = CALayer(), resting = CALayer()
    private let clip = CALayer(), picture = CardPictureLayer(), ink = CardInkLayer()
    /// On a dark ground a shadow shows little: a hairline keeps a dark picture a card.
    private let edge = CALayer()
    private var pressedAt: NSPoint?
    private var faces: Task<Void, Never>?
    private var arrivals: NSObjectProtocol?

    static let radius: CGFloat = 16

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        for shape in [lifted, resting, clip, edge] { shape.cornerRadius = Self.radius; shape.cornerCurve = .continuous }
        lifted.opacity = 0
        for (shape, opacity, blur, drop) in [(lifted, Float(0.1), CGFloat(8), CGFloat(4)), (resting, 0.05, 1.5, 1)] {
            shape.shadowColor = .black
            shape.shadowOpacity = opacity
            shape.shadowRadius = blur
            shape.shadowOffset = CGSize(width: 0, height: drop)
        }
        clip.masksToBounds = true
        edge.borderWidth = 1
        clip.sublayers = [picture, ink]
        card.sublayers = [lifted, resting, clip, edge]
        layer?.addSublayer(card)
        change = { [weak self] in self?.lift($0) }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityIdentifier("note.card")
        arrivals = NotificationCenter.default.addObserver(forName: LinkPreviews.changed, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated { self?.linkArrived(note.object as? String) }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        faces?.cancel()
        if let arrivals { NotificationCenter.default.removeObserver(arrivals) }
    }

    // MARK: What it shows

    /// Its height for `width`. The words are laid out at whole points, and the
    /// layout below keeps the ones measured here: a frame a hair wider or
    /// narrower would wrap them another way.
    func height(of content: CardContent, at width: CGFloat) -> CGFloat {
        measured = width.rounded(.down)
        return Self.pictureHeight(content, width: measured) + content.drawing(width: measured).height
    }

    private static func pictureHeight(_ content: CardContent, width: CGFloat) -> CGFloat {
        content.look?.picture.map { (width / $0.shown).rounded() } ?? 0
    }

    func show(_ content: CardContent) {
        guard content != self.content else { return }
        self.content = content
        drawing = nil
        needsLayout = true
    }

    private func linkArrived(_ url: String?) {
        guard let url, drawing?.links.contains(url) == true else { return }
        drawing = nil
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let content, bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        // Placed by its middle: a pressed card is scaled, and a frame set then would be wrong.
        card.bounds = bounds
        card.position = CGPoint(x: bounds.midX, y: bounds.midY)
        for part in [lifted, resting, clip, edge] where part.frame != bounds {
            part.frame = bounds
        }
        if resting.shadowPath?.boundingBox.size != bounds.size {
            let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous).path(in: bounds).cgPath
            lifted.shadowPath = shape
            resting.shadowPath = shape
        }
        let width = abs(measured - bounds.width) < 1 ? measured : bounds.width.rounded(.down)
        let top = Self.pictureHeight(content, width: width)
        picture.isHidden = top == 0
        picture.frame = CGRect(x: 0, y: 0, width: bounds.width, height: top)
        picture.show(window == nil ? nil : content.look?.picture?.file, on: self)
        if drawing == nil || drawn != width {
            let drawing = content.drawing(width: width)
            drawn = width
            self.drawing = drawing
            ink.drawing = drawing
            setAccessibilityLabel(content.spoken(drawing))
            readFaces(drawing.faces)
        }
        ink.fit(CGRect(x: 0, y: top, width: width, height: drawing?.height ?? 0), on: self)
    }

    /// The faces of the X posts in its words, drawn once they are read.
    private func readFaces(_ files: [CardFile]) {
        faces?.cancel()
        let missing = files.filter { CardPictures.shared.cached($0) == nil }
        guard !missing.isEmpty else { return }
        faces = Task { [weak self] in
            for file in missing { _ = await CardPictures.shared.picture(file) }
            guard !Task.isCancelled else { return }
            self?.ink.setNeedsDisplay()
        }
    }

    override var wantsUpdateLayer: Bool { true }

    /// The inks as they are now: AppKit asks again for a new look or accent.
    override func updateLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for shape in [lifted, resting] { shape.backgroundColor = MacTokens.ns(.surface).cgColor }
            edge.borderColor = MacTokens.borderNS.cgColor
        }
        edge.isHidden = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) != .darkAqua
        picture.tint(on: self)
        ink.setNeedsDisplay()
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        needsLayout = true
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    /// Off screen the card lets its picture go; the shared cache decides what stays.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
        if window == nil { picture.show(nil, on: self) }
    }

    // MARK: Hover and press

    private func lift(_ up: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.15)
        CATransaction.setAnimationTimingFunction(MacTokens.easeSwift)
        lifted.opacity = up ? 1 : 0
        CATransaction.commit()
    }

    /// `KorePress` for a layer: it sinks a little and dims while held.
    private func press(_ held: Bool) {
        let scale: CGFloat = held ? 0.99 : 1, opacity: Float = held ? 0.85 : 1
        guard card.opacity != opacity else { return }
        let from = card.presentation() ?? card
        let still = MacTokens.reduceMotion, spring = KoreTokensGen.Motion.snappy
        let moves: [(String, Any?, Any)] = [("transform.scale", from.value(forKeyPath: "transform.scale"), scale), ("opacity", from.opacity, opacity)]
        for (key, start, end) in moves {
            let motion: CABasicAnimation = still ? CABasicAnimation() : CASpringAnimation(perceptualDuration: spring.duration, bounce: 1 - spring.damping)
            motion.keyPath = key
            motion.fromValue = start
            motion.toValue = end
            motion.duration = (motion as? CASpringAnimation)?.settlingDuration ?? KoreTokensGen.Motion.fade
            card.add(motion, forKey: key)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        card.transform = CATransform3DMakeScale(scale, scale, 1)
        card.opacity = opacity
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        !isHidden && bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { return rightMouseDown(with: event) }
        pressedAt = event.locationInWindow
        press(true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressedAt else { return }
        let now = event.locationInWindow
        guard hypot(now.x - start.x, now.y - start.y) > 4 else { return }
        pressedAt = nil
        press(false)
        carry(event)
    }

    override func mouseUp(with event: NSEvent) {
        guard pressedAt != nil else { return }
        pressedAt = nil
        press(false)
        if bounds.contains(convert(event.locationInWindow, from: nil)) { open() }
    }

    override func menu(for event: NSEvent) -> NSMenu? { actions() }

    // MARK: Drag onto a folder

    private func carry(_ event: NSEvent) {
        let item = NSPasteboardItem()
        item.setData(Data(path.utf8), forType: NSPasteboard.PasteboardType(UTType.koreNote.identifier))
        let dragged = NSDraggingItem(pasteboardWriter: item)
        let title = CardDrawing.plain(content?.title ?? "", MacTokens.textXs, ink: .text), inset = MacTokens.space2
        let size = CGSize(width: min(CardDrawing.width(of: title), bounds.width) + 2 * inset, height: CardDrawing.lineHeight(MacTokens.textXs) + 2 * inset)
        let at = convert(event.locationInWindow, from: nil)
        let look = effectiveAppearance
        let chip = NSImage(size: size, flipped: true) { rect in
            look.performAsCurrentDrawingAppearance { title.draw(with: rect.insetBy(dx: inset, dy: inset), options: [.usesLineFragmentOrigin, .usesFontLeading]) }
            return true
        }
        dragged.setDraggingFrame(CGRect(x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height), contents: chip)
        beginDraggingSession(with: [dragged], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? [.copy, .move, .generic] : []
    }

    // MARK: Keyboard and VoiceOver

    /// In the Tab order where buttons are: with keyboard navigation on.
    override var acceptsFirstResponder: Bool { NSApp.isFullKeyboardAccessEnabled }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(cgPath: RoundedRectangle(cornerRadius: Self.radius, style: .continuous).path(in: bounds).cgPath).fill()
    }

    override func keyDown(with event: NSEvent) {
        guard ["\r", " ", "\u{3}"].contains(event.charactersIgnoringModifiers) else { return super.keyDown(with: event) }
        open()
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? { self }
    override func accessibilityPerformPress() -> Bool { open(); return true }
    override func accessibilityPerformShowMenu() -> Bool {
        actions().popUp(positioning: nil, at: CGPoint(x: bounds.midX, y: bounds.midY), in: self)
        return true
    }
}

/// A note's own picture across the top of its card: filled, its middle kept.
/// It fades in the first time; one still in memory is there at once.
final class CardPictureLayer: CALayer {
    private var file: CardFile?
    private var reading: Task<Void, Never>?
    /// "No preview", where the file cannot be drawn.
    private let nothing = CardInkLayer()

    @MainActor func show(_ file: CardFile?, on view: NSView) {
        nothing.fit(CGRect(origin: .zero, size: bounds.size), on: view)
        guard file != self.file else { return }
        self.file = file
        reading?.cancel()
        nothing.removeFromSuperlayer()
        contentsGravity = .resizeAspectFill
        masksToBounds = true
        contents = file.flatMap(CardPictures.shared.cached)
        guard let file, contents == nil else { return }
        reading = Task { @MainActor [weak self, weak view] in
            let drawn = await CardPictures.shared.picture(file)
            guard !Task.isCancelled, let self, let view else { return }
            guard let drawn else { return self.sayNothing(of: file, on: view) }
            let fade = CATransition()
            fade.duration = KoreTokensGen.Motion.fade
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.add(fade, forKey: "contents")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.contents = drawn
            CATransaction.commit()
        }
    }

    @MainActor private func sayNothing(of file: CardFile, on view: NSView) {
        let words = CardDrawing.plain("No preview", MacTokens.text2xs, ink: .textSecondary)
        let side: CGFloat = 20, wide = CardDrawing.width(of: words), tall = CardDrawing.lineHeight(MacTokens.text2xs)
        let start = (bounds.width - side - MacTokens.space2 - wide) / 2
        var drawing = CardDrawing()
        drawing.place(icon: file.kind.icon, .textSecondary, in: CGRect(x: start, y: (bounds.height - side) / 2, width: side, height: side))
        drawing.place(words, in: CGRect(x: start + side + MacTokens.space2, y: (bounds.height - tall) / 2, width: wide, height: tall))
        nothing.drawing = drawing
        nothing.fit(CGRect(origin: .zero, size: bounds.size), on: view)
        addSublayer(nothing)
    }

    @MainActor func tint(on view: NSView) {
        view.effectiveAppearance.performAsCurrentDrawingAppearance { backgroundColor = MacTokens.ns(.surfaceHover).cgColor }
        nothing.setNeedsDisplay()
    }
}
