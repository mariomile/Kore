import Foundation

/// Where daily notes live and how they are named: Kore's own `daily/YYYY-MM-DD.md`,
/// or what the vault's `.obsidian/daily-notes.json` declares. Mirrors
/// `vaultLayoutFromObsidian` + the daily codec in packages/core/src/graph:
/// a format with tokens beyond year, month and day falls back to ISO, as there.
struct DailyLayout: Sendable {
    let folder: String
    private let parts: [Part]

    private enum Part: Sendable { case literal(String), year, month(padded: Bool), day(padded: Bool) }

    static func load(root: URL) -> DailyLayout {
        let config = root.appendingPathComponent(".obsidian/daily-notes.json")
        guard let data = try? Data(contentsOf: config),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return DailyLayout(folder: "daily", parts: parse("YYYY-MM-DD")!)
        }
        let folder = ((json["folder"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let format = ((json["format"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
        let parts = parse(format.isEmpty ? "YYYY-MM-DD" : format) ?? parse("YYYY-MM-DD")!
        return DailyLayout(folder: folder, parts: parts)
    }

    /// Vault-relative path of the daily note for `date` (local calendar day).
    func path(for date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        let body = parts.map { part -> String in
            switch part {
            case let .literal(text): text
            case .year: String(format: "%04d", c.year ?? 0)
            case let .month(padded): padded ? String(format: "%02d", c.month ?? 0) : String(c.month ?? 0)
            case let .day(padded): padded ? String(format: "%02d", c.day ?? 0) : String(c.day ?? 0)
            }
        }.joined()
        return folder.isEmpty ? "\(body).md" : "\(folder)/\(body).md"
    }

    /// Moment-style `YYYY`, `MM`/`M`, `DD`/`D`, `[literal]` and separators;
    /// nil for anything else (weekday or month names), as `parseDailyFormat`.
    private static func parse(_ format: String) -> [Part]? {
        var parts: [Part] = []
        var rest = Substring(format)
        while !rest.isEmpty {
            if rest.hasPrefix("[") {
                guard let close = rest.firstIndex(of: "]") else { return nil }
                parts.append(.literal(String(rest[rest.index(after: rest.startIndex)..<close])))
                rest = rest[rest.index(after: close)...]
            } else if rest.hasPrefix("YYYY") { parts.append(.year); rest = rest.dropFirst(4) }
            else if rest.hasPrefix("MM") { parts.append(.month(padded: true)); rest = rest.dropFirst(2) }
            else if rest.hasPrefix("M") { parts.append(.month(padded: false)); rest = rest.dropFirst(1) }
            else if rest.hasPrefix("DD") { parts.append(.day(padded: true)); rest = rest.dropFirst(2) }
            else if rest.hasPrefix("D") { parts.append(.day(padded: false)); rest = rest.dropFirst(1) }
            else if let c = rest.first, c.isLetter { return nil }
            else { parts.append(.literal(String(rest.first!))); rest = rest.dropFirst() }
        }
        return parts
    }
}

extension Vault {
    /// Today's daily note, where captures and today's tasks live.
    func todayPath() -> String { DailyLayout.load(root: root).path(for: Date()) }
}
