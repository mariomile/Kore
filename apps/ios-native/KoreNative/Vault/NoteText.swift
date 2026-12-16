import Foundation

/// The small slice of Kore's note policy the list needs, mirroring
/// crates/note-policy (frontmatter split, `title:` field, first H1) and the TS
/// list preview. A real port would call those crates through UniFFI instead.
enum NoteText {
    struct Summary {
        let title: String
        let preview: String
        var pinned = false
        var aliases: [String] = []
        /// The note's first `# ` heading, named or not.
        var heading: String? = nil
    }

    /// A note's row from its first lines. With `naming` (and the note's
    /// `path`), a vault that names files after titles names the note by its
    /// file when its H1 says something else (#872).
    static func summarize(_ text: String, fileName: String, path: String? = nil, naming: NoteNaming? = nil) -> Summary {
        let (frontmatter, body) = splitFrontmatter(text)
        let fmTitle = frontmatter.flatMap(frontmatterTitle)
        var title = fmTitle
        var heading: String?
        var preview = ""
        var inFence = false
        for rawLine in body.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { inFence.toggle(); continue }
            if inFence || line.isEmpty { continue }
            if heading == nil, line.hasPrefix("# ") {
                let h1 = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
                if !h1.isEmpty {
                    heading = h1
                    if title == nil, !(naming.map { $0.fileNameNamesNote(heading: h1, frontmatterTitle: fmTitle, path: path ?? fileName + ".md") } ?? false) { title = h1 }
                    continue
                }
            }
            if line.hasPrefix("#") { continue }
            if preview.isEmpty {
                preview = plain(line)
            }
            if heading != nil, !preview.isEmpty { break }
        }
        return Summary(title: title ?? fileName, preview: String(preview.prefix(160)), pinned: frontmatter.map(isPinned) ?? false, aliases: frontmatter.map { aliases($0, text) } ?? [], heading: heading)
    }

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

    /// `---\n...\n---\n` at the very top, as frontmatter.ts splits it.
    static func splitFrontmatter(_ text: String) -> (String?, Substring) {
        guard text.hasPrefix("---\n") || text.hasPrefix("---\r\n") else { return (nil, Substring(text)) }
        let afterOpen = text.index(text.startIndex, offsetBy: text.hasPrefix("---\r\n") ? 5 : 4)
        guard let close = text.range(of: "\n---", range: afterOpen..<text.endIndex) else { return (nil, Substring(text)) }
        let yaml = String(text[afterOpen..<close.lowerBound])
        var bodyStart = close.upperBound
        if let newline = text[bodyStart...].firstIndex(of: "\n") { bodyStart = text.index(after: newline) } else { bodyStart = text.endIndex }
        return (yaml, text[bodyStart...])
    }

    /// `pinned: true` (or a number: a pinned order) pins, as model.ts reads it.
    private static func isPinned(_ yaml: String) -> Bool {
        for line in yaml.split(separator: "\n") where line.hasPrefix("pinned:") {
            let value = line.dropFirst(7).trimmingCharacters(in: .whitespaces).lowercased()
            return ["true", "yes", "on", "1"].contains(value) || (Double(value).map { $0.isFinite && $0 != 0 } ?? false)
        }
        return false
    }

    /// The other names a note answers to in `[[links]]`: `aliases:` (or
    /// `alias:`), a list or a comma string, as Obsidian and Kore read it.
    private static func aliases(_ yaml: String, _ text: String) -> [String] {
        guard yaml.contains("alias") else { return [] }
        return NoteProperty.parse(text).first { ["aliases", "alias"].contains($0.key.lowercased()) }?.value
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } ?? []
    }

    /// `private: true` in the frontmatter: the note never leaves the device,
    /// so only the on-device model may read it (Kore's chat rule).
    /// Read line by line, never as YAML: a mistake elsewhere in the block must
    /// not send the note out, so any top-level `private:` or `sensitivity:`
    /// line that says so counts (frontmatter.ts, `privacyOfUnreadable`).
    static func isPrivate(_ text: String) -> Bool {
        guard text.hasPrefix("---") else { return false }
        // Stops at the closing fence: the body, however long, is never read.
        var first = true, isMarked = false, isClosed = false
        text.enumerateLines { line, stop in
            let isFence = line.hasPrefix("---") && line.dropFirst(3).allSatisfy { $0 == " " || $0 == "\t" }
            if first {
                first = false
                stop = !isFence
            } else if isFence {
                (isClosed, stop) = (true, true)
            } else {
                isMarked = isMarked || marksPrivate(line[...])
            }
        }
        return isClosed && isMarked
    }

    private static func marksPrivate(_ line: Substring) -> Bool {
        guard let colon = line.firstIndex(of: ":"), let first = line.first, first != " ", first != "\t" else { return false }
        let around = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'"))
        var value = line[line.index(after: colon)...]
        if let comment = value.range(of: "[ \\t]#", options: .regularExpression) { value = value[..<comment.lowerBound] }
        let word = value.trimmingCharacters(in: around).lowercased()
        switch line[..<colon].trimmingCharacters(in: around).lowercased() {
        case "private": return ["true", "yes", "on", "1"].contains(word)
        case "sensitivity": return word == "private"
        default: return false
        }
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

    /// `text` without `tag`: out of frontmatter `tags:` (the key goes when it
    /// empties) and every `#tag` in the body, as core's `removeNoteTag`; nil
    /// when the note did not carry it.
    static func removingTag(_ text: String, tag raw: String) -> String? {
        let tag = raw.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard !tag.isEmpty else { return nil }
        var result = text
        let clean = { (s: String) in s.trimmingCharacters(in: CharacterSet(charactersIn: "# \"'")).lowercased() }
        if let tags = frontmatterValues(result).first(where: { $0.key == "tags" })?.value.items, tags.contains(where: { clean($0) == tag.lowercased() }) {
            let rest = tags.filter { clean($0) != tag.lowercased() }
            result = settingProperty(result, key: "tags", value: rest.isEmpty ? nil : .list(rest))
        }
        let (yaml, body) = splitFrontmatter(result)
        let head = yaml == nil ? "" : String(result[..<body.startIndex])
        let pattern = #" ?(?<![\w#/])#\#(NSRegularExpression.escapedPattern(for: tag))(?![\p{L}\p{N}_/-])"#
        let stripped = String(body).replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        result = head + stripped
        return result == text ? nil : result
    }

    private static func frontmatterTitle(_ yaml: String) -> String? {
        for line in yaml.split(separator: "\n") where line.hasPrefix("title:") {
            let value = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            return value.isEmpty ? nil : value
        }
        return nil
    }

    /// Strips the Markdown a list row should not show.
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
            if line.range(of: #"^(?:[-*+]|\d+[.)])\s+\[[ xX]\]"#, options: .regularExpression) != nil { continue }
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
        for prefix in ["- [ ] ", "- [x] ", "- [X] ", "- ", "* ", "> "] where s.hasPrefix(prefix) {
            s.removeFirst(prefix.count)
            break
        }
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
