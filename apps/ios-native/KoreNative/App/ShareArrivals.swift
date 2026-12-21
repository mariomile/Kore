import Foundation

/// What the share sheet left for the app: the shares it could not write
/// itself go into the vault, then what was shared gets its whole content,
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
            for path in inbox?.drain(into: vault, pending: pending) ?? [] { VaultChangeSignal.post(path) }
            await pending.fill(in: vault, read: read) { path in
                await MainActor.run { NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path) }
            }
        }
        last = pass
        await withTaskCancellationHandler { await pass.value } onCancel: { pass.cancel() }
    }
}
