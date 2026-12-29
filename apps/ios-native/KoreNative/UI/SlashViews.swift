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

/// A stretch of the menu: rows of words, or a type's views as cards.
enum SlashPart: Equatable {
    /// The places its commands have in the list.
    case rows(Range<Int>)
    case cards(SlashType, Range<Int>)

    var range: Range<Int> {
        switch self { case .rows(let range), .cards(_, let range): range }
    }
}

extension SlashCommand {
    enum Step { case up, down, left, right }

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

    /// `commands` cut into what is drawn alike and together.
    static func parts(_ commands: [SlashCommand]) -> [SlashPart] {
        var parts: [SlashPart] = []
        for (place, command) in commands.enumerated() {
            switch (parts.last, command) {
            case (.cards(let type, let range), .view(let view)) where view.type == type: parts[parts.count - 1] = .cards(type, range.lowerBound..<place + 1)
            case (_, .view(let view)): parts.append(.cards(view.type, place..<place + 1))
            case (.rows(let range), _): parts[parts.count - 1] = .rows(range.lowerBound..<place + 1)
            case (_, _): parts.append(.rows(place..<place + 1))
            }
        }
        return parts
    }

    /// The command an arrow lights from the one at `place`, its cards
    /// `columns` to a line; nil when the arrow is the text's: sideways where
    /// there are no cards.
    static func step(_ step: Step, from place: Int, in commands: [SlashCommand], columns: Int) -> Int? {
        let parts = parts(commands)
        guard let here = parts.firstIndex(where: { $0.range.contains(place) }) else { return nil }
        /// The lines the arrows walk: a row, or cards side by side.
        var lines: [Range<Int>] = []
        for part in parts {
            switch part {
            case .rows(let range): lines += range.map { $0..<$0 + 1 }
            case .cards(_, let range): lines += stride(from: range.lowerBound, to: range.upperBound, by: columns).map { $0..<min($0 + columns, range.upperBound) }
            }
        }
        switch step {
        case .left, .right:
            guard case .cards(_, let range) = parts[here] else { return nil }
            return min(max(place + (step == .left ? -1 : 1), range.lowerBound), range.upperBound - 1)
        case .up, .down:
            guard let line = lines.firstIndex(where: { $0.contains(place) }) else { return nil }
            let next = lines[(line + (step == .up ? -1 : 1) + lines.count) % lines.count]
            return min(next.lowerBound + place - lines[line].lowerBound, next.upperBound - 1)
        }
    }
}
