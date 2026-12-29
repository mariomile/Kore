import SwiftUI

/// What a note's page does to its fields beyond editing a value.
@MainActor
extension NoteChromeModel {
    /// Takes a field out of this note alone. Undo puts its lines back.
    func remove(_ field: NoteField) {
        Haptics.impact(.light)
        var removed: RemovedProperty?
        edit { text in
            removed = RemovedProperty(field.key, from: text)
            return removed?.text ?? text
        }
        guard let removed else { return }
        notice = PropertyNotice(text: "\(field.name) removed from this note", icon: "Trash") { [weak self] in
            self?.edit { removed.restored(in: $0) }
        }
    }

    func isHidden(_ field: NoteField) -> Bool { store?.hiddenFields.hides(field.key, of: field.owner) == true }

    func actions(for field: NoteField) -> [FieldAction] {
        FieldAction.all(for: field, types: types, hidden: store?.hiddenFields ?? HiddenNoteFields())
    }

    /// Carries out what a field offers.
    func perform(_ action: FieldAction, on field: NoteField) {
        switch action.kind {
        case .hide(let type):
            Haptics.impact(.light)
            guard setHidden(field.key, true, in: type) else { return }
            notice = PropertyNotice(text: action.hiddenNotice(field.name), icon: "EyeClosed") { [weak self] in
                self?.setHidden(field.key, false, in: type)
            }
        case .show(let type):
            Haptics.impact(.light)
            setHidden(field.key, false, in: type)
        case .join(let type): Task { await join(field, to: type) }
        case .taken: break
        case .clear:
            Haptics.impact(.light)
            set(field.key, nil)
        case .remove: remove(field)
        }
    }

    @discardableResult
    private func setHidden(_ key: String, _ hidden: Bool, in type: String?) -> Bool {
        guard let store else { return false }
        var saved = false
        folds {
            do {
                try store.setHidden(key, hidden, in: type)
                saved = true
            } catch { fail("Couldn't \(hidden ? "hide" : "show") \(key).") }
        }
        return saved
    }

    /// Makes this note's own field one of `type`: every note of the type gets
    /// it, and only the type's note is written.
    func join(_ field: NoteField, to type: NoteType) async {
        guard let store else { return }
        let path = path
        await declare(field.name, key: field.key, on: type) {
            try await store.declare(looseKey: field.key, shown: field.value, at: path, on: type)
        }
    }

    /// Adds a new field to `type`. True once the page has it.
    func add(_ property: TypeProperty, to type: NoteType) async -> Bool {
        guard let store else { return false }
        return await declare(property.name, key: property.key, on: type) { try await store.declare(property, on: type) }
    }

    @discardableResult
    private func declare(_ name: String, key: String, on type: NoteType, _ write: () async throws -> DeclaredProperty?) async -> Bool {
        let declared: DeclaredProperty?
        do { declared = try await write() } catch {
            fail("Couldn't add \(name) to \(type.name).")
            return false
        }
        fileTypes = store?.types
        land(key)
        guard let declared else { return true }
        Haptics.notify(.success)
        notice = PropertyNotice(text: "\(name) is now on every \(type.name) note") { [weak self] in
            Task {
                do { try await self?.store?.undo(declared) } catch { self?.fail("Couldn't take \(name) off \(type.name).") }
            }
        }
        return true
    }

    private func fail(_ text: String) {
        Haptics.notify(.error)
        notice = PropertyNotice(text: text, icon: "Info")
    }

    /// Washes the field's row in the accent for a moment: it just moved there.
    private func land(_ key: String) {
        landed = key
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            if landed == key { landed = nil }
        }
    }
}

/// The page's notice, kept up for five seconds of the page in view: one that
/// a sheet covers waits for it to go.
struct NoticeToast: ViewModifier {
    @Binding var notice: PropertyNotice?
    let covered: Bool

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let shown = notice {
                    GlassToast(text: shown.text, icon: shown.icon, action: shown.undo.map { undo in
                        (shown.button, {
                            // First, so an undo that fails can say so.
                            notice = nil
                            undo()
                        })
                    })
                    .id(shown.id)
                    .task(id: covered) {
                        guard !covered, (try? await Task.sleep(for: .seconds(5))) != nil else { return }
                        if notice?.id == shown.id { notice = nil }
                    }
                }
            }
            .animation(.koreSmooth, value: notice?.id)
    }
}

/// A property's actions, the same behind its name, behind the "+" of one its
/// type doesn't have, and where a list of properties is held.
struct PropertyActions: View {
    let field: NoteField
    let model: NoteChromeModel
    @Binding var renaming: NoteField?

    var body: some View {
        ForEach(model.actions(for: field), id: \.title) { action in
            if action.kind == .remove {
                Button { renaming = field } label: { Label("Rename", image: "NoteEdit") }
            }
            Button(role: action.isDestructive ? .destructive : nil) { model.perform(action, on: field) } label: {
                Label(action.title, image: icon(action.kind))
            }
            .disabled(action.kind == .taken)
        }
    }

    private func icon(_ kind: FieldAction.Kind) -> String {
        switch kind {
        case .hide: "EyeClosed"
        case .show: "Eye"
        case .join, .taken: "Plus"
        case .clear, .remove: "Trash"
        }
    }
}
