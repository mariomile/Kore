import Foundation

/// Git conflict markers in a note's own text (`<<<<<<< `, `=======`,
/// `>>>>>>> `), as Tauri's conflict-markers.ts reads them: a sync merge from
/// the Mac or another tool leaves them in the file. Pure text, so the note
/// view can show both sides and resolve by splicing the raw file.
enum ConflictMarkers {
    enum Keep { case ours, theirs, both }

    struct Side: Equatable {
        var label: String
        var text: String
    }

    enum Segment: Equatable {
        case text(String)
        case conflict(ours: Side, theirs: Side)
    }

    private enum Section { case text, ours, theirs }

    private static func lines(_ source: String) -> [(raw: String, line: String)] {
        source.components(separatedBy: "\n").map { raw in (raw, raw.hasSuffix("\r") ? String(raw.dropLast()) : raw) }
    }

    /// Whether the text holds a complete block outside fenced code.
    static func present(in source: String) -> Bool {
        source.contains("<<<<<<< ") && NoteMerge.hasConflictMarkers(source)
    }

    /// Plain text and complete blocks in file order. An unterminated block
    /// flows back into the text verbatim, marker lines included.
    static func parse(_ source: String) -> [Segment] {
        var segments: [Segment] = []
        var text: [String] = []
        var pending: [String] = []
        var ours: [String] = []
        var theirs: [String] = []
        var oursLabel = ""
        var section = Section.text
        func flush() {
            if !text.isEmpty { segments.append(.text(text.joined(separator: "\n"))); text = [] }
        }
        for (raw, line) in lines(source) {
            switch section {
            case .text:
                if line.hasPrefix("<<<<<<< ") {
                    section = .ours
                    oursLabel = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces)
                    pending = [raw]; ours = []; theirs = []
                } else {
                    text.append(raw)
                }
            case .ours:
                pending.append(raw)
                if line == "=======" { section = .theirs } else { ours.append(raw) }
            case .theirs:
                if line.hasPrefix(">>>>>>> ") {
                    flush()
                    segments.append(.conflict(
                        ours: Side(label: oursLabel, text: ours.joined(separator: "\n")),
                        theirs: Side(label: String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces), text: theirs.joined(separator: "\n"))))
                    section = .text
                    pending = []
                } else {
                    pending.append(raw)
                    theirs.append(raw)
                }
            }
        }
        if section != .text { text += pending }
        flush()
        return segments
    }

    /// Every block resolved by keeping one side, or both (ours first). Text
    /// outside the blocks is untouched; an unterminated block keeps what
    /// was selected.
    static func resolve(_ source: String, keep: Keep) -> String {
        var out: [String] = []
        var section = Section.text
        for (raw, line) in lines(source) {
            switch section {
            case .text:
                if line.hasPrefix("<<<<<<< ") { section = .ours } else { out.append(raw) }
            case .ours:
                if line == "=======" { section = .theirs } else if keep != .theirs { out.append(raw) }
            case .theirs:
                if line.hasPrefix(">>>>>>> ") { section = .text } else if keep != .ours { out.append(raw) }
            }
        }
        return out.joined(separator: "\n")
    }

    /// The sides of the first complete block, for the buttons' names.
    static func labels(_ source: String) -> (ours: String, theirs: String)? {
        for case .conflict(let ours, let theirs) in parse(source) {
            return ours.label.isEmpty || theirs.label.isEmpty ? nil : (ours.label, theirs.label)
        }
        return nil
    }

    static func blockCount(_ source: String) -> Int {
        parse(source).filter { if case .conflict = $0 { true } else { false } }.count
    }
}
