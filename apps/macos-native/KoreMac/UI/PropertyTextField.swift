import AppKit
import CoreText
import SwiftUI

/// The words of a property typed in place: one text view at rest and under
/// the keyboard. SwiftUI's own field draws with a second one while it is being
/// typed in, on another line, so the words moved at every click. It fills its
/// row, so a click anywhere on it is a click on the text.
struct PropertyTextField: NSViewRepresentable {
    @Binding var text: String
    let label: String
    let keyboard: PropertyKeyboard
    /// The keyboard came, or left.
    let typing: (Bool) -> Void
    /// Esc: the words go back to what they were.
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// A row drawn again is not sent the keyboard again.
    func makeNSView(context: Context) -> PropertyTextView {
        let view = PropertyTextView.make()
        view.asked = keyboard.asked
        view.delegate = context.coordinator
        view.setAccessibilityLabel(label)
        return view
    }

    func updateNSView(_ view: PropertyTextView, context: Context) {
        context.coordinator.parent = self
        view.typing = typing
        view.wear(MacTokens.scaledInter(MacTokens.textXs), inks: MacInks.shared.version, quiet: context.environment.quietPropertyValue)
        view.show(text)
        guard view.asked != keyboard.asked else { return }
        view.asked = keyboard.asked
        if keyboard.asked > 0 { DispatchQueue.main.async { [weak view] in view?.takeKeyboard() } }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PropertyTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 0
        guard width > 1, width.isFinite else { return CGSize(width: 0, height: PropertyRowMetrics.height) }
        return CGSize(width: width, height: nsView.height(width: width))
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PropertyTextField

        init(_ parent: PropertyTextField) { self.parent = parent }

        func textDidChange(_ note: Notification) {
            guard let view = note.object as? PropertyTextView else { return }
            view.wordsChanged()
            parent.text = view.string
        }

        /// Frontmatter text is one line: a pasted break is a space.
        func textView(_ view: NSTextView, shouldChangeTextIn range: NSRange, replacementString words: String?) -> Bool {
            guard let words, words.contains(where: \.isNewline) else { return true }
            view.insertText(InlineField.oneLine(words), replacementRange: range)
            return false
        }

        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            // A word being composed (Japanese, an accent) keeps its keys.
            guard let view = view as? PropertyTextView, !view.hasMarkedText() else { return false }
            switch selector {
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)),
                 #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): parent.keyboard.step(.leave)
            case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertTabIgnoringFieldEditor(_:)): parent.keyboard.step(.next)
            case #selector(NSResponder.insertBacktab(_:)): parent.keyboard.step(.previous)
            case #selector(NSResponder.moveUp(_:)) where view.isOnEdgeLine(last: false): parent.keyboard.step(.previous)
            case #selector(NSResponder.moveDown(_:)) where view.isOnEdgeLine(last: true): parent.keyboard.step(.next)
            case #selector(NSResponder.cancelOperation(_:)):
                parent.cancel()
                parent.keyboard.step(.leave)
            default: return false
            }
            return true
        }

        /// Typing here is undone here; the note hears of the finished value.
        func undoManager(for view: NSTextView) -> UndoManager? { (view as? PropertyTextView)?.edits }
    }
}

final class PropertyTextView: NSTextView {
    var typing: ((Bool) -> Void)?
    /// The last time the keyboard was sent here (`PropertyCursor`).
    var asked = 0
    let edits = UndoManager()
    private let lines = PropertyTextLines()
    private var look: (font: NSFont, inks: Int, quiet: Bool)?
    private var face: [NSAttributedString.Key: Any] = [:]
    private var heights: [CGFloat: CGFloat] = [:]
    private var isLeavingWindow = false

    static func make() -> PropertyTextView {
        let view = PropertyTextView(usingTextLayoutManager: true)
        view.textLayoutManager?.delegate = view.lines
        view.isRichText = false
        view.usesFontPanel = false
        view.allowsUndo = true
        view.isVerticallyResizable = false
        view.isContinuousSpellCheckingEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.drawsBackground = false
        view.focusRingType = .none
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.updateDragTypeRegistration()
        return view
    }

    /// What is dragged over a row is the note's to take.
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [] }

    override func accessibilityRole() -> NSAccessibility.Role? { .textField }
    override func accessibilityPlaceholderValue() -> String? { "Empty" }

    // MARK: The words

    /// The row's face: the font at the interface's size, the text's ink, a step
    /// quieter for a field outside the note's types.
    func wear(_ font: NSFont, inks: Int, quiet: Bool) {
        guard look?.font != font || look?.inks != inks || look?.quiet != quiet else { return }
        look = (font, inks, quiet)
        lines.baseline = font.ascender.rounded()
        textContainerInset = NSSize(width: 0, height: PropertyRowMetrics.textInset)
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = PropertyRowMetrics.textLine
        style.maximumLineHeight = PropertyRowMetrics.textLine
        let digits: [NSFontDescriptor.FeatureKey: Int] = [.typeIdentifier: kNumberSpacingType, .selectorIdentifier: kMonospacedNumbersSelector]
        let cut = NSFont(descriptor: font.fontDescriptor.addingAttributes([.featureSettings: [digits]]), size: font.pointSize) ?? font
        face = [.font: cut, .foregroundColor: MacTokens.ns(quiet ? .textSecondary : .text), .paragraphStyle: style]
        typingAttributes = face
        defaultParagraphStyle = style
        insertionPointColor = MacTokens.ns(.accent)
        selectedTextAttributes = [.backgroundColor: MacTokens.ns(.accentSoft)]
        textStorage?.setAttributes(face, range: NSRange(location: 0, length: textStorage?.length ?? 0))
        wordsChanged()
    }

    /// Shows `words` in place of what is there, unless they are the ones being typed.
    func show(_ words: String) {
        guard string != words else { return }
        textStorage?.setAttributedString(NSAttributedString(string: words, attributes: face))
        edits.removeAllActions()
        wordsChanged()
    }

    func wordsChanged() {
        heights = [:]
        invalidateIntrinsicContentSize()
    }

    /// The row's height for its words at `width`, asked at several widths in
    /// one layout pass, so on a layout beside the view's own.
    func height(width: CGFloat) -> CGFloat {
        if let known = heights[width] { return known }
        let content = NSTextContentStorage(), layout = NSTextLayoutManager()
        content.addTextLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.textContainer = container
        content.attributedString = NSAttributedString(string: string, attributes: face)
        layout.ensureLayout(for: layout.documentRange)
        let text = max(PropertyRowMetrics.textLine, layout.usageBoundsForTextContainer.height)
        let height = max(PropertyRowMetrics.height, (text + 2 * PropertyRowMetrics.textInset).rounded(.up))
        heights[width] = height
        return height
    }

    /// Whether the caret is on the first or the last line of the text.
    func isOnEdgeLine(last: Bool) -> Bool {
        let selection = selectedRange(), length = (string as NSString).length
        func middle(_ at: Int) -> CGFloat { firstRect(forCharacterRange: NSRange(location: at, length: 0), actualRange: nil).midY }
        return abs(middle(last ? NSMaxRange(selection) : selection.location) - middle(last ? length : 0)) < 1
    }

    // MARK: The keyboard

    /// Reached with a key, the value is selected whole, as in any field.
    func takeKeyboard() {
        guard let window, window.makeFirstResponder(self) else { return }
        selectAll(nil)
        scrollToVisible(bounds)
    }

    /// One click goes from an open card to the words, as from any other row.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        typing?(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        // A word being composed is kept as it stands.
        if hasMarkedText() { unmarkText() }
        // Before the keyboard goes: a selection set after it brings the caret back.
        setSelectedRange(NSRange(location: 0, length: 0))
        guard super.resignFirstResponder() else { return false }
        edits.removeAllActions()
        // Its row is going: the row itself writes the value.
        if !isLeavingWindow { typing?(false) }
        return true
    }

    override func viewWillMove(toWindow window: NSWindow?) {
        isLeavingWindow = window == nil
        super.viewWillMove(toWindow: window)
    }
}

/// Puts the lines on whole points, where SwiftUI draws the name beside them:
/// the font's own ascent ends between two pixels.
private final class PropertyTextLines: NSObject, NSTextLayoutManagerDelegate {
    var baseline: CGFloat = 0

    func textLayoutManager(_ manager: NSTextLayoutManager, textLayoutFragmentFor location: NSTextLocation, in element: NSTextElement) -> NSTextLayoutFragment {
        let fragment = Fragment(textElement: element, range: element.elementRange)
        fragment.baseline = baseline
        return fragment
    }

    private final class Fragment: NSTextLayoutFragment {
        var baseline: CGFloat = 0

        override func draw(at point: CGPoint, in context: CGContext) {
            guard let line = textLineFragments.first else { return }
            let own = line.typographicBounds.minY + line.glyphOrigin.y
            super.draw(at: CGPoint(x: point.x, y: point.y + baseline - own), in: context)
        }
    }
}
