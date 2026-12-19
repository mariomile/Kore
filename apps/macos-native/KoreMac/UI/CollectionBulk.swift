import AppKit
import SwiftUI

/// A table's selected rows (use-list-selection): ⌘-click toggles a row,
/// ⇧-click takes the run from the last clicked one, a plain click opens the
/// note and lets the selection go.
struct RowSelection: Equatable {
    private(set) var paths: Set<String> = []
    private(set) var anchor: String?

    var isEmpty: Bool { paths.isEmpty }
    func contains(_ path: String) -> Bool { paths.contains(path) }

    /// Applies a click with these modifiers; true when the click was a
    /// selection gesture (the row must not open).
    mutating func click(_ path: String, order: [String], flags: NSEvent.ModifierFlags) -> Bool {
        if flags.contains(.command) {
            if paths.remove(path) == nil { paths.insert(path) }
            anchor = path
            return true
        }
        if flags.contains(.shift) {
            guard let to = order.firstIndex(of: path) else { return true }
            let from = anchor.flatMap { order.firstIndex(of: $0) } ?? to
            paths.formUnion(order[min(from, to)...max(from, to)])
            if anchor == nil { anchor = path }
            return true
        }
        clear()
        return false
    }

    mutating func clear() {
        paths = []
        anchor = nil
    }

    /// Only the rows the view still shows (a filter or a move can take some away).
    func kept(in order: [String]) -> [String] { order.filter(paths.contains) }
}

/// What a selection can do (all-notes-bulk-bar.tsx): tag, move, set a
/// field, trash. It floats over the table, out of its flow, so the rows never
/// move under the pointer when the first one is selected.
struct CollectionBulkBar: View {
    let notes: [NoteSummary]
    let properties: [SchemaProperty]
    /// The table's own optimistic write, once per note.
    let write: (NoteSummary, String, FrontmatterValue?) -> Void
    let clear: () -> Void
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: MacTokens.space1) {
            Text("\(notes.count) selected")
                .font(MacTokens.font(MacTokens.textXs))
                .monospacedDigit()
                .foregroundStyle(MacTokens.textSecondary)
                .padding(.leading, MacTokens.space3)
                .padding(.trailing, MacTokens.space1)
                .accessibilityIdentifier("bulk.count")
            // AppKit menus at the pointer (as PageMenu's Add tag): the bar's
            // pills stay plain buttons, and the menus are real NSMenus.
            Button { pop(MenuAction.addTag(carried: [], store: store) { tag($0) }) } label: { BulkLabel(icon: "Hash", text: "Tag") }
                .buttonStyle(.korePlain)
                .accessibilityLabel("Add tag (\(notes.count))")
            Button {
                guard case let .submenu(folders) = MenuAction.moveTo(current: commonFolder ?? "\u{0}", store: store, pick: { move(to: $0) }).kind else { return }
                pop(folders)
            } label: { BulkLabel(icon: "FolderMove", text: "Move") }
                .buttonStyle(.korePlain)
                .accessibilityLabel("Move (\(notes.count))")
            if !settable.isEmpty {
                Button { pop(settable.map { MenuAction(title: $0.name, kind: .submenu(values($0))) }) } label: { BulkLabel(icon: "Layers", text: "Property") }
                    .buttonStyle(.korePlain)
                    .accessibilityLabel("Set property (\(notes.count))")
            }
            Button(action: trash) { BulkLabel(icon: "Trash", text: "Trash", destructive: true) }
                .buttonStyle(.korePlain)
                .accessibilityLabel("Trash (\(notes.count))")
            Button(action: clear) {
                KoreIcon(name: "Close", size: 14)
                    .foregroundStyle(MacTokens.textMuted)
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(.korePlain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Clear selection")
        }
        .padding(MacTokens.space1)
        .background(Capsule().fill(MacTokens.surfaceHover).background(Capsule().fill(MacTokens.surface)))
        .overlay(Capsule().strokeBorder(MacTokens.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 5)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bulk.bar")
    }

    /// A formula, rollup or reverse field is computed: never written.
    private var settable: [SchemaProperty] {
        properties.filter { !["rollup", "reverse", "formula", "updated", "created"].contains($0.type) }
    }

    /// The folder every selected note is in, when they share one.
    private var commonFolder: String? {
        let folders = Set(notes.map(\.folder))
        return folders.count == 1 ? folders.first : nil
    }

    /// A field's choices: its options, Checked or Unchecked, or a typed value; then Clear.
    private func values(_ property: SchemaProperty) -> [MenuAction] {
        var items: [MenuAction]
        switch property.type {
        case "checkbox":
            items = [.button("Checked") { set(property, .bool(true)) }, .button("Unchecked") { set(property, .bool(false)) }]
        case "select", "status":
            items = property.options.map { option in .button(option) { set(property, .string(option)) } }
        default:
            items = [.button("Set value…") {
                guard let raw = FileActions.ask("Set \(property.name) on \(count)",
                                                message: "Writes the value into each note’s frontmatter.", ok: "Set property"),
                      let value = CollectionCSV.value(raw, as: property) else { return }
                set(property, value)
            }]
        }
        return items + [.divider, .button("Clear property") { set(property, nil) }]
    }

    private func pop(_ items: [MenuAction]) {
        // After the click has finished, so the menu's tracking never runs
        // inside the button's own event.
        let at = NSEvent.mouseLocation
        DispatchQueue.main.async { _ = NSMenu(items).popUp(positioning: nil, at: at, in: nil) }
    }

    private func set(_ property: SchemaProperty, _ value: FrontmatterValue?) {
        for note in notes { write(note, property.key, value) }
        session.notify("\(value == nil ? "Cleared" : "Set") \(property.name) on \(count)")
        clear()
    }

    private func tag(_ tag: String) {
        for note in notes {
            FileActions.edit(note.path, store: store, session: session) { NoteText.addingTag($0, tag: tag) ?? $0 }
        }
        session.notify("Tagged \(count) #\(tag)")
        clear()
    }

    private func move(to folder: String) {
        for note in notes { FileActions.move(note, to: folder, store: store, session: session) }
        session.notify("Moved \(count) to \(folder.isEmpty ? "the vault root" : folder)")
        clear()
    }

    private func trash() {
        let alert = NSAlert()
        alert.messageText = "Move \(count) to Trash?"
        alert.informativeText = "You can put them back from Recently deleted."
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let notes = notes
        let label = count
        clear()
        Task {
            var failed = 0
            for note in notes where (try? await store.trash(note)) == nil { failed += 1 }
            session.notify(failed == 0 ? "Moved \(label) to Trash" : "\(failed) couldn’t move to Trash", failed: failed > 0)
        }
    }

    private var count: String { "\(notes.count) \(notes.count == 1 ? "note" : "notes")" }
}

private struct BulkLabel: View {
    let icon: String
    let text: String
    var destructive = false
    @State private var hovering = false

    var body: some View {
        HStack(spacing: MacTokens.space1) {
            KoreIcon(name: icon, size: 14)
            Text(text).font(MacTokens.font(MacTokens.textXs)).lineLimit(1)
        }
        .fixedSize()
        .foregroundStyle(destructive && hovering ? MacTokens.destructive : MacTokens.textSecondary)
        .padding(.horizontal, MacTokens.space2)
        .frame(height: 28)
        .background(Capsule().fill(hovering ? MacTokens.surfaceActive : .clear))
        .contentShape(Capsule())
        .onHover { hovering = $0 }
    }
}

