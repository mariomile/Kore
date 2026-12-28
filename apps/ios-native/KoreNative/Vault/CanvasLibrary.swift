import Foundation

/// The Canvases page's model (core canvas/library.ts): which boards the
/// vault holds, which are archived, and how each one looks shrunk to a card.
enum CanvasLibrary {
    /// One `.canvas` file, as the Canvases page lists it.
    struct Entry: Identifiable, Equatable, Sendable {
        /// Vault-relative path.
        let path: String
        let modified: Date
        /// It sits under a folder named `archive`/`archived`: listed apart, collapsed.
        let archived: Bool
        var id: String { path }
    }

    /// Whether `path` lies inside a folder named `archive` or `archived`, at any depth.
    static func isArchived(_ path: String) -> Bool {
        path.split(separator: "/", omittingEmptySubsequences: false).dropLast().contains { segment in
            let word = segment.trimmingCharacters(in: .whitespaces).lowercased()
            return word == "archive" || word == "archived"
        }
    }

    /// Every `.canvas` file among `files`, most recently edited first.
    static func entries(_ files: [VaultFile]) -> [Entry] {
        let canvases: [Entry] = files.filter { CanvasDocument.isCanvas($0.path) }
            .map { Entry(path: $0.path, modified: $0.modified, archived: isArchived($0.path)) }
        return canvases.sorted(by: newerFirst)
    }

    private static func newerFirst(_ left: Entry, _ right: Entry) -> Bool {
        if left.modified != right.modified { return left.modified > right.modified }
        return left.path.localizedStandardCompare(right.path) == .orderedAscending
    }

    /// The folder a `.canvas` path sits in; `""` for the vault root.
    static func folder(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }

    /// What a card names the folder: its last segment, or Vault at the root.
    static func folderName(_ path: String) -> String {
        let folder = folder(path)
        return folder.isEmpty ? "Vault" : (folder.split(separator: "/").last.map(String.init) ?? folder)
    }

    // MARK: New canvas

    /// Why a canvas can't carry `name` (validateNameSegment), nil when it can.
    static func problem(_ name: String) -> String? {
        let base = baseName(name)
        if base.isEmpty { return "Enter a canvas name." }
        if base.hasPrefix(".") { return "Canvas names cannot start with a dot." }
        if base.contains(where: { "/\\:\0".contains($0) }) { return "Canvas names cannot contain /, \\, or :." }
        return nil
    }

    /// The path of a new canvas named `name` in `folder`, numbered (`Name 2`)
    /// past the files already there, whatever their capitals.
    static func newPath(_ name: String, in folder: String, existing: some Sequence<String>) -> String {
        let base = baseName(name), taken = Set(existing.map { $0.lowercased() })
        let prefix = folder.isEmpty ? "" : folder + "/"
        var path = prefix + base + ".canvas", n = 1
        while taken.contains(path.lowercased()) { n += 1; path = prefix + "\(base) \(n).canvas" }
        return path
    }

    /// Where the canvas at `old` goes when it takes `name`.
    static func path(of name: String, beside old: String) -> String {
        let folder = folder(old)
        return (folder.isEmpty ? "" : folder + "/") + baseName(name) + ".canvas"
    }

    /// Why the canvas at `old` can't take `name`, nil when it can: `problem`,
    /// or another of `existing` in its folder has it.
    static func problem(_ name: String, renaming old: String, existing: some Sequence<String>) -> String? {
        if let problem = problem(name) { return problem }
        let next = path(of: name, beside: old).lowercased()
        guard next != old.lowercased(), existing.contains(where: { $0.lowercased() == next }) else { return nil }
        return "There’s already a canvas with this name in \(folderName(old))."
    }

    private static func baseName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacing(#/\.canvas$/#.ignoresCase(), with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Thumbnail

    /// One card of a thumbnail, in canvas coordinates.
    struct ThumbnailNode: Identifiable, Equatable {
        let id: String
        let isGroup: Bool
        let frame: CGRect
        /// A preset `"1"`–`"6"` or hex, as written.
        let color: String?
        /// Its first line of text, file name, link host or group label.
        let label: String?
    }

    /// A canvas shrunk to its shapes: what a Canvases card draws.
    struct Thumbnail {
        /// The board's bounds, padded.
        let viewBox: CGRect
        /// Groups first, then cards, each in file order (z-order).
        let nodes: [ThumbnailNode]
        let edges: [CanvasDocument.EdgeLayout]
    }

    /// A thumbnail draws at most this many cards: past it, shapes are specks.
    static let maxNodes = 300
    private static let labelMax = 48

    /// The thumbnail of the canvas in a file, or nil when it has no cards.
    static func thumbnail(at url: URL) -> Thumbnail? {
        (try? String(contentsOf: url, encoding: .utf8)).flatMap { try? CanvasDocument.parse($0) }.flatMap { thumbnail($0) }
    }

    /// The thumbnail of `canvas`, or nil when it has no cards.
    static func thumbnail(_ canvas: CanvasDocument) -> Thumbnail? {
        guard let bounds = canvas.bounds else { return nil }
        let pad = max(bounds.width, bounds.height) * 0.04
        let kept = Array(canvas.nodes.prefix(maxNodes))
        let ids = Set(kept.map(\.id))
        let ordered = kept.filter(\.isGroup) + kept.filter { !$0.isGroup }
        let trimmed = CanvasDocument(nodes: kept, edges: canvas.edges.filter { ids.contains($0.from) && ids.contains($0.to) })
        return Thumbnail(
            viewBox: bounds.insetBy(dx: -pad, dy: -pad),
            nodes: ordered.map { ThumbnailNode(id: $0.id, isGroup: $0.isGroup, frame: $0.frame, color: $0.color, label: label($0)) },
            edges: trimmed.edgeLayouts
        )
    }

    static func label(_ node: CanvasDocument.Node) -> String? {
        switch node.kind {
        case .text(let text): return firstLine(text)
        case .file(let path, _):
            let name = path.split(separator: "/").last.map(String.init) ?? path
            return name.lowercased().hasSuffix(".md") ? String(name.dropLast(3)) : name
        case .link(let url):
            guard let host = URL(string: url)?.host else { return url }
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        case .group(let label): return label
        }
    }

    private static let lead = try! NSRegularExpression(pattern: #"^\s*(?:>\s*|(?:[-*+]\s+(?:\[.\]\s+)?|\d+\.\s+)?(?:#{1,6}\s+)?)"#)
    private static let wiki = try! NSRegularExpression(pattern: #"!?\[\[([^\]|#]*)(?:#[^\]|]*)?(?:\|([^\]]*))?\]\]"#)
    private static let markdownLink = try! NSRegularExpression(pattern: #"!?\[([^\]]*)\]\([^)]*\)"#)

    /// The first line with words in it, its markdown marks taken off.
    static func firstLine(_ markdown: String) -> String? {
        for raw in markdown.components(separatedBy: "\n") {
            var line = lead.stringByReplacingMatches(in: raw, range: NSRange(raw.startIndex..., in: raw), withTemplate: "")
            let ns = line as NSString
            var out = ""
            var at = 0
            for match in wiki.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                out += ns.substring(with: NSRange(location: at, length: match.range.location - at))
                if match.range(at: 2).location != NSNotFound {
                    out += ns.substring(with: match.range(at: 2))
                } else {
                    let target = ns.substring(with: match.range(at: 1))
                    out += target.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? target
                }
                at = match.range.location + match.range.length
            }
            out += ns.substring(from: at)
            line = markdownLink.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "$1")
            line = line.filter { !"*_`~".contains($0) }.trimmingCharacters(in: .whitespaces)
            if !line.isEmpty {
                return line.count > labelMax ? String(line.prefix(labelMax - 1)) + "…" : line
            }
        }
        return nil
    }
}
