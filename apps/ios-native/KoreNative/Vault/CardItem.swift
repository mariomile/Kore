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

    private var modified: Date {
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

    /// How many cards are read before a grid shows, and at a time after that.
    static let atOnce = 60
    private static let ahead = 3000

    /// Reads the first cards, says so, then the ones further down before a
    /// scroll reaches them. Stops when its task is cancelled.
    @MainActor static func read(_ items: [CardItem], in vault: Vault, firstRead: () -> Void) async {
        await Task.detached(priority: .userInitiated) { readLooks(items.prefix(atOnce), in: vault) }.value
        guard !Task.isCancelled else { return }
        firstRead()
        let rest = Task.detached(priority: .utility) {
            for start in stride(from: atOnce, to: min(items.count, ahead), by: atOnce) {
                guard !Task.isCancelled else { return }
                readLooks(items[start..<min(start + atOnce, items.count)], in: vault)
            }
        }
        await withTaskCancellationHandler { await rest.value } onCancel: { rest.cancel() }
    }

    /// Whether every one of these cards was read before.
    static func looksKnown(_ items: [CardItem], in vault: Vault) -> Bool {
        items.allSatisfy { item in
            switch item {
            case .note(let note): CardPreviews.shared.known(note, in: vault) != nil
            case .file(let file): CardLooks.shared.known(CardFile(file, in: vault)) != nil
            }
        }
    }

    /// Reads the shapes of these cards, off the main thread, so they show at
    /// their final height.
    private static func readLooks(_ items: some RandomAccessCollection<CardItem>, in vault: Vault) {
        let items = Array(items)
        DispatchQueue.concurrentPerform(iterations: items.count) { index in
            switch items[index] {
            case .note(let note): CardPreviews.shared.read(note, in: vault)
            case .file(let file): CardLooks.shared.read(CardFile(file, in: vault))
            }
        }
    }
}
