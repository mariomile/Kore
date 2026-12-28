import Foundation

/// One card of a grid: a note, or a file that is not one.
enum CardItem: Identifiable, Hashable, Sendable {
    enum Order { case newest, oldest, title, titleDescending }

    case note(NoteSummary), file(VaultFile)

    var id: String {
        switch self {
        case .note(let note): note.path
        case .file(let file): file.path
        }
    }

    var modified: Date {
        switch self {
        case .note(let note): note.modified
        case .file(let file): file.modified
        }
    }

    private var title: String {
        switch self {
        case .note(let note): note.displayTitle
        case .file(let file): file.title
        }
    }

    /// Notes and files as one stream in `order`. Both lists come sorted that
    /// way already; `pinnedOnTop` keeps the pinned notes that lead `notes` there.
    static func merged(_ notes: [NoteSummary], _ files: [VaultFile], by order: Order, pinnedOnTop: Bool = false) -> [CardItem] {
        let pinned = pinnedOnTop ? notes.prefix(while: \.pinned).map(CardItem.note) : []
        let left = notes.dropFirst(pinned.count).map(CardItem.note), right = files.map(CardItem.file)
        guard !right.isEmpty else { return pinned + left }
        func leads(_ first: CardItem, _ second: CardItem) -> Bool {
            switch order {
            case .newest: first.modified > second.modified
            case .oldest: first.modified < second.modified
            case .title: first.title.localizedStandardCompare(second.title) == .orderedAscending
            case .titleDescending: first.title.localizedStandardCompare(second.title) == .orderedDescending
            }
        }
        var out = pinned, note = 0, file = 0
        out.reserveCapacity(pinned.count + left.count + right.count)
        while note < left.count, file < right.count {
            if leads(right[file], left[note]) { out.append(right[file]); file += 1 } else { out.append(left[note]); note += 1 }
        }
        out.append(contentsOf: left[note...])
        out.append(contentsOf: right[file...])
        return out
    }
}
