import UIKit

/// The find bar's search over a note, as the page shows it: UIKit's text
/// search with matches inside hidden syntax left out, highlighting and
/// replacing through the text view, and the caret put back on close.
final class NoteFinder: NSObject, UIFindInteractionDelegate, UITextSearching {
    typealias DocumentIdentifier = AnyHashable?
    private weak var view: NoteTextView?
    private var caretBeforeFind: NSRange?

    init(view: NoteTextView) { self.view = view }

    // MARK: Session

    func findInteraction(_ interaction: UIFindInteraction, sessionFor view: UIView) -> UIFindSession? {
        UITextSearchingFindSession(searchableObject: self)
    }

    func findInteraction(_ interaction: UIFindInteraction, didBegin session: UIFindSession) {
        caretBeforeFind = view?.selectedRange
    }

    func findInteraction(_ interaction: UIFindInteraction, didEnd session: UIFindSession) {
        guard let view else { return }
        view.clearAllDecoratedFoundText()
        if let place = caretBeforeFind, NSMaxRange(place) <= view.textStorage.length { view.selectedRange = place }
        caretBeforeFind = nil
    }

    // MARK: Searching

    var selectedTextRange: UITextRange? { view?.selectedTextRange }

    /// Every visible match of `query`, first to last.
    func matches(_ query: String, options: UITextSearchOptions) -> [NSRange] {
        guard let view, !query.isEmpty else { return [] }
        // Whether a match is hidden is in its style.
        view.fill?.styleAll()
        let text = view.textStorage.string as NSString
        var compare = options.stringCompareOptions
        compare.remove(.backwards)
        var found: [NSRange] = []
        var from = 0
        while from < text.length {
            let hit = text.range(of: query, options: compare, range: NSRange(location: from, length: text.length - from))
            guard hit.location != NSNotFound, hit.length > 0 else { break }
            from = NSMaxRange(hit)
            if Self.wordMatches(hit, in: text, method: options.wordMatchMethod), !view.isHidden(hit) { found.append(hit) }
        }
        return found
    }

    private func textRange(_ range: NSRange) -> UITextRange? {
        guard let view, let start = view.position(from: view.beginningOfDocument, offset: range.location),
              let end = view.position(from: start, offset: range.length) else { return nil }
        return view.textRange(from: start, to: end)
    }

    func performTextSearch(queryString: String, options: UITextSearchOptions, resultAggregator: UITextSearchAggregator<AnyHashable?>) {
        for hit in matches(queryString, options: options) {
            if let range = textRange(hit) { resultAggregator.foundRange(range, searchString: queryString, document: nil) }
        }
        resultAggregator.finishedSearching()
    }

    func compare(_ foundRange: UITextRange, toRange: UITextRange, document: AnyHashable??) -> ComparisonResult {
        view?.compare(foundRange, toRange: toRange, document: document) ?? .orderedSame
    }

    func decorate(foundTextRange: UITextRange, document: AnyHashable??, usingStyle style: UITextSearchFoundTextStyle) {
        view?.decorate(foundTextRange: foundTextRange, document: document, usingStyle: style)
    }

    func clearAllDecoratedFoundText() { view?.clearAllDecoratedFoundText() }

    var supportsTextReplacement: Bool { view?.isEditable ?? false }

    func shouldReplace(foundTextRange: UITextRange, document: AnyHashable??, withText text: String) -> Bool {
        view?.isEditable ?? false
    }

    /// A replace is the editor's own undoable edit, saved like typing.
    func replace(foundTextRange: UITextRange, document: AnyHashable??, withText text: String) {
        guard let view else { return }
        let start = view.offset(from: view.beginningOfDocument, to: foundTextRange.start)
        let length = view.offset(from: foundTextRange.start, to: foundTextRange.end)
        view.edit(NSRange(location: start, length: length), text)
        view.delegate?.textViewDidChange?(view)
    }

    /// Replace All: every visible match, last first so the earlier ones hold, as one undo step.
    func replaceAll(queryString: String, options: UITextSearchOptions, withText text: String) {
        guard let view else { return }
        let hits = matches(queryString, options: options)
        guard !hits.isEmpty else { return }
        for hit in hits.reversed() { view.edit(hit, text) }
        view.delegate?.textViewDidChange?(view)
    }

    func willHighlight(foundTextRange: UITextRange, document: AnyHashable??) {
        view?.willHighlight(foundTextRange: foundTextRange, document: document)
    }

    func scrollRangeToVisible(_ range: UITextRange, inDocument document: AnyHashable??) {
        guard let view else { return }
        view.scrollRangeToVisible(NSRange(location: view.offset(from: view.beginningOfDocument, to: range.start), length: view.offset(from: range.start, to: range.end)))
    }

    static func wordMatches(_ found: NSRange, in text: NSString, method: UITextSearchOptions.WordMatchMethod) -> Bool {
        let isWord = { (index: Int) -> Bool in
            guard index >= 0, index < text.length, let scalar = Unicode.Scalar(text.character(at: index)) else { return false }
            return CharacterSet.alphanumerics.contains(scalar)
        }
        switch method {
        case .startsWith: return !isWord(found.location - 1)
        case .fullWord: return !isWord(found.location - 1) && !isWord(NSMaxRange(found))
        default: return true
        }
    }
}
