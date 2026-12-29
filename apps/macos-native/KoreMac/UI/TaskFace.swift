import AppKit
import SwiftUI

/// A task's row at rest as one AppKit view: its words, day, person and note
/// drawn once (`TaskDrawing`) on layers that only move while the page scrolls.
/// A click on the box ticks it, one on its note opens the note, one anywhere
/// else is the row's.
struct TaskFace: NSViewRepresentable {
    struct Actions {
        var tick: () -> Void = {}
        var click: (NSEvent.ModifierFlags) -> Void = { _ in }
        var open: () -> Void = {}
        var menu: () -> NSMenu = { NSMenu() }
    }

    let look: TaskLook
    let selected: Bool
    /// The whole name of its note, for the tooltip.
    let origin: String
    let act: Actions

    func makeNSView(context: Context) -> TaskFaceView { TaskFaceView() }

    func updateNSView(_ view: TaskFaceView, context: Context) {
        view.act = act
        view.origin = origin
        view.show(look, selected: selected)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: TaskFaceView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        guard width > 0 else { return .zero }
        return CGSize(width: width, height: view.height(of: look, at: width))
    }
}

final class TaskFaceView: PointerSense.Sensor, NSViewToolTipOwner {
    var act = TaskFace.Actions()
    var origin = ""

    private var look: TaskLook?
    private var selected = false
    private var hovering = false
    private(set) var drawing: TaskDrawing?
    /// The width it was last measured at, and the one it is drawn at.
    private var measured: CGFloat = 0, drawn: CGFloat = 0
    /// The tone under a row that is selected or under the pointer.
    private let ground = CALayer()
    private let ink = CardInkLayer(), mark = CardInkLayer(), note = CardInkLayer()
    private var pressed: Target?
    private var spoken: [DrawnPartElement] = []

    /// What a click acts on.
    private enum Target { case mark, origin, row }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        ground.cornerCurve = .continuous
        layer?.sublayers = [ground, ink, mark, note]
        change = { [weak self] in self?.hover($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: What it shows

    /// Its height for `width`, laid out at whole points as a card is.
    func height(of look: TaskLook, at width: CGFloat) -> CGFloat {
        measured = width.rounded(.down)
        return look.drawing(width: measured).height
    }

    func show(_ look: TaskLook, selected: Bool) {
        if selected != self.selected {
            self.selected = selected
            spoken.forEach { $0.setAccessibilitySelected(selected) }
            tint()
        }
        guard look != self.look else { return }
        let was = self.look
        self.look = look
        drawing = nil
        needsLayout = true
        if let was, was.done != look.done, window != nil { land(done: look.done) }
    }

    /// The tick lands: the disc grows into its place and the words fade to muted.
    private func land(done: Bool) {
        if done { mark.move(from: (0.6, 0), to: 1, opacity: 1, on: KoreTokensGen.Motion.bouncy) }
        let fade = CATransition()
        fade.duration = KoreTokensGen.Motion.fade
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ink.add(fade, forKey: "contents")
    }

    override func layout() {
        super.layout()
        guard let look, bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        ground.frame = bounds.insetBy(dx: -MacTokens.space2, dy: 0)
        ground.cornerRadius = MacTokens.radiusMd
        let width = abs(measured - bounds.width) < 1 ? measured : bounds.width.rounded(.down)
        if drawing == nil || drawn != width {
            let drawing = look.drawing(width: width)
            drawn = width
            self.drawing = drawing
            ink.drawing = drawing.ink
            mark.drawing = drawing.mark
            note.drawing = drawing.origin
            speak(drawing.parts)
            tips()
        }
        guard let drawing else { return }
        ink.fit(CGRect(x: 0, y: 0, width: width, height: drawing.height), on: self)
        mark.fit(drawing.rect(of: .mark) ?? .zero, on: self)
        note.fit(drawing.rect(of: .origin) ?? .zero, on: self)
    }

    override var wantsUpdateLayer: Bool { true }

    /// The inks as they are now: AppKit asks again for a new look or accent.
    override func updateLayer() {
        tint()
        for part in [ink, mark, note] { part.setNeedsDisplay() }
    }

    private func tint() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            ground.backgroundColor = selected ? MacTokens.ns(.accentSoft).cgColor : hovering ? MacTokens.ns(.surfaceHover).cgColor : nil
        }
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

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
    }

    // MARK: Pointer

    private func hover(_ over: Bool) {
        hovering = over
        tint()
        tips()
    }

    /// The flag's and the note's names, only while the pointer is on the row.
    private func tips() {
        removeAllToolTips()
        guard hovering, let look, let drawing else { return }
        if look.priority > 0, let flag = drawing.parts.first(where: { $0.kind == .flag }) { addToolTip(flag.rect, owner: self, userData: nil) }
        if let note = drawing.rect(of: .origin) { addToolTip(note, owner: self, userData: nil) }
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        drawing?.rect(of: .origin)?.contains(point) == true ? origin : PriorityFlag.name(look?.priority ?? 0)
    }

    private func target(at point: NSPoint) -> Target {
        if drawing?.rect(of: .mark)?.contains(point) == true { return .mark }
        if drawing?.rect(of: .origin)?.contains(point) == true { return .origin }
        return .row
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        !isHidden && bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { return rightMouseDown(with: event) }
        let target = self.target(at: convert(event.locationInWindow, from: nil))
        pressed = target
        sink(target, true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressed else { return }
        sink(pressed, target(at: convert(event.locationInWindow, from: nil)) == pressed)
    }

    override func mouseUp(with event: NSEvent) {
        guard let target = pressed else { return }
        pressed = nil
        sink(target, false)
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point), self.target(at: point) == target else { return }
        switch target {
        case .mark: act.tick()
        case .origin: act.open()
        case .row: act.click(event.modifierFlags)
        }
    }

    private func sink(_ target: Target, _ held: Bool) {
        switch target {
        case .mark: mark.press(held, scale: 0.88)
        case .origin: note.press(held, opacity: 0.6)
        case .row: break
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? { act.menu() }

    // MARK: Keyboard

    /// In the Tab order where its box is: with keyboard navigation on, and
    /// never by a click, which leaves the keys with the list.
    override var acceptsFirstResponder: Bool {
        guard NSApp.isFullKeyboardAccessEnabled else { return false }
        return NSApp.currentEvent.map { ![.leftMouseDown, .rightMouseDown].contains($0.type) } ?? true
    }
    override var focusRingMaskBounds: NSRect { drawing?.rect(of: .mark) ?? .zero }
    override func drawFocusRingMask() { NSBezierPath(ovalIn: focusRingMaskBounds).fill() }

    override func keyDown(with event: NSEvent) {
        guard event.charactersIgnoringModifiers == " " else { return super.keyDown(with: event) }
        act.tick()
    }

    // MARK: VoiceOver

    /// The row is no element of its own: its box, its words and what stands
    /// beside them are, as they were when each was a view.
    private func speak(_ parts: [TaskDrawing.Part]) {
        spoken = parts.map { part in
            let element = DrawnPartElement(part.rect, of: self)
            element.setAccessibilityParent(self)
            switch part.kind {
            case .mark, .origin:
                element.setAccessibilityRole(.button)
                element.setAccessibilityLabel(part.label)
                element.press = { [weak self] in
                    if part.kind == .mark { self?.act.tick() } else { self?.act.open() }
                }
            case .person:
                element.setAccessibilityRole(.image)
                element.setAccessibilityLabel(part.label)
            case .words, .embed, .flag, .detail:
                element.setAccessibilityRole(.staticText)
                element.setAccessibilityValue(part.label)
                element.press = { [weak self] in self?.act.click([]) }
            }
            if part.kind == .embed { element.setAccessibilityIdentifier("task.embed") }
            element.setAccessibilitySelected(selected)
            element.menu = { [weak self] in
                guard let self else { return }
                act.menu().popUp(positioning: nil, at: CGPoint(x: part.rect.minX, y: part.rect.maxY), in: self)
            }
            return element
        }
    }

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { spoken }
    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        spoken.first { $0.accessibilityFrame().contains(point) } ?? spoken.first
    }
}

/// A part of a drawn view for VoiceOver: it stays where the view draws it, so
/// a page that scrolls has nothing to tell it.
final class DrawnPartElement: DrawnControlElement {
    var menu: (@MainActor () -> Void)?
    private weak var face: NSView?
    private let rect: CGRect

    init(_ rect: CGRect, of face: NSView) {
        self.rect = rect
        self.face = face
        super.init()
    }

    override func accessibilityFrame() -> NSRect {
        // Accessibility asks on the main thread.
        MainActor.assumeIsolated {
            guard let face, let window = face.window else { return .zero }
            return window.convertToScreen(face.convert(rect, to: nil))
        }
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard let menu else { return false }
        MainActor.assumeIsolated { menu() }
        return true
    }
}
