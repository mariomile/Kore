import AppKit

/// Where a page is being read: the first line wholly in sight, and how far
/// under the window's top it stands.
struct ReadingPlace {
    fileprivate let line: NSTextLocation
    fileprivate let offset: CGFloat
    /// The text's length when it was taken: once words are written, `line` is
    /// another line.
    fileprivate let length: Int
    /// Where the page is scrolled to keep it.
    fileprivate var scroll: CGFloat
}

/// A page whose lines wrap again keeps the line being read where it was, for
/// as long as the reader leaves the page there.
extension MacNoteTextView {
    /// The longest note, in characters, laid out whole each time its lines
    /// wrap again. A longer one stays where it is scrolled, over other lines.
    static let heldLength = 60_000

    /// Nil at the page's top, which the header holds in place by itself, in a
    /// row of a longer page, which scrolls nothing, and in a very long note.
    var readingPlace: ReadingPlace? {
        guard !embedded, string.utf16.count <= Self.heldLength, let clip = enclosingScrollView?.contentView, let manager = textLayoutManager,
              let content = manager.textContentManager else { return nil }
        let top = clip.bounds.minY - textContainerOrigin.y
        guard top > 0, let first = manager.textLayoutFragment(for: CGPoint(x: 0, y: top)) else { return nil }
        var place: ReadingPlace?
        manager.enumerateTextLayoutFragments(from: first.rangeInElement.location, options: []) { fragment in
            for line in fragment.textLineFragments {
                guard let start = content.location(fragment.rangeInElement.location, offsetBy: line.characterRange.location) else { continue }
                let offset = fragment.layoutFragmentFrame.minY + line.typographicBounds.minY - top
                place = ReadingPlace(line: start, offset: offset, length: string.utf16.count, scroll: clip.bounds.minY)
                if offset >= 0 { return false }
            }
            return true
        }
        return place
    }

    /// Scrolls the page so the line it holds is back at its place. The note is
    /// laid out whole first. TextKit only guesses the height of lines it has
    /// not laid out: guessed above, the page slides under the reader once it
    /// learns it; guessed below, a scroll can jump over hundreds of lines.
    func keepPlace() {
        guard var place = heldPlace, !isLayingOut, let scroll = enclosingScrollView, let layout = textLayoutManager else { return }
        guard string.utf16.count == place.length else { heldPlace = nil; return }
        let clip = scroll.contentView
        layingOut {
            for _ in 0..<4 {
                layout.ensureLayout(for: layout.documentRange)
                guard let away = distance(from: place), abs(away) > 0.5 else { break }
                clip.setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: max(0, clip.bounds.minY + away)))
                // First as tall as the text, or the scroll is cut short.
                sizeToFit()
                layout.textViewportLayoutController.layoutViewport()
            }
        }
        place.scroll = clip.bounds.minY
        heldPlace = place
        scroll.reflectScrolledClipView(clip)
    }

    /// How far the held line stands from its place.
    private func distance(from place: ReadingPlace) -> CGFloat? {
        guard let clip = enclosingScrollView?.contentView, let layout = textLayoutManager,
              let content = layout.textContentManager, let fragment = layout.textLayoutFragment(for: place.line) else { return nil }
        let start = content.offset(from: fragment.rangeInElement.location, to: place.line)
        let line = fragment.textLineFragments.last { $0.characterRange.location <= start }
        let top = fragment.layoutFragmentFrame.minY + (line?.typographicBounds.minY ?? 0) + textContainerOrigin.y
        return top - place.offset - clip.bounds.minY
    }

    /// The first scroll that isn't the page's own layout lets the line go.
    /// While the window's edge is pulled nobody scrolls: AppKit moved the page,
    /// and it goes back to its line.
    func releasePlace() {
        edgeProbe("bounds", stack: true)
        if EdgeProbe.cure, inLiveResize { return keepPlace() }
        guard let place = heldPlace, !isLayingOut, let clip = enclosingScrollView?.contentView,
              abs(clip.bounds.minY - place.scroll) > 0.5 else { return }
        heldPlace = nil
    }
}

enum EdgeProbe {
    static let cure = !ProcessInfo.processInfo.arguments.contains("-KoreEdgeUncured")
    static let on = ProcessInfo.processInfo.arguments.contains("-KoreEdgeProbe")
    @MainActor static var last: CGFloat = -1
    static func write(_ words: String) {
        let url = URL(fileURLWithPath: "/tmp/kore-edge.log")
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data((words + "\n").utf8))
        try? handle.close()
    }
}

extension MacNoteTextView {
    func edgeProbe(_ what: String, stack: Bool = false) {
        guard EdgeProbe.on, !embedded, let clip = enclosingScrollView?.contentView else { return }
        let now = clip.bounds.minY
        if stack, abs(now - EdgeProbe.last) <= 0.5 { return }
        let before = EdgeProbe.last
        EdgeProbe.last = now
        let held = heldPlace.map { "held at \(Int($0.scroll))" } ?? "none held"
        var words = "\(what) y \(Int(before))>\(Int(now)) view \(Int(frame.width))x\(Int(frame.height)) clip \(Int(clip.bounds.width)) box \(Int(textContainer?.size.width ?? 0)) live \(inLiveResize) own \(isLayingOut) \(held)"
        if stack, !isLayingOut {
            words += "\n    " + Thread.callStackSymbols.dropFirst(3).prefix(24).map { (line: String) -> String in
                let parts = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
                return parts.count > 3 ? "\(parts[1]): \(parts[3...].joined(separator: " ").prefix(90))" : line
            }.joined(separator: "\n    ")
        }
        EdgeProbe.write(words)
    }
}
