import SwiftUI

extension View {
    /// "Remove type…": asks once, moves the type's definition to Trash and
    /// says so, with Undo. `turned` hears of the type once it is gone, and
    /// again once it is back, so a page on it can follow.
    func removesType(_ asked: Binding<TypeRemoval?>, turned: @escaping (NoteType, _ isGone: Bool) -> Void) -> some View {
        modifier(RemovesType(asked: asked, turned: turned))
    }
}

private struct RemovesType: ViewModifier {
    @Binding var asked: TypeRemoval?
    let turned: (NoteType, Bool) -> Void
    @Environment(VaultStore.self) private var store
    @State private var notice: PropertyNotice?

    func body(content: Content) -> some View {
        content
            .modifier(AskSheet(ask: $asked) { ask, answer in
                RemoveTypeForm(ask: ask) { answer { remove(ask.type) } }
            })
            .modifier(NoticeToast(notice: $notice, covered: asked != nil))
    }

    private func remove(_ type: NoteType) {
        Task {
            do {
                let removed = try await store.remove(type)
                withAnimation(.koreSnappy) { turned(type, true) }
                notice = PropertyNotice(text: "Removed the \(type.name) type", icon: "Trash") { putBack(removed) }
            } catch {
                Operations.shared.fail("Removing the \(type.name) type", error.localizedDescription)
            }
        }
    }

    private func putBack(_ removed: RemovedType) {
        Task {
            if await store.putBack(removed) {
                withAnimation(.koreSnappy) { turned(removed.type, false) }
            } else {
                Operations.shared.fail(removed.stuck)
            }
        }
    }
}

private struct RemoveTypeForm: View {
    let ask: TypeRemoval
    let confirm: () -> Void
    /// The source on Kore Cloud that writes this type, once it answered.
    @State private var connector: String?

    var body: some View {
        ConfirmForm(title: ask.title, words: ask.message(connector: connector), ok: "Remove type", confirm: confirm)
            .task { connector = await ConnectorSource.writing(type: ask.type.key) }
    }
}

/// "Remove type…", at the foot of every menu a type has.
struct RemoveTypeButton: View {
    let action: () -> Void

    var body: some View {
        Section {
            Button(role: .destructive, action: action) { MenuLabel("Remove type…", icon: "Trash", destructive: true) }
        }
    }
}
