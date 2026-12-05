import Foundation

/// The small slice of Kore's note policy the list needs, mirroring
/// crates/note-policy (frontmatter split, `title:` field, first H1) and the TS
/// list preview. A real port would call those crates through UniFFI instead.
enum NoteText {
    struct Summary { let title: String; let preview: String; var pinned = false }

    static func summarize(_ text: String, fileName: String) -> Summary {
        let (frontmatter, body) = splitFrontmatter(text)
        var title = frontmatter.flatMap(frontmatterTitle)
        var preview = ""
        var inFence = false
        for rawLine in body.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { inFence.toggle(); continue }
            if inFence || line.isEmpty { continue }
            if title == nil, line.hasPrefix("# ") {
                let h1 = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
                if !h1.isEmpty { title = h1; continue }
            }
            if line.hasPrefix("#") { continue }
            if preview.isEmpty {
                preview = plain(line)
            }
            if title != nil, !preview.isEmpty { break }
        }
        return Summary(title: title ?? fileName, preview: String(preview.prefix(160)), pinned: frontmatter.map(isPinned) ?? false)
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

    /// `private: true` in the frontmatter: the note never leaves the device,
    /// so only the on-device model may read it (Kore's chat rule).
    static func isPrivate(_ text: String) -> Bool {
        // CRLF files split into "\r\n" graphemes: normalise first.
        guard let yaml = splitFrontmatter(text.replacingOccurrences(of: "\r\n", with: "\n")).0 else { return false }
        for line in yaml.split(separator: "\n") where line.lowercased().hasPrefix("private:") {
            let value = line.dropFirst(8).trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'"))).lowercased()
            return ["true", "yes", "on", "1"].contains(value)
        }
        return false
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

    private static func frontmatterTitle(_ yaml: String) -> String? {
        for line in yaml.split(separator: "\n") where line.hasPrefix("title:") {
            let value = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            return value.isEmpty ? nil : value
        }
        return nil
    }

    /// Strips the Markdown a list row should not show.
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
