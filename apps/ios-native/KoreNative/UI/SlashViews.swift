import Foundation

/// A type as the slash menu offers it.
struct SlashType: Equatable {
    let tag: String
    let name: String

    init(_ type: NoteType) { (tag, name) = (type.tag, type.name) }

    /// The name's words, or the tag's first when the name has no letters.
    private var words: [String] {
        let split = { (text: String) in text.lowercased().split { !SlashCommand.isQueryCharacter($0) }.map(String.init) }
        let own = split(name)
        return own.isEmpty ? Array(split(tag).prefix(1)) : own
    }

    /// The words that find it: its whole tag, and each word of its name.
    var keywords: [String] { [tag.lowercased(), name.lowercased()] + words }

    /// What typed after the slash shows this type's views: as much of its
    /// name as a query can hold.
    var query: String { String((words.first ?? "").prefix(SlashCommand.queryLimit)) }
}

/// One of a type's views as the slash menu offers it; no id for all its notes.
struct SlashView: Equatable {
    let type: SlashType
    let id: String?
    let name: String
    let layout: SavedView.Layout
}

/// The heading a command stands under in the menu.
enum SlashGroup: Equatable {
    case text, lists, links, media, types, templates, callouts
    /// One type's views, under its name.
    case views(SlashType)

    var title: String {
        switch self {
        case .text: "Text"
        case .lists: "Lists and tables"
        case .links: "Links and dates"
        case .media: "Media"
        case .types: "Types"
        case .views(let type): type.name
        case .templates: "Templates"
        case .callouts: "Callouts"
        }
    }

    /// Its place in the menu.
    var rank: Int {
        switch self {
        case .text: 0
        case .lists: 1
        case .links: 2
        case .media: 3
        case .views: 4
        case .types: 5
        case .templates: 6
        case .callouts: 7
        }
    }

    /// The words that show all of it, typed whole; a type's are its commands' own.
    var words: [String] {
        if case .views = self { [] } else { title.lowercased().components(separatedBy: " and ") }
    }
}

/// The commands under one heading, by their places in the list.
struct SlashSection: Equatable {
    let group: SlashGroup
    let range: Range<Int>
}

extension SlashCommand {
    /// ↑ ↓, and with ⌥ the group before or after.
    enum Step { case up, down, groupUp, groupDown }

    var group: SlashGroup {
        switch self {
        case .heading1, .heading2, .heading3, .quote, .code, .divider: .text
        case .todo, .bullet, .numbered, .table: .lists
        case .link, .page, .date, .now: .links
        case .image, .embedLink, .embedHTML: .media
        case .callout: .callouts
        case .template: .templates
        case .view(let view): .views(view.type)
        case .newView(let type): .views(type)
        case .type: .types
        #if os(iOS)
        case .math: .text
        case .file: .media
        #endif
        }
    }

    /// What the vault's types add to the menu, in its order: each one's
    /// views with a new one last, then the types by name.
    static func types(_ types: [NoteType]) -> [SlashCommand] {
        var commands: [SlashCommand] = []
        for type in types {
            let own = SlashType(type)
            commands.append(.view(SlashView(type: own, id: nil, name: CollectionFence.allNotes, layout: .table)))
            for view in type.views { commands.append(.view(SlashView(type: own, id: view.id, name: view.name, layout: view.noteLayout))) }
            commands.append(.newView(own))
        }
        return commands + types.map { .type(SlashType($0)) }
    }

    /// `commands` under their headings.
    static func sections(_ commands: [SlashCommand]) -> [SlashSection] {
        var sections: [SlashSection] = []
        for (place, command) in commands.enumerated() {
            if let last = sections.last, last.group == command.group {
                sections[sections.count - 1] = SlashSection(group: last.group, range: last.range.lowerBound..<place + 1)
            } else {
                sections.append(SlashSection(group: command.group, range: place..<place + 1))
            }
        }
        return sections
    }

    /// The place a key lights from the one at `place`, round from the last to the first.
    static func step(_ step: Step, from place: Int, in commands: [SlashCommand]) -> Int {
        guard !commands.isEmpty else { return place }
        let sections = sections(commands), here = sections.firstIndex { $0.range.contains(place) } ?? 0
        let around = { (at: Int, count: Int) in (at + count) % count }
        return switch step {
        case .up: around(place - 1, commands.count)
        case .down: around(place + 1, commands.count)
        case .groupUp: sections[around(here - 1, sections.count)].range.lowerBound
        case .groupDown: sections[around(here + 1, sections.count)].range.lowerBound
        }
    }
}
