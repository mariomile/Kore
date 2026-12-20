import AppKit
import UniformTypeIdentifiers

/// A type's table as CSV and back (Tauri collection-export.ts and
/// collection-import.tsx, TDR 0005). Export: Title, one column per field,
/// Path, the cells as the table reads them. Import: every row becomes a NEW
/// note of the type; columns match fields by name or key, a Title column (or
/// the first) names each note, Path is ignored; nothing existing is touched.
enum CollectionCSV {
    /// Fields whose values are computed, never stored: they never import.
    private static let computed: Set<String> = ["rollup", "reverse", "updated", "formula"]

    // MARK: Export

    /// RFC 4180 quoting: wrap when the text carries a comma, quote or newline.
    static func field(_ text: String) -> String {
        text.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" })
            ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text
    }

    /// A cell as the table reads it: relations by their titles, checkboxes true/false.
    static func cell(_ value: FrontmatterValue?, as property: SchemaProperty) -> String {
        guard let value else { return "" }
        if property.type == "checkbox", case let .bool(on) = value { return on ? "true" : "false" }
        let items = value.items.map(readable)
        return items.joined(separator: ", ")
    }

    /// `[[Ada Lovelace|Ada]]` reads as `Ada Lovelace`.
    private static func readable(_ item: String) -> String {
        guard item.hasPrefix("[["), item.hasSuffix("]]") else { return item }
        let inner = item.dropFirst(2).dropLast(2)
        return String(inner.split(separator: "|", maxSplits: 1).first ?? inner)
    }

    static func text(_ rows: [TypeRow], properties: [SchemaProperty]) -> String {
        let header = ["Title"] + properties.map(\.name) + ["Path"]
        var lines = [header.map(field).joined(separator: ",")]
        for row in rows {
            let cells = [row.note.displayTitle] + properties.map { cell(row.values[$0.key], as: $0) } + [row.note.path]
            lines.append(cells.map(field).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    // MARK: Import

    /// The delimiter that splits the first record into the most fields (comma, semicolon, tab).
    static func delimiter(of text: String) -> Character {
        let head = String(text.prefix { $0 != "\n" && $0 != "\r" })
        return [",", ";", "\t"].max { (parse(head, by: $0).first?.count ?? 0) < (parse(head, by: $1).first?.count ?? 0) } ?? ","
    }

    /// Rows of fields: quoted fields, doubled quotes, newlines inside quotes.
    static func parse(_ text: String, by separator: Character? = nil) -> [[String]] {
        let sep = separator ?? delimiter(of: text)
        var rows: [[String]] = [], row: [String] = [], field = ""
        var quoted = false
        var chars = Array(text)[...]
        while let char = chars.popFirst() {
            if quoted {
                if char == "\"" {
                    if chars.first == "\"" { field.append("\""); chars.removeFirst() } else { quoted = false }
                } else { field.append(char) }
            } else if char == "\"" && field.isEmpty {
                quoted = true
            } else if char == sep {
                row.append(field); field = ""
            } else if char == "\n" || char == "\r" || char == "\r\n" {
                if char == "\r", chars.first == "\n" { chars.removeFirst() }
                row.append(field); field = ""; rows.append(row); row = []
            } else { field.append(char) }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }

    struct Note: Equatable {
        let title: String
        let values: [String: FrontmatterValue]
    }

    /// One field's stored value from one cell (nil: unset).
    static func value(_ raw: String, as property: SchemaProperty) -> FrontmatterValue? {
        let text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        let list = { text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        let link = { (name: String) in name.hasPrefix("[[") ? name : "[[\(name)]]" }
        switch property.type {
        case "number", "rating": return Double(text).map(FrontmatterValue.number) ?? .string(text)
        case "checkbox": return .bool(text.lowercased() == "true")
        case "files", "multiselect": return .list(list())
        case "relation", "person": return .string(link(text))
        case "relations": return .list(list().map(link))
        default: return .string(text)
        }
    }

    static func notes(_ text: String, properties: [SchemaProperty]) -> [Note] {
        let rows = parse(text)
        guard let header = rows.first else { return [] }
        let names = header.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        let titleAt = names.firstIndex(of: "title") ?? 0
        var columns: [(Int, SchemaProperty)] = []
        for property in properties where !computed.contains(property.type) {
            if let at = names.firstIndex(where: { $0 == property.name.lowercased() || $0 == property.key.lowercased() }), at != titleAt {
                columns.append((at, property))
            }
        }
        return rows.dropFirst().compactMap { record in
            guard record.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return nil }
            let title = (titleAt < record.count ? record[titleAt] : "").trimmingCharacters(in: .whitespaces)
            var values: [String: FrontmatterValue] = [:]
            for (at, property) in columns where at < record.count {
                if let value = value(record[at], as: property) { values[property.key] = value }
            }
            return Note(title: title.isEmpty ? "Untitled" : title, values: values)
        }
    }

    // MARK: The menu's two gestures

    /// Export CSV: the save panel, then the file.
    @MainActor static func export(_ rows: [TypeRow], type: NoteType, session: MacSession) {
        let panel = NSSavePanel()
        let safe = type.tag.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: .whitespaces)
        panel.nameFieldStringValue = (safe.isEmpty ? "collection" : safe) + ".csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try text(rows, properties: type.properties).write(to: url, atomically: true, encoding: .utf8)
            session.notify("Exported \(rows.count) note\(rows.count == 1 ? "" : "s") to \(url.lastPathComponent)")
        } catch { session.notify("Could not export the table", failed: true) }
    }

    /// Import CSV: the open panel, then one new note per row.
    @MainActor static func importFile(type: NoteType, store: VaultStore, session: MacSession) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .plainText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
              let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { return }
        let notes = notes(text, properties: type.properties)
        let made = notes.filter { store.newNote(of: type, titled: $0.title, values: $0.values) != nil }.count
        session.notify(made == notes.count ? "Imported \(made) note\(made == 1 ? "" : "s")" : "Imported \(made) of \(notes.count) notes", failed: made < notes.count)
    }
}
