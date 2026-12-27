import Foundation

extension CardItem {
    /// How many cards are read before a grid shows, and at a time after that.
    static let atOnce = 60

    /// Reads the first cards, says so, then the ones further down before a
    /// scroll reaches them. Stops when its task is cancelled.
    @MainActor static func read(_ items: [CardItem], in vault: Vault, firstRead: () -> Void) async {
        await Task.detached(priority: .userInitiated) { readLooks(items.prefix(atOnce), in: vault) }.value
        guard !Task.isCancelled else { return }
        firstRead()
        let rest = Task.detached(priority: .utility) {
            for start in stride(from: atOnce, to: items.count, by: atOnce) {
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
