import SwiftUI

extension FileActions {
    /// "Remove type…": asks once, moves the type's definition to Trash and
    /// says so, with Undo. Its pages become the tag's, which its notes keep.
    static func removeType(_ type: NoteType, store: VaultStore, session: MacSession) {
        session.show(RemoveTypeDialog(ask: store.removal(of: type)) {
            Task {
                do { told(try await store.remove(type), store: store, session: session) } catch { fail(error, doing: "remove the \(type.name) type") }
            }
        })
    }

    /// The type's page follows by itself (TypePage); a tab on the definition's
    /// note closes, and comes back with it.
    private static func told(_ removed: RemovedType, store: VaultStore, session: MacSession) {
        let before = session.tabs.snapshot
        session.leave([removed.type.path])
        let after = session.tabs.snapshot
        offerBack("Removed the \(removed.type.name) type", named: "Remove Type", in: session) {
            if await store.putBack(removed) {
                _ = session.tabs.comeBack(to: before, from: after)
            } else {
                session.notify(removed.stuck, failed: true)
            }
        }
    }
}

private struct RemoveTypeDialog: View {
    let ask: TypeRemoval
    let act: () -> Void
    /// The source on Kore Cloud that writes this type, once it answered.
    @State private var connector: String?

    var body: some View {
        ConfirmDialog(title: ask.title, message: ask.message(connector: connector), ok: "Remove type", kind: .danger, act: act)
            .task { connector = await ConnectorSource.writing(type: ask.type.key) }
    }
}
