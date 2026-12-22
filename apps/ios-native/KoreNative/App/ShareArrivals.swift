import Foundation

/// What the share sheet left for the app: the shares it could not write
/// itself go into the vault (an X post for the X type always: its note is
/// named once the post is read), then what was shared gets its whole content,
/// read here, since the sheet saved the link alone rather than wait on the
/// network. Kore opening and a share's wake both ask, one pass at a time.
@MainActor
enum ShareArrivals {
    private static var last: Task<Void, Never>?

    /// Returns once everything shared up to now was looked at; cancelled, it
    /// leaves the rest for the next pass.
    static func take(into vault: Vault, inbox: ShareInbox? = .shared, pending: PendingSourceNotes? = .shared,
                     read: @escaping @Sendable (SourceNote, Vault) async throws -> SourceNote.Content? = LinkContent.read) async {
        guard let pending else { return }
        // The pass under way may have looked before this share landed.
        let before = last
        let pass = Task.detached(priority: .utility) {
            await before?.value
            // First what needs no network: a slow read of a post never holds it back.
            if let inbox {
                for path in inbox.drain(into: vault, pending: pending) { VaultChangeSignal.post(path) }
                // The index, not the list on screen: that one may not be loaded, nor have the shares just written.
                for path in await XPostShare.drain(inbox, into: vault, titles: Set(vault.indexedNotes().map { TextRules.fold($0.title) }), read: read) { VaultChangeSignal.post(path) }
            }
            await pending.fill(in: vault, read: read) { path in
                await MainActor.run { NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path) }
            }
        }
        last = pass
        await withTaskCancellationHandler { await pass.value } onCancel: {
            // It may still be waiting for the pass before it.
            before?.cancel()
            pass.cancel()
        }
    }
}
