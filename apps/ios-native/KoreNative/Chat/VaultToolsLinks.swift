import Foundation

/// The notes around a note, for the chat's models: the few worth following
/// after each note they read, and all of them on request.
extension VaultTools {
    /// The notes to follow after the one at `path`, as the lines under its
    /// text; empty when there are none.
    func followList(_ path: String) -> String {
        let picks = vault.notesToFollow(from: path, allowPrivate: allowPrivate).filter { !hidden($0.path) }
        return picks.isEmpty ? "" : "\n\nNotes to follow:\n" + picks.map { "- \($0.path): \($0.why)" + changed($0.path) }.joined(separator: "\n")
    }

    private func changed(_ path: String) -> String {
        vault.indexed(path).map { ", changed \($0.note.modified.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day()))" } ?? ""
    }

    func neighborhood(of reference: String, relation: String?, limit: Int) throws -> Output {
        guard let path = resolve(reference) else { throw ToolError.notFound(reference) }
        guard !hidden(path) else { throw ToolError.privateNote(title(path)) }
        var left = limit
        var paths: [String] = []
        var parts: [String] = []
        for group in vault.surroundings(of: path)?.groups ?? [] where relation.map({ group.isRelation($0) }) ?? true {
            // `hidden` reads the file, so only those that may be shown are asked about.
            let notes = Array(group.members.lazy.compactMap(\.linked).filter { (allowPrivate || !$0.isPrivate) && !hidden($0.id) }.prefix(left))
            guard !notes.isEmpty else { continue }
            left -= notes.count
            paths += notes.map(\.id)
            parts.append("\(group.title):\n" + notes.map { "- \($0.id)" + ($0.type.map { " (\($0))" } ?? "") }.joined(separator: "\n"))
            if left == 0 { break }
        }
        let name = title(path)
        return Output(text: parts.isEmpty ? "Nothing is linked with \(path)." : "## Around \(path)\n" + parts.joined(separator: "\n\n"),
                      activity: ToolActivity(tool: "note_neighborhood", summary: "Looked around \(name)", paths: paths))
    }
}

private extension RelationGroup {
    func isRelation(_ name: String) -> Bool {
        if case .relation(let key, _) = kind { key == Relation.key(name) } else { false }
    }
}
