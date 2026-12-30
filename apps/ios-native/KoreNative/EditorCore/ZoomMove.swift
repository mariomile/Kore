import Foundation

/// The part of a note a zoom shows, kept on its block while the note changes.
///
/// Foundation only, no view or layout calls.
extension BlockModel {
    /// `zoom` once `replaced` of the note took `delta` more characters; `text`
    /// is the note after it. Any edit may come: a key in the page, an Undo of
    /// what was written around it, a change from another device. It is
    /// `elsewhere` when its first line went and the page shows the block there now.
    static func moved(_ zoom: NSRange, replacing replaced: NSRange, by delta: Int, in text: NSString) -> (zoom: NSRange, elsewhere: Bool) {
        let start = zoom.location, end = NSMaxRange(zoom), gone = NSMaxRange(replaced)
        // Lines after the page changed. What is written right at its end is its own.
        if replaced.location > end || replaced.location == end && replaced.length > 0 { return (zoom, false) }
        if replaced.location < start {
            let next = NSRange(location: start + delta, length: zoom.length)
            if gone <= start || delta == 0, startsLine(next.location, in: text) { return (next, false) }
            // Its first line went into the one above, or was taken back.
            return (zoomRange(in: text, at: replaced.location) ?? NSRange(location: 0, length: 0), true)
        }
        var last = max(end, gone) + delta
        // The break after its last line went too: that line goes on.
        if last > start, !startsLine(last, in: text) { last = NSMaxRange(text.lineRange(for: NSRange(location: last, length: 0))) }
        return (NSRange(location: start, length: last - start), false)
    }

    private static func startsLine(_ at: Int, in text: NSString) -> Bool { at == 0 || text.character(at: at - 1) == 10 }
}
