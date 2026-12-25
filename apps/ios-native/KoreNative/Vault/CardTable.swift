import Foundation

/// The top of a table, small enough for a card: a base's first view, or the
/// first rows of a CSV file.
struct CardTable: Sendable, Equatable {
    let columns: [String]
    let rows: [[String]]

    static let maxColumns = 3, maxRows = 4
    /// As much of a CSV file as is read for its first rows.
    private static let headBytes = 64 << 10

    /// The first rows of a file with commas, semicolons or tabs between its
    /// cells; the first row names the columns.
    static func delimited(at url: URL) -> CardTable? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard var head = try? handle.read(upToCount: headBytes) else { return nil }
        // A cut line can end in half a letter.
        if head.count == headBytes, let end = head.lastIndex(of: 0x0A) { head = Data(head[...end]) }
        guard let text = String(data: head, encoding: .utf8) ?? String(data: head, encoding: .isoLatin1) else { return nil }
        let first = text.prefix { !$0.isNewline }
        let separator = [";", "\t"].reduce(Character(",")) { best, next in
            first.count(where: { $0 == next }) > first.count(where: { $0 == best }) ? next : best
        }
        let found = records(in: text.hasPrefix("\u{FEFF}") ? text.dropFirst() : text[...], separator: separator)
        guard let columns = found.first?.prefix(maxColumns), !columns.isEmpty else { return nil }
        return CardTable(columns: Array(columns), rows: found.dropFirst().map { row in
            (0..<columns.count).map { row.indices.contains($0) ? row[$0] : "" }
        })
    }

    /// The first rows, their quotes read: a quoted cell may hold the
    /// separator, a line break, and a quote written twice.
    private static func records(in text: Substring, separator: Character) -> [[String]] {
        var records: [[String]] = [], record: [String] = [], cell = "", quoted = false
        func endRecord() {
            record.append(cell.trimmingCharacters(in: .whitespaces))
            if record.contains(where: { !$0.isEmpty }) { records.append(record) }
            record = []
            cell = ""
        }
        var index = text.startIndex
        while index < text.endIndex, records.count <= maxRows {
            let character = text[index]
            index = text.index(after: index)
            if quoted {
                if character != "\"" {
                    cell.append(character.isNewline ? " " : character)
                } else if index < text.endIndex, text[index] == "\"" {
                    cell.append("\"")
                    index = text.index(after: index)
                } else {
                    quoted = false
                }
            } else if character == "\"", cell.isEmpty {
                quoted = true
            } else if character == separator {
                record.append(cell.trimmingCharacters(in: .whitespaces))
                cell = ""
            } else if character.isNewline {
                endRecord()
            } else {
                cell.append(character)
            }
        }
        if records.count <= maxRows { endRecord() }
        return records
    }
}

/// Runs bases for their cards. One vault read serves every base on a page,
/// and stays until the notes change.
actor BaseCards {
    static let shared = BaseCards()
    private var read: (root: URL, revision: Int, vault: BaseVault)?

    func table(at url: URL, in vault: Vault, notes: [NoteSummary], revision: Int) -> CardTable? {
        guard !Task.isCancelled, let text = try? String(contentsOf: url, encoding: .utf8),
              let definition = try? BaseFile.parse(text), !definition.views.isEmpty else { return nil }
        if read?.root != vault.root || read?.revision != revision {
            read = (vault.root, revision, BaseVault(notes: BasePage.inputs(vault: vault, notes: notes)))
        }
        guard let read else { return nil }
        let result = BaseRun.run(definition, view: 0, vault: read.vault, now: Date().timeIntervalSince1970 * 1000)
        return CardTable(columns: result.columns.prefix(CardTable.maxColumns).map(\.label),
                         rows: result.rows.prefix(CardTable.maxRows).map { $0.cells.prefix(CardTable.maxColumns).map(\.text) })
    }
}
