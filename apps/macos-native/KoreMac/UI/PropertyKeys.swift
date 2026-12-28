import AppKit
import SwiftUI

/// Where a key pressed on a property's value sends the keyboard.
enum PropertyStep { case next, previous, leave }

/// The value the keyboard is sent to. `asked` counts, so sending it twice to
/// one value asks twice.
struct PropertyCursor: Equatable {
    let key: String
    let asked: Int

    enum Target: Equatable { case value(String), note, stay }

    /// Past the last value the keyboard goes on to the note's text; before
    /// the first there is nowhere to go.
    static func step(_ step: PropertyStep, from key: String, in order: [String]) -> Target {
        guard step != .leave, let at = order.firstIndex(of: key) else { return .note }
        let next = at + (step == .next ? 1 : -1)
        return next < 0 ? .stay : next < order.count ? .value(order[next]) : .note
    }
}

/// One value's side of the panel's keyboard: the last time it was sent here
/// (0 while it is elsewhere), and how to bring it here or send it on.
struct PropertyKeyboard {
    let asked: Int
    /// The keyboard moved last, not the pointer: a pointer at rest lights
    /// nothing, or two values would look chosen.
    let leads: Bool
    let take: () -> Void
    let step: (PropertyStep) -> Void
    /// A key brought the keyboard to the value.
    let lead: () -> Void
    /// The pointer is on the value.
    let point: () -> Void

    /// A value outside a panel: the keyboard has nowhere else to go.
    static let resting = PropertyKeyboard(asked: 0, leads: false, take: {}, step: { _ in }, lead: {}, point: {})
}

/// The note around the panel: its text view takes the keyboard back.
@MainActor final class PropertyHome {
    fileprivate weak var view: NSView?

    func takeKeyboard() {
        var above = view?.superview
        while let one = above, !(one is NSTextView) { above = one.superview }
        view?.window?.makeFirstResponder(above)
    }
}

struct PropertyHomeView: NSViewRepresentable {
    let home: PropertyHome

    func makeNSView(context: Context) -> NSView { PassView() }
    func updateNSView(_ view: NSView, context: Context) { home.view = view }

    private final class PassView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// The card a value opens. The keyboard comes to the value before the card is
/// up, which also writes a value being typed elsewhere: closing the card gives
/// the keyboard back to whoever had it, and from macOS 27 a window and its
/// popovers share one first responder, so a value that asks for it under an
/// open card takes the caret out of the card's field.
@Observable @MainActor final class PropertyCard {
    @ObservationIgnored fileprivate weak var value: PropertyValueKeys.Catcher?

    private var isUp = false
    @ObservationIgnored private var lastUse: NSEvent.EventType?

    var isOpen: Bool {
        get { isUp }
        set {
            guard newValue != isUp else { return }
            if newValue, let value { value.window?.makeFirstResponder(value) }
            isUp = newValue
            // A key or a click opens it and closes it: the value was used with that.
            lastUse = NSApp.currentEvent?.type
            value?.used(by: lastUse)
            if !newValue {
                NotificationCenter.default.addObserver(self, selector: #selector(closed), name: NSPopover.didCloseNotification, object: nil)
            }
        }
    }

    /// The card going away hands the keyboard to the view that had it. A pick
    /// may have replaced that view meanwhile: then the keyboard is nobody's, and
    /// the new one takes it.
    @objc private func closed(_ note: Notification) {
        NotificationCenter.default.removeObserver(self, name: NSPopover.didCloseNotification, object: nil)
        // After what AppKit and SwiftUI do then.
        DispatchQueue.main.async { [weak self] in
            // Opened again meanwhile, the keyboard is for its new card.
            guard let self, !self.isUp, let value = self.value else { return }
            value.takeIfFree()
            value.used(by: self.lastUse)
        }
    }
}

/// Whether a value has the keyboard, and what it was used with last: with a
/// key it wears its ring, with the pointer it does not.
enum PropertyHold: Equatable { case none, pointer, keys }

/// A value that is not typed in place, under the keyboard: Return or Space
/// opens it, Tab and the arrows pass it. AppKit holds the keyboard here
/// because the panel sits inside the note's text view: a key or a menu
/// command (Paste, Delete) this view let through would edit the note.
struct PropertyValueKeys: NSViewRepresentable {
    enum Key: Equatable { case open, clear, left, right, digit(Int) }

    let keyboard: PropertyKeyboard
    var card: PropertyCard? = nil
    let name: String
    let press: (Key) -> Void
    @Binding var hold: PropertyHold

    /// A row drawn again is not sent the keyboard again.
    func makeNSView(context: Context) -> Catcher { Catcher(asked: keyboard.asked, hold: hold) }

    func updateNSView(_ view: Catcher, context: Context) {
        view.step = keyboard.step
        view.press = press
        view.tell = { hold = $0 }
        view.setAccessibilityLabel(name)
        card?.value = view
        view.asked = keyboard.asked
    }

    final class Catcher: NSView {
        var step: (PropertyStep) -> Void = { _ in }
        var press: (Key) -> Void = { _ in }
        var tell: (PropertyHold) -> Void = { _ in }
        private var byKeys = false
        private(set) var hold: PropertyHold { didSet { if hold != oldValue { tell(hold) } } }
        var asked: Int {
            didSet {
                guard asked != oldValue, asked > 0 else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.window?.makeFirstResponder(self) == true else { return }
                    self.used()
                }
            }
        }

        init(asked: Int, hold: PropertyHold) {
            self.asked = asked
            self.hold = hold
            super.init(frame: .zero)
            setAccessibilityRole(.group)
            setAccessibilityIdentifier("property.focused")
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code") }

        /// VoiceOver reads the value the keyboard is on.
        override func isAccessibilityElement() -> Bool { window?.firstResponder === self }
        override var acceptsFirstResponder: Bool { true }
        override var focusRingType: NSFocusRingType { get { .none } set {} }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func accessibilityHitTest(_ point: NSPoint) -> Any? { nil }

        override func becomeFirstResponder() -> Bool {
            note(NSApp.currentEvent?.type)
            hold = byKeys ? .keys : .pointer
            scrollToVisible(bounds)
            return true
        }

        override func resignFirstResponder() -> Bool {
            hold = .none
            return true
        }

        /// If SwiftUI makes this view again under the keyboard, the new one comes
        /// in first; then the old one goes, and AppKit gives the keyboard to the
        /// window without a word to either. So the new one asks once both are done.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, hold != .none else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                self.takeIfFree()
                if window.firstResponder !== self { self.hold = .none }
            }
        }

        /// Takes the keyboard when nobody else has it.
        func takeIfFree() {
            guard let window, window.firstResponder === window else { return }
            window.makeFirstResponder(self)
        }

        /// The value was used with `event`, a key or a click.
        func used(by event: NSEvent.EventType? = NSApp.currentEvent?.type) {
            note(event)
            if hold != .none { hold = byKeys ? .keys : .pointer }
        }

        /// A card gives the keyboard back a moment after it closes, on any
        /// event: one that is neither a key nor a click changes nothing.
        private func note(_ event: NSEvent.EventType?) {
            switch event {
            case .keyDown?, .keyUp?: byKeys = true
            case .leftMouseDown?, .leftMouseUp?: byKeys = false
            default: break
            }
        }

        override func keyDown(with event: NSEvent) {
            guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return }
            used(by: .keyDown)
            // Held, Return and Space open a value once: a checkbox would flicker.
            func open() { if !event.isARepeat { press(.open) } }
            switch event.specialKey {
            case .tab?: step(event.modifierFlags.contains(.shift) ? .previous : .next)
            case .backTab?, .upArrow?: step(.previous)
            case .downArrow?: step(.next)
            case .leftArrow?: press(.left)
            case .rightArrow?: press(.right)
            case .carriageReturn?, .enter?: open()
            case .delete?, .backspace?, .deleteForward?: press(.clear)
            default:
                if event.keyCode == 53 { step(.leave) }
                else if event.characters == " " { open() }
                else if let digit = event.characters.flatMap({ Int($0) }) { press(.digit(digit)) }
            }
        }

        // The Edit menu's commands stop here, greyed out.
        @objc func cut(_ sender: Any?) {}
        @objc func copy(_ sender: Any?) {}
        @objc func paste(_ sender: Any?) {}
        @objc func pasteAsPlainText(_ sender: Any?) {}
        @objc func delete(_ sender: Any?) {}
        override func selectAll(_ sender: Any?) {}
    }
}

extension PropertyValueKeys.Catcher: NSUserInterfaceValidations {
    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool { false }
}

/// The value column of a row: its tone under the pointer and while its picker
/// is open, and the accent ring of a control under the keyboard (docs/design.md,
/// Focus). Both reach past the value's edge, so the value itself stays on the
/// column, and never change the row's size.
struct PropertyValueTone: View {
    let hovering: Bool
    var picking = false
    var focused = false

    var body: some View {
        RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous)
            .fill(picking ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear)
            .decoration {
                if focused { RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).strokeBorder(MacTokens.accent, lineWidth: 2) }
            }
            .padding(.leading, -PropertyRowMetrics.toneReach)
    }
}

/// A picked value (a date, an option, a relation, stars): one box the pointer
/// and the keyboard both act on.
struct PropertyValueBox<Content: View>: View {
    let name: String
    let keyboard: PropertyKeyboard
    /// The one its picker is in, when it has one.
    var card: PropertyCard? = nil
    /// The whole box answers a click.
    var clickable = true
    let press: (PropertyValueKeys.Key) -> Void
    @ViewBuilder let content: () -> Content
    @State private var hovering = false
    @State private var hold = PropertyHold.none

    var body: some View {
        let picking = card?.isOpen ?? false
        // The stack keeps the box one view. Without it SwiftUI puts the frame and
        // the keyboard's view on whichever face is shown, "Empty" or the value,
        // and makes them again as one gives way to the other.
        ZStack(alignment: .leading, content: content)
            .frame(maxWidth: .infinity, minHeight: PropertyRowMetrics.height, alignment: .leading)
            .background(PropertyValueKeys(keyboard: keyboard, card: card, name: name, press: press, hold: $hold))
            .background(PropertyValueTone(hovering: hovering && clickable && !keyboard.leads, picking: picking, focused: hold == .keys && !picking))
            .onPointerMove { place in
                hovering = place != nil
                if place != nil { keyboard.point() }
            }
            // Its ring on, no other value stays lit under a pointer at rest.
            .onChange(of: hold) { _, now in if now == .keys { keyboard.lead() } }
    }
}
