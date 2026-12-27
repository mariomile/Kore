import Foundation

/// What a block zoom shows and where it leads back to (Tauri's
/// block-zoom-target): the lines of a block, and the path of enclosing
/// sections and list items above it, outermost first.
enum BlockZoomPath {
    struct Crumb: Equatable {
        /// The whole line, for a bar that fits it to the room it has.
        let title: String
        /// The zoom this crumb leads to; nil is the whole note.
        let range: NSRange?

        /// The title cut short, for a bar that does not measure.
        var label: String {
            title.count <= 28 ? title : title.prefix(27).trimmingCharacters(in: .whitespaces) + "…"
        }
    }

    /// The lines a zoom into the block at `location` shows: a heading's
    /// section, else its block (BlockModel.zoomRange).
    static func zoomRange(in text: NSString, at location: Int) -> NSRange? {
        BlockModel.zoomRange(in: text, at: location)
    }

    /// A crumb's words: the line without its markers, ids, links and tags.
    static func title(_ line: String) -> String {
        var title = EmbedSyntax.pageTitle(line.trimmingCharacters(in: .whitespacesAndNewlines))
        if let m = title.range(of: #"^#{1,6} "#, options: .regularExpression) { title = String(title[m.upperBound...]) }
        title = title.replacingOccurrences(of: #"(^|\s)#\p{L}[\p{L}\p{N}/_-]*"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? "Untitled" : title
    }

    /// The note, then the titles and list items that hold the block that
    /// starts at `start`, outermost first. The first crumb is the note's `# `
    /// title, or "Note".
    static func crumbs(in text: NSString, above start: Int, titleLine: NSRange?) -> [Crumb] {
        let note = Crumb(title: titleLine.map { title(text.substring(with: $0)) } ?? "Note", range: nil)
        let (frontmatter, fences) = BlockModel.protectedRanges(text)
        let target = NoteLine(at: min(start, max(0, text.length - 1)), in: text)
        var path: [Crumb] = []
        // What holds the block, line by line up: how far in it is, and how
        // high a title has to be to hold it too.
        var width = BlockModel.width(of: text.substring(with: target.range))
        var level = target.isTitle ? target.level ?? 7 : 7
        var cursor = target.range.location
        let top = frontmatter.map(NSMaxRange) ?? 0
        while cursor > top, width > 0 || level > 1 {
            var line = text.lineRange(for: NSRange(location: cursor - 1, length: 0))
            let fence = fences.last { NSLocationInRange(line.location, $0) }
            if let fence { line = text.lineRange(for: NSRange(location: fence.location, length: 0)) }
            cursor = line.location
            let raw = text.substring(with: line)
            guard line.location != titleLine?.location, !BlockModel.isBlank(raw) else { continue }
            let inset = BlockModel.width(of: raw), isItem = fence == nil && BlockModel.isItem(raw)
            guard inset < width || inset == width && !isItem else { continue }
            var holds = isItem
            if isItem {
                level = 7
            } else if fence == nil, BlockModel.isHeading(raw), let height = NoteLine(line, in: text).level, height < level {
                level = height
                holds = true
            }
            width = inset
            if holds { path.insert(Crumb(title: title(raw), range: zoomRange(in: text, at: line.location)), at: 0) }
        }
        return [note] + path
    }
}
