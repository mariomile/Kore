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

    private static func told(_ removed: RemovedType, store: VaultStore, session: MacSession) {
        let type = removed.type
        let page = MacRoute.type(type.key), tagPage = MacRoute.tag(type.key)
        let before = session.openTabs
        session.leave([type.path])
        session.replace(page, with: tagPage)
        let after = session.openTabs
        offerBack("Removed the \(type.name) type", named: "Remove Type", in: session) {
            guard await store.putBack(removed) else { return session.notify(removed.stuck, failed: true) }
            let isBack = session.comeBack(to: before, from: after)
            if !isBack { session.replace(tagPage, with: page) }
            if !isBack || before == after { session.notify("Put back the \(type.name) type") }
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
