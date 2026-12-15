import Foundation

// The type editor's helpers beyond the definition file itself, as Tauri's
// phone sheet has them (components/tags/tag-config-sheet.tsx and friends):
//
// - Starter schemas for a type with no properties (lib/tags/schema-presets.ts,
//   core tags/default-objects.ts): one tap seeds editable rows, nothing saved.
// - The views the properties unlock (tag-views-list.tsx, schema-views.ts):
//   Table, Board, Calendar, each Ready or with the one button that adds what
//   it needs.
// - "Suggest with AI" (lib/tags/schema-ai-prompt.ts): the chat request,
//   drafted, never sent.
// - The type's home folder (core tags/type-folder.ts, use-type-folder-choices.ts).
// - How many of the type's notes use each option (core optionUseCounts), so
//   deleting one can say what it touches.

/// One ready-made schema an empty type can start from.
struct TypePreset: Identifiable, Equatable {
    let id: String
    let name: String
    /// The property names, the row's subtitle.
    let summary: String
    /// The row's glyph (tag-preset-icon.tsx).
    let icon: String
    let properties: [TypeProperty]

    private init(id: String, name: String, icon: String, properties: [TypeProperty]) {
        self.id = id
        self.name = name
        self.summary = properties.map(\.name).joined(separator: " \u{00B7} ")
        self.icon = icon
        self.properties = properties
    }

    private static func p(_ name: String, _ key: String, _ type: String, _ options: [String] = []) -> TypeProperty {
        TypeProperty(name: name, key: key, type: type, options: options)
    }

    /// TAG_SCHEMA_PRESETS: the vault's four default objects verbatim, then
    /// Reading list. Rows are new (no stored key): saving them never asks
    /// to move values.
    static let all: [TypePreset] = [
        TypePreset(id: "project", name: "Project", icon: "Folder", properties: [
            p("Status", "status", "status", ["Planned", "Active", "On hold", "Done"]),
            p("Due", "due", "date"),
            p("Priority", "priority", "select", ["High", "Medium", "Low"]),
        ]),
        TypePreset(id: "person", name: "Person", icon: "User", properties: [
            p("Email", "email", "email"),
            p("Company", "company", "relation"),
            p("Birthday", "birthday", "date"),
            p("Phone", "phone", "text"),
        ]),
        TypePreset(id: "company", name: "Company", icon: "Sym-chart", properties: [
            p("Website", "website", "url"),
            p("Industry", "industry", "text"),
            p("Location", "location", "text"),
        ]),
        TypePreset(id: "meeting", name: "Meeting", icon: "Calendar", properties: [
            p("Date", "date", "date"),
            p("Attendees", "attendees", "relations"),
            p("Project", "project", "relation"),
        ]),
        TypePreset(id: "reading", name: "Reading list", icon: "Book", properties: [
            p("Author", "author", "text"),
            p("Status", "status", "status", ["To read", "Reading", "Done"]),
            p("Rating", "rating", "rating"),
        ]),
    ]

    /// The rows a preset seeds: fresh ids, every option new.
    var seeded: [TypeProperty] {
        properties.map { p in
            var row = TypeProperty(name: p.name, key: p.key, type: p.type)
            for option in p.options { row.addOption(option) }
            return row
        }
    }
}

/// A collection view and whether the type's properties turn it on.
struct TypeViewUnlock: Equatable, Identifiable {
    let label: String
    let icon: String
    /// What the view does with the schema, once it is on.
    let ready: String?
    /// What the schema still needs, while it is off.
    let needs: String
    /// The button that adds what is missing; Table has none.
    let add: (label: String, starter: TypeProperty)?
    var id: String { label }

    static func == (a: Self, b: Self) -> Bool {
        a.label == b.label && a.ready == b.ready && a.needs == b.needs && a.add?.label == b.add?.label && a.add?.starter == b.add?.starter
    }

    /// The types a board lanes by (BOARD_GROUPABLE_TYPES).
    static let boardTypes: Set<String> = ["select", "status", "checkbox", "relation", "person", "multiselect"]

    /// TagViewsList's rows for `properties` (the live drafts).
    static func rows(_ properties: [TypeProperty]) -> [TypeViewUnlock] {
        let groupBy = properties.first { boardTypes.contains($0.type) }?.name.trimmingCharacters(in: .whitespaces)
        let placeBy = properties.first { $0.type == "date" }?.name.trimmingCharacters(in: .whitespaces)
        let status = TypeProperty(name: "Status", key: "status", type: "status", options: ["To do", "In progress", "Done"])
        let date = TypeProperty(name: "Date", key: "date", type: "date")
        return [
            TypeViewUnlock(label: "Table", icon: "TableView", ready: properties.isEmpty ? nil : "A column for each property",
                           needs: "Needs a property", add: nil),
            TypeViewUnlock(label: "Board", icon: "BoardView", ready: groupBy.map { "Grouped by \($0.isEmpty ? "a property" : $0)" },
                           needs: "Needs a Select or Status", add: ("Add status", freeStarter(status, among: properties))),
            TypeViewUnlock(label: "Calendar", icon: "Calendar", ready: placeBy.map { "Placed by \($0.isEmpty ? "a date" : $0)" },
                           needs: "Needs a Date", add: ("Add date", freeStarter(date, among: properties))),
        ]
    }

    /// The starter under a name no property holds yet ("Status 2" beside a
    /// text property called Status), so adding it never claims a key twice.
    static func freeStarter(_ starter: TypeProperty, among properties: [TypeProperty]) -> TypeProperty {
        let taken = Set(properties.flatMap { [$0.key, $0.name.trimmingCharacters(in: .whitespaces).lowercased()] })
        var out = TypeProperty(name: starter.name, key: starter.key, type: starter.type)
        if taken.contains(starter.key) || taken.contains(starter.name.lowercased()) {
            var n = 2
            while taken.contains("\(starter.key)-\(n)") || taken.contains("\(starter.name.lowercased()) \(n)") { n += 1 }
            out.name = "\(starter.name) \(n)"
            out.key = "\(starter.key)-\(n)"
        }
        for option in starter.options { out.addOption(option) }
        return out
    }
}

enum TypeEditing {
    /// The chat request "Suggest with AI" drafts (tagSchemaAiPrompt): the
    /// chat reads the notes and proposes; nothing changes until the user
    /// says so.
    static func schemaPrompt(_ tagKey: String) -> String {
        "Read the notes tagged #\(tagKey) and propose the properties this tag should track: a name and a type for each, with the options for select and status properties. Show me the schema before changing anything."
    }

    /// The folder part of a home, without a trailing `{title}` (typeHomeFolder).
    static func homeFolder(_ folder: String) -> String {
        isFolderNoteHome(folder) ? folder.split(separator: "/").dropLast().joined(separator: "/") : folder
    }

    /// The home gives each note its own folder (`…/{title}`).
    static func isFolderNoteHome(_ folder: String) -> Bool {
        folder.split(separator: "/").last == Substring(NoteType.titleSegment)
    }

    /// The home moved to `base` (nil clears it), keeping a folder-per-note
    /// layout (withTypeHomeFolder).
    static func withHomeFolder(_ home: String?, base: String?) -> String? {
        if let base, let home, isFolderNoteHome(home) { return base + "/" + NoteType.titleSegment }
        return base
    }

    /// The Folder row's line under its title (folderDescription).
    static func folderDescription(_ folder: String?) -> String {
        guard let folder else { return "Where new notes go" }
        return isFolderNoteHome(folder) ? "New notes go here, each in its own folder" : "New notes go here. Existing ones stay put."
    }

    /// An archive holds what is set aside, not where new notes go (isSetAsideFolder).
    static func isSetAside(_ name: String) -> Bool {
        name.hasPrefix("_") || name.hasPrefix(".") || ["archive", "archives", "archived", "archivio", "old", "trash"].contains(name.lowercased())
    }

    /// How many notes each option of a select-like value list uses
    /// (optionUseCounts): a single option once, a multi-select once per entry.
    static func optionUseCounts(_ values: [FrontmatterValue]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for value in values {
            let entries: [String]
            switch value {
            case let .string(s): entries = [s]
            case let .list(items): entries = items
            default: entries = []
            }
            for entry in Set(entries) { counts[entry, default: 0] += 1 }
        }
        return counts
    }
}

extension Vault {
    /// How many of `tag`'s notes among `paths` use each option of `key`
    /// (useOptionUsage): only the type's members count.
    func optionUsage(key: String, ofType tag: String, among paths: [String]) -> [String: Int] {
        let folded = NoteType.fold(tag)
        let values = self.paths(holding: key, among: paths).compactMap { path -> FrontmatterValue? in
            guard let text = try? read(path), Vault.typedTags(text).contains(folded) else { return nil }
            return NoteText.frontmatterValues(text).first { $0.key == key }?.value
        }
        return TypeEditing.optionUseCounts(values)
    }

    /// The folders `tag`'s notes already live in, fullest first, each with
    /// its count; archives left out (tagMemberFolders, useTypeFolderChoices).
    func memberFolders(ofType tag: String, among paths: [String], limit: Int = 3) -> [(folder: String, count: Int)] {
        let folded = NoteType.fold(tag)
        var counts: [String: Int] = [:]
        let paths = Set(paths)
        for (path, tags) in memberTags() where paths.contains(path) && tags.contains(folded) {
            counts[(path as NSString).deletingLastPathComponent, default: 0] += 1
        }
        return counts
            .filter { !$0.key.isEmpty && !$0.key.split(separator: "/").contains { TypeEditing.isSetAside(String($0)) } }
            .sorted { ($0.value, $1.key) > ($1.value, $0.key) }
            .prefix(limit)
            .map { ($0.key, $0.value) }
    }
}
