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

final class TaskFaceView: DrawnFace, NSViewToolTipOwner {
    var act = TaskFace.Actions()
    var origin = ""

    private var look: TaskLook?
    private var selected = false
    private var hovering = false
    private(set) var drawing: TaskDrawing?
    /// The width it is drawn at.
    private var drawn: CGFloat = 0
    /// The tone under a row that is selected or under the pointer.
    private let ground = CALayer()
    private let ink = CardInkLayer(), mark = CardInkLayer(), note = CardInkLayer()
    /// The tick in the box and the line through the words. They stay when the
    /// task is open again, drawn to nothing.
    private let tick = CAShapeLayer(), strike = CAShapeLayer()
    private var pressed: Target?
    private var spoken: [DrawnPartElement] = []

    /// What a click acts on.
    private enum Target { case mark, origin, row }

    override init(frame: NSRect) {
        super.init(frame: frame)
        ground.cornerCurve = .continuous
        layer?.sublayers = [ground, ink, strike, mark, note]
        mark.addSublayer(tick)
        for line in [tick, strike] {
            line.fillColor = nil
            line.strokeEnd = 0
        }
        tick.lineCap = .round
        tick.lineJoin = .round
        change = { [weak self] in self?.hover($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: What it shows

    /// Its height for `width`.
    func height(of look: TaskLook, at width: CGFloat) -> CGFloat {
        look.drawing(width: measure(width)).height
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

    /// The tick lands: the disc grows out of the ring, the tick draws itself in
    /// it, a line goes through the words as they fade to muted. Opened again,
    /// the line goes back.
    private func land(done: Bool) {
        if done { mark.move(from: (0.6, 1), to: 1, opacity: 1, on: KoreTokensGen.Motion.bouncy) }
        if !MacTokens.reduceMotion {
            let spring = KoreTokensGen.Motion.smooth
            for line in done ? [tick, strike] : [strike] {
                let sweep = CASpringAnimation(perceptualDuration: spring.duration, bounce: 1 - spring.damping)
                sweep.keyPath = "strokeEnd"
                sweep.fromValue = line.presentation()?.strokeEnd ?? (done ? 0 : 1)
                sweep.toValue = done ? 1 : 0
                sweep.duration = sweep.settlingDuration
                line.add(sweep, forKey: "strokeEnd")
            }
        }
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
        let width = layoutWidth
        if drawing == nil || drawn != width {
            let drawing = look.drawing(width: width)
            drawn = width
            self.drawing = drawing
            ink.drawing = drawing.ink
            mark.drawing = drawing.mark
            note.drawing = drawing.origin
            tick.strokeEnd = look.done ? 1 : 0
            strike.strokeEnd = drawing.strike == nil ? 0 : 1
            if let line = drawing.strike { strike.path = line }
            tint()
            speak(drawing.parts)
            tips()
        }
        guard let drawing else { return }
        ink.fit(CGRect(x: 0, y: 0, width: width, height: drawing.height), on: self)
        mark.fit(drawing.rect(of: .mark) ?? .zero, on: self)
        strike.frame = ink.frame
        let side = TaskDrawing.markSide * 0.75, line = TaskTick.line(side)
        tick.frame = mark.bounds.insetBy(dx: (mark.bounds.width - side) / 2, dy: (mark.bounds.height - side) / 2)
        tick.path = TaskTick().path(in: tick.bounds).cgPath
        tick.lineWidth = line.lineWidth
        for part in [tick, strike] { part.contentsScale = ink.contentsScale }
        note.fit(drawing.rect(of: .origin) ?? .zero, on: self)
    }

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
            tick.strokeColor = MacTokens.ns(.textOnAccent).cgColor
            strike.strokeColor = MacTokens.ns(.textMuted).cgColor
        }
        CATransaction.commit()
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
            case .flag, .person:
                element.setAccessibilityRole(.image)
                element.setAccessibilityLabel(part.label)
            case .words, .embed, .detail:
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
