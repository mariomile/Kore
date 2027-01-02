import UIKit

/// Two fingers on a picture resize it: the picture follows them, rests at a
/// third, half or all of the column with a tap in the hand, and its embed
/// takes the width when they lift (ImageWidthEdit), one step of Undo.
final class PicturePinch: NSObject, UIGestureRecognizerDelegate {
    private struct Held {
        /// The note as the fingers found it, which `embed` is a place in.
        let note: String
        let embed: NSRange
        let size: CGSize
        let column: CGFloat
        let widest: CGFloat
        /// The width it takes when its embed asks for none.
        let own: CGFloat
        var width: CGFloat
    }

    private weak var view: UITextView?
    private weak var note: NoteEditor.Coordinator?
    private let pinch = UIPinchGestureRecognizer()
    private var held: Held?

    init(view: UITextView, note: NoteEditor.Coordinator) {
        self.view = view
        self.note = note
        super.init()
        pinch.addTarget(self, action: #selector(pinched))
        pinch.delegate = self
        view.addGestureRecognizer(pinch)
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard note?.blockSelector?.active != true else { return false }
        return takes(gesture)
    }

    /// Whether the fingers are on a picture it resizes.
    func takes(_ gesture: UIGestureRecognizer) -> Bool {
        guard let view, view.isEditable else { return false }
        return picture(at: gesture.location(in: view)) != nil
    }

    /// The page may have begun to scroll under the first finger: `pinched` stops it.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        other === view?.panGestureRecognizer
    }

    /// The picture under `point` on a line of pictures alone.
    private func picture(at point: CGPoint) -> Held? {
        guard let view, let note, let hit = note.fragment(at: point, in: view), let own = hit.fragment.ownPicture(at: hit.point),
              let content = view.textLayoutManager?.textContentManager, let element = hit.fragment.textElement?.elementRange else { return nil }
        let at = content.offset(from: content.documentRange.location, to: element.location) + own.index
        guard let atom = ImageAtoms.pictureLine(at: at, in: view.textStorage.string as NSString)?.atoms.first(where: { $0.range.location == at }),
              let pixels = (view as? NoteTextView)?.images?.size(atom.source) else { return nil }
        return Held(note: view.textStorage.string, embed: atom.range, size: own.frame.size, column: own.column,
                    widest: EmbedImage.fitted(pixels, width: own.column).width,
                    own: EmbedImage.fitted(pixels, width: min(own.column, pixels.width)).width, width: own.frame.width)
    }

    @objc private func pinched() {
        guard let view else { return }
        switch pinch.state {
        case .began:
            begin(at: pinch.location(in: view))
            // The scroll that had begun ends here.
            view.panGestureRecognizer.isEnabled = false
            view.panGestureRecognizer.isEnabled = true
        case .changed: resize(by: pinch.scale)
        case .ended: finish(keeping: true)
        case .cancelled, .failed: finish(keeping: false)
        default: break
        }
    }

    /// Two fingers came down around `point`; false when no picture is there.
    @discardableResult
    func begin(at point: CGPoint) -> Bool {
        held = picture(at: point)
        return held != nil
    }

    func resize(by scale: CGFloat) {
        guard var held else { return }
        guard isAsHeld(held) else { return finish(keeping: false) }
        let settled = ImageWidthEdit.settled(held.size.width * scale, column: held.column, widest: held.widest)
        guard settled.width != held.width else { return }
        if settled.isStop { Haptics.selection() }
        held.width = settled.width
        self.held = held
        draw(held, stretched: (held.embed.location, held.width, held.size))
    }

    /// Whether the note is the one the fingers found: a sync or an agent may
    /// have written it since, and the picture is somewhere else, or gone.
    private func isAsHeld(_ held: Held) -> Bool { view.map { (held.note as NSString).isEqual(to: $0.textStorage.string) } ?? false }

    private func draw(_ held: Held, stretched: (Int, CGFloat, CGSize)?) {
        guard let view, let note else { return }
        note.styler.stretched = stretched
        note.styler.restyleLines(view.textStorage, at: [held.embed.location])
    }

    func finish(keeping: Bool) {
        guard let view, let note, let held else { return }
        self.held = nil
        // The headings under it moved.
        defer { (view as? NoteTextView)?.chromeChanged() }
        guard isAsHeld(held) else {
            note.styler.stretched = nil
            return note.styler.restyleLines(view.textStorage, at: [TextChange.line(held.embed.location, from: held.note, to: view.textStorage.string)])
        }
        let old = (view.textStorage.string as NSString).substring(with: held.embed)
        let new = ImageWidthEdit.written(old, width: held.width == held.own ? nil : Int(held.width))
        guard keeping, note.styler.stretched != nil, new != old else { return draw(held, stretched: nil) }
        note.styler.stretched = nil
        var caret = view.selectedRange
        if caret.location >= NSMaxRange(held.embed) { caret.location += (new as NSString).length - held.embed.length }
        view.edit(held.embed, new, selecting: view.isFirstResponder ? caret : nil)
        note.textViewDidChange(view)
    }
}
