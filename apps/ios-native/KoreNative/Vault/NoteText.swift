import Foundation

/// A note as the list shows it, and small edits to its frontmatter. What a
/// note means is read in one place, `Index/IndexedNote.swift`.
enum NoteText {
    struct Summary {
        let title: String
        let preview: String
        var pinned = false
        var aliases: [String] = []
        var pinOrder: Double? = nil
        /// The note's first `# ` heading, named or not.
        var heading: String? = nil
    }

    /// A note's row, read as the index reads it: its title wherever the
    /// heading stands, and the first words under it.
    static func summarize(_ text: String, path: String, naming: NoteNaming = .standard) -> Summary {
        let note = IndexedNote(path: path, source: text, layout: NoteLayout(daily: naming.daily, templates: "templates", byFileName: naming.byFileName))
        return Summary(title: note.title, preview: note.preview, pinned: note.frontmatter.pin.isPinned, aliases: note.aliases, pinOrder: note.frontmatter.pin.order, heading: note.heading)
    }

    /// A row from the first 4 KB when they name the note, else from all of it.
    static func summarize(head: String, path: String, naming: NoteNaming, whole: () -> String) -> Summary {
        guard head.utf8.count >= headLength - 4 else { return summarize(head, path: path, naming: naming) }
        // Up to the last full line, so a cut never ends a construct early.
        let lines = String(head[..<(head.utf8.lastIndex(of: 10) ?? head.endIndex)])
        let isCut = head.utf8.starts(with: "---".utf8) && NoteFrontmatter.split(lines) == nil
        let found = isCut ? nil : summarize(lines, path: path, naming: naming)
        if let found, found.heading != nil || NoteFrontmatter(lines).title != nil { return found }
        let text = whole()
        if let found, !mayHoldHeading(text) { return found }
        return summarize(text, path: path, naming: naming)
    }

    /// Could a line be a title heading? One needs a `#` with a space after
    /// it, or an underline of `=`. Spares a long note without one its parse.
    private static func mayHoldHeading(_ text: String) -> Bool {
        var previous: UInt8 = 0
        for byte in text.utf8 {
            if byte == UInt8(ascii: "=") || (previous == UInt8(ascii: "#") && [9, 10, 13, 32].contains(byte)) { return true }
            previous = byte
        }
        return previous == UInt8(ascii: "#")
    }

    static let headLength = 4096

    /// The note's title line: its first line after the frontmatter, when
    /// that line is a `# ` heading (Kore's `titleLineText`).
    static func leadingHeading(_ text: String) -> String? {
        let body = splitFrontmatter(text).1
        guard let line = body.split(separator: "\n", omittingEmptySubsequences: true)
            .first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return nil }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("# ") else { return nil }
        let heading = trimmed.dropFirst(2).trimmingCharacters(in: .whitespaces)
        return heading.isEmpty ? nil : heading
    }

    /// The YAML between the `---` lines at the very top, and the body after them.
    static func splitFrontmatter(_ text: String) -> (String?, Substring) {
        guard let (yaml, body) = NoteFrontmatter.split(text) else { return (nil, Substring(text)) }
        return (String(text[yaml]), text[body...])
    }

    /// `private: true` in the frontmatter: the note never leaves the device,
    /// so only the on-device model may read it (Kore's chat rule).
    static func isPrivate(_ text: String) -> Bool { NoteFrontmatter(text).isPrivate }

    /// Whether the note in `file` is private as it is on the disk now. One
    /// that can't be read counts as private; nothing there, or a folder, does not.
    static func isPrivate(at file: URL) -> Bool {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder), !isFolder.boolValue else { return false }
        return (try? frontmatterHead(of: file)).map(isPrivate) ?? true
    }

    /// All of the note in `file`; nil when it can't be read.
    static func whole(of file: URL) -> String? { (try? Data(contentsOf: file)).map { String(decoding: $0, as: UTF8.self) } }

    /// The note in `file` as far as its frontmatter goes, however long that
    /// is: all of it when the frontmatter never closes, empty without one.
    static func frontmatterHead(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var head = Data()
        while let more = try handle.read(upToCount: max(headLength, head.count)), !more.isEmpty {
            head.append(more)
            guard head.starts(with: "---".utf8) else { return "" }
            // Whole lines only: a line cut short may look like the closing fence.
            guard let end = head.lastIndex(of: 10) else { continue }
            let lines = String(decoding: head[...end], as: UTF8.self)
            if NoteFrontmatter.split(lines) != nil { return lines }
        }
        return String(decoding: head, as: UTF8.self)
    }

    /// Sets `key: value` in the frontmatter (nil removes it), keeping every
    /// other line exactly as written. A note without frontmatter gets one;
    /// a frontmatter left empty goes away.
    static func settingFrontmatter(_ text: String, key: String, value: String?) -> String {
        let (yaml, body) = splitFrontmatter(text)
        var lines = yaml.map { $0.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) } ?? []
        lines.removeAll { $0.hasPrefix(key + ":") }
        if let value { lines.append("\(key): \(value)") }
        lines.removeAll { $0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !lines.isEmpty else { return String(body) }
        return "---\n" + lines.joined(separator: "\n") + "\n---\n" + body
    }

    /// `text` with `tag` added to frontmatter `tags:`, or nil when the note
    /// already carries it (there or as a body `#tag`), as core's `addNoteTag`:
    /// a block list grows in place, an inline `[a, b]` list grows inline, a
    /// `tags: a, b` string becomes a list, a note without one gets one.
    static func addingTag(_ text: String, tag raw: String) -> String? {
        let tag = raw.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard !tag.isEmpty else { return nil }
        let (yaml, body) = splitFrontmatter(text)
        let carried = NoteProperty.parse(text).first { $0.key == "tags" }?.value
            .split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " #")).lowercased() } ?? []
        let bodyTag = body.range(of: #"(?<![\w#/])#\#(NSRegularExpression.escapedPattern(for: tag))(?![\p{L}\p{N}_/-])"#, options: [.regularExpression, .caseInsensitive]) != nil
        guard !carried.contains(tag.lowercased()), !bodyTag else { return nil }
        guard let yaml else { return "---\ntags:\n  - \(tag)\n---\n" + text }
        var lines = yaml.components(separatedBy: "\n")
        if let i = lines.firstIndex(where: { $0.hasPrefix("tags:") }) {
            let value = lines[i].dropFirst(5).trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("[") {
                let inner = value.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
                lines[i] = "tags: [" + (inner.isEmpty ? tag : inner + ", " + tag) + "]"
            } else if value.isEmpty {
                var last = i
                while last + 1 < lines.count, lines[last + 1].trimmingCharacters(in: .whitespaces).hasPrefix("- ") { last += 1 }
                let indent = last > i ? String(lines[last].prefix { $0 == " " }) : "  "
                lines.insert(indent + "- " + tag, at: last + 1)
            } else {
                let existing = value.split(whereSeparator: { $0 == "," || $0 == " " }).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"'#")) }.filter { !$0.isEmpty }
                lines[i] = "tags:"
                lines.insert(contentsOf: (existing + [tag]).map { "  - " + $0 }, at: i + 1)
            }
        } else {
            if lines.last?.isEmpty == true { lines.removeLast() }
            lines += ["tags:", "  - " + tag]
        }
        return "---\n" + lines.joined(separator: "\n") + "\n---\n" + body
    }

    /// The note's prose as one plain run, for the Today widget's latest
    /// lines: no frontmatter, headings, code or task lines (those are the
    /// widget's task rows), at most `limit` characters (core daily-widget.ts).
    static func prose(_ text: String, limit: Int = 320) -> String {
        var parts: [String] = []
        var inFence = false
        var count = 0
        for rawLine in splitFrontmatter(text).1.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { inFence.toggle(); continue }
            if inFence || line.isEmpty || line.hasPrefix("#") { continue }
            if line.range(of: #"^(?:[-*+]|\d+[.)])\s+\#(TaskMarks.box)"#, options: .regularExpression) != nil { continue }
            let words = plain(line)
            guard !words.isEmpty else { continue }
            parts.append(words)
            count += words.count + 1
            if count >= limit { break }
        }
        let joined = parts.joined(separator: " ")
        return joined.count > limit ? String(joined.prefix(limit - 1)) + "\u{2026}" : joined
    }

    private static func plain(_ line: String) -> String {
        var s = line
        for prefix in ["- ", "* ", "> "] where s.hasPrefix(prefix) {
            s.removeFirst(prefix.count)
            break
        }
        s = s.replacingOccurrences(of: "^#{1,6} ", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\[\[([^\]|]+)\|([^\]]+)\]\]"#, with: "$2", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\[\[([^\]]+)\]\]"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[*_`~]"#, with: "", options: .regularExpression)
        return s
    }
}

/// A note's frontmatter as the page shows it: `key: value` pairs in order.
struct NoteProperty: Identifiable, Hashable {
    let key: String
    let value: String
    var id: String { key }

    /// Top-level properties of `text`; `- item` lists join with commas.
    /// `pinned` is left out: the pin shows it.
    static func parse(_ text: String) -> [NoteProperty] {
        guard let yaml = NoteText.splitFrontmatter(text.replacingOccurrences(of: "\r\n", with: "\n")).0 else { return [] }
        var found: [(String, [String])] = []
        for line in yaml.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if line.first == " " || line.first == "\t" || trimmed.hasPrefix("- ") {
                guard !found.isEmpty, trimmed.hasPrefix("- ") else { continue }
                found[found.count - 1].1.append(clean(String(trimmed.dropFirst(2))))
                continue
            }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = clean(String(line[line.index(after: colon)...]))
            found.append((key, value.isEmpty ? [] : [value]))
        }
        return found
            .filter { $0.0 != "pinned" }
            .map { NoteProperty(key: $0.0, value: $0.1.joined(separator: ", ")) }
    }

    private static func clean(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            .split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
            .joined(separator: ", ")
    }
}
