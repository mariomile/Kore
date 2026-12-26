import SwiftUI

/// What the properties panel does to a note's fields: writes go through the
/// open editor, a field joins its type, and what changes more than the value
/// in front of the person says so in a notice with Undo.
@MainActor
struct NoteFieldActions {
    let path: String
    /// The page's editor, holding the note.
    var handle: EditorHandle?
    let store: VaultStore
    let session: MacSession

    /// An Undo can outlive the page it was made on: the note may be open in
    /// another one by then.
    private var editor: EditorHandle? { handle?.session == nil ? session.liveEditor(of: path) : handle }

    /// One change to the note's text: through the open editor, or the file
    /// itself when the panel outlives its editor for a frame.
    func rewrite(_ change: @escaping (String) -> String?) {
        if let handle = editor {
            handle.rewrite { change($0) ?? $0 }
            return
        }
        let vault = store.vault
        guard let text = try? vault.read(path), let next = change(text), next != text,
              (try? vault.save(next, to: path, base: text)) != nil else { return }
        store.noteChangedOnDisk(path)
    }

    func set(_ key: String, _ value: FrontmatterValue?) {
        rewrite { NoteText.settingProperty($0, key: key, value: value) }
    }

    /// Takes a field out of this note alone. Undo puts its lines back.
    func remove(_ line: PropertyLine) {
        var removed: RemovedProperty?
        rewrite { text in
            removed = RemovedProperty(line.key, from: text)
            return removed?.text
        }
        guard let removed else { return }
        session.notify("\(line.name) removed from this note") {
            rewrite { removed.restored(in: $0) }
        }
    }

    /// Hides a field in the notes of `type` (nil: in every note).
    func hide(_ line: PropertyLine, in type: String?, notice: String) {
        guard change(line.key, hidden: true, in: type) else { return }
        session.notify(notice) { change(line.key, hidden: false, in: type) }
    }

    func show(_ line: PropertyLine, in type: String?) { change(line.key, hidden: false, in: type) }

    @discardableResult
    private func change(_ key: String, hidden: Bool, in type: String?) -> Bool {
        do { try store.setHidden(key, hidden, in: type) } catch {
            FileActions.fail(error, doing: hidden ? "hide the field" : "show the field")
            return false
        }
        return true
    }

    /// Makes this note's own field one of `type`: every note of the type gets
    /// it, and only the type's note is written. True once the panels show it.
    /// The kind is read with the value as it stands in the open editor.
    func join(_ key: String, to type: NoteType) async -> Bool {
        let value = NoteText.frontmatterValues(editor?.session?.textView?.string ?? "").first { $0.key == key }?.value
        return await declare(key, on: type) { try await store.declare(looseKey: key, shown: value, at: path, on: type) }
    }

    /// Adds a new field to `type`.
    func add(_ property: TypeProperty, to type: NoteType) async -> Bool {
        await declare(property.name, on: type) { try await store.declare(property, on: type) }
    }

    private func declare(_ name: String, on type: NoteType, _ write: () async throws -> DeclaredProperty?) async -> Bool {
        do {
            guard let declared = try await write() else { return true }
            session.notify("\(name) is now on every \(type.name) note") {
                Task {
                    do { try await store.undo(declared) } catch { FileActions.fail(error, doing: "take \(name) off \(type.name)") }
                }
            }
            return true
        } catch {
            FileActions.fail(error, doing: "add \(name) to \(type.name)")
            return false
        }
    }
}
