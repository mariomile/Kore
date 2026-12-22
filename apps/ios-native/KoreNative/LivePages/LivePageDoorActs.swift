import Foundation

/// What a page may ask to change: looked up here, written by a hand
/// (LivePageActs).
extension LivePageDoor {
    /// The task a hand is on, for Kore to tick.
    func tick(_ id: String, done: Bool) throws -> LivePageAct {
        guard changes.tasks else { throw Refusal.unsaid("tasks") }
        guard let id = TaskID(id) else { throw Refusal.malformed("“task” is not the id of a task") }
        _ = try opens(id.note)
        // Where it stands now, and whether it is done, is seen when it is
        // written. An open box: opening it again also takes back the next
        // occurrence a repeating task left.
        return try answering {
            .tick(TaskItem(notePath: id.note, offset: id.at, raw: "[ ]" + id.words, text: "", noteTitle: try title(of: id.note), noteModified: .distantPast), done: done)
        }
    }

    /// The values a hand may give a property of a note.
    func choice(of key: String, for note: String) throws -> LivePageAct {
        guard changes.properties.contains(key) else { throw Refusal.unsaid("“\(key)”") }
        let path = try opens(note)
        return try answering {
            guard var (name, options, current) = try values(of: key, for: path) else { throw Refusal.malformed("“\(key)” has no list of values to choose from") }
            if let current, !current.isEmpty, !options.contains(current) { options.append(current) }
            return .choose(LivePageChoice(path: path, title: try title(of: path), key: key, name: name, options: options, current: current))
        }
    }

    /// The properties of the mark that no note it reads could be given another
    /// value of: a page has no use for them.
    func withoutChoice() throws -> [String] {
        try answering {
            let (inScope, bound) = try scopeSQL()
            return try changes.properties.filter { key in
                let note = try index.standing("""
                    SELECT n.path FROM notes n LEFT JOIN note_properties p ON p.note_path = n.path AND p.key = ?
                    WHERE \(Self.visible) AND \(inScope) ORDER BY p.key IS NULL, n.daily_date IS NOT NULL, n.path LIMIT 1
                    """, [.text(key)] + bound) { $0.text(0) }.first
                return try note.map { try values(of: key, for: $0) == nil } ?? false
            }
        }
    }

    /// More values than this, declared by no type, are words and not a choice.
    private static let choicesLimit = 24

    /// The values a property of a note can take: those its type declares,
    /// else those the notes this page reads hold. Nil when that is no list to
    /// choose from.
    private func values(of key: String, for path: String) throws -> (name: String, options: [String], current: String?)? {
        let tags = try index.standing("SELECT tag_key FROM tags WHERE note_path = ? AND member = 1", [.path(path)]) { $0.text(0) }
        let declared = Vault(root: root).tagSchemas(for: tags).lazy.flatMap(\.properties).first { $0.key == key }
        let held = try index.standing("SELECT value, value_type FROM note_properties WHERE note_path = ? AND key = ?", [.path(path), .text(key)]) { (value: $0.text(0), kind: $0.text(1)) }.first
        let options: [String]
        if let declared {
            options = ["select", "status"].contains(declared.type) ? declared.options : []
        } else if held?.kind == "list" {
            options = []
        } else {
            let (inScope, bound) = try scopeSQL()
            options = try index.standing("""
                SELECT DISTINCT p.value FROM note_properties p JOIN notes n ON n.path = p.note_path
                WHERE p.key = ? AND p.value_type = 'string' AND \(Self.visible) AND \(inScope) ORDER BY p.value LIMIT \(Self.choicesLimit + 1)
                """, [.text(key)] + bound) { $0.text(0) }.filter { !$0.isEmpty }
        }
        guard !options.isEmpty, options.count <= Self.choicesLimit else { return nil }
        return (declared?.name ?? key.capitalized, options, held?.value)
    }

    private func title(of path: String) throws -> String {
        try index.standing("SELECT title FROM notes WHERE path = ?", [.path(path)]) { $0.text(0) }.first ?? ""
    }
}
