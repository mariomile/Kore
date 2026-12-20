import Foundation

/// "Add to daily note" for a calendar event, Kore's shape
/// (packages/core/src/actions/add-meeting.ts): a line under the daily note's
/// `## Meetings` heading,
///
///     - 9:00am met with [[Ada Lovelace]], [[Bob]] for [[Standup]]
///
/// and the notes those links point to, created when missing (`- Type:
/// #meeting`, `- Type: #person`). One note per meeting title, so a recurring
/// Standup links the same note every day.
extension Vault {
    static let meetingsHeading = "## Meetings"

    /// Returns the meeting note's path and every path written.
    /// `backlink` false (Tauri's "Create backlinked note" off) writes the
    /// meeting's name as plain text and makes no note for it; `note` is then the daily.
    func addMeeting(on day: Date, title: String, attendees: [String], time: String?, backlink: Bool = true) throws -> (note: String, wrote: [String]) {
        let daily = DailyLayout.load(root: root).path(for: day)
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "]]", with: "")
        let people = attendees.map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "]]", with: "") }.filter { !$0.isEmpty }
        var line = "- " + (time.map { $0 + " " } ?? "")
        if !people.isEmpty { line += (time == nil ? "Met" : "met") + " with " + people.map { "[[\($0)]]" }.joined(separator: ", ") + " for " }
        line += backlink ? "[[\(name)]]" : name

        var text = (try? read(daily)) ?? ""
        text = Self.appending(line, underHeading: Self.meetingsHeading, in: text)
        try FileManager.default.createDirectory(at: url(for: daily).deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url(for: daily), atomically: true, encoding: .utf8)
        Vault.wrote(url(for: daily))
        var wrote = [daily]

        let meeting = backlink ? try ensureNote(name, body: "- Type: #meeting", wrote: &wrote) : daily
        for person in people { _ = try ensureNote(person, body: "- Type: #person", wrote: &wrote) }
        return (meeting, wrote)
    }

    /// The note a `[[name]]` resolves to, created at the vault's root when none does.
    private func ensureNote(_ name: String, body: String, wrote: inout [String]) throws -> String {
        if let hit = resolve(link: name) { return hit }
        let path = try createNote(named: name, body: body)
        wrote.append(path)
        return path
    }

    /// Adds `line` as the last item of the `heading` section, making the
    /// section at the end of the note when it isn't there.
    static func appending(_ line: String, underHeading heading: String, in text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == heading }) else {
            var out = text
            while out.hasSuffix("\n\n") { out.removeLast() }
            if !out.isEmpty && !out.hasSuffix("\n") { out += "\n" }
            return out + (out.isEmpty ? "" : "\n") + heading + "\n" + line + "\n"
        }
        // The section ends at the next heading of the same or higher level.
        var end = lines.count
        for i in (start + 1)..<lines.count where lines[i].hasPrefix("#") {
            let level = lines[i].prefix(while: { $0 == "#" }).count
            if level <= 2, lines[i].dropFirst(level).hasPrefix(" ") { end = i; break }
        }
        var insert = end
        while insert > start + 1 && lines[insert - 1].trimmingCharacters(in: .whitespaces).isEmpty { insert -= 1 }
        lines.insert(line, at: insert)
        return lines.joined(separator: "\n")
    }
}
