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
/// field, trash. It sits above the table, as Notion's.
struct CollectionBulkBar: View {
    let notes: [NoteSummary]
    let properties: [SchemaProperty]
    /// The table's own optimistic write, once per note.
    let write: (NoteSummary, String, FrontmatterValue?) -> Void
    let clear: () -> Void
    /// Opens the Set property dialog, which the table holds: the bar comes
    /// and goes with the selection, a dialog must outlive it.
    let setProperty: () -> Void
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session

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
                Button(action: setProperty) { BulkLabel(icon: "Layers", text: "Property") }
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
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bulk.bar")
        .onAppear(perform: HitLog.install)
    }

    private var settable: [SchemaProperty] { Self.settable(properties) }

    /// A formula, rollup or reverse field is computed: never written.
    static func settable(_ properties: [SchemaProperty]) -> [SchemaProperty] {
        properties.filter { !["rollup", "reverse", "formula", "updated", "created"].contains($0.type) }
    }

    /// Writes one value on every note, then lets the selection go.
    static func set(_ property: SchemaProperty, _ value: FrontmatterValue?, on notes: [NoteSummary],
                    write: (NoteSummary, String, FrontmatterValue?) -> Void, session: MacSession) {
        for note in notes { write(note, property.key, value) }
        session.notify("\(value == nil ? "Cleared" : "Set") \(property.name) on \(notes.count) \(notes.count == 1 ? "note" : "notes")")
    }

    /// The folder every selected note is in, when they share one.
    private var commonFolder: String? {
        let folders = Set(notes.map(\.folder))
        return folders.count == 1 ? folders.first : nil
    }

    private func pop(_ items: [MenuAction]) {
        // After the click has finished, so the menu's tracking never runs
        // inside the button's own event.
        let at = NSEvent.mouseLocation
        DispatchQueue.main.async { _ = NSMenu(items).popUp(positioning: nil, at: at, in: nil) }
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

/// Set a property on the selection (all-notes-bulk-bar.tsx's dialog): the
/// field, then its value (a field's options as pills, else typed). An
/// empty value clears it.
struct BulkPropertySheet: View {
    let count: Int
    let properties: [SchemaProperty]
    let apply: (SchemaProperty, FrontmatterValue?) -> Void
    let cancel: () -> Void
    @State private var key: String
    @State private var raw = ""

    init(count: Int, properties: [SchemaProperty], apply: @escaping (SchemaProperty, FrontmatterValue?) -> Void, cancel: @escaping () -> Void) {
        self.count = count
        self.properties = properties
        self.apply = apply
        self.cancel = cancel
        _key = State(initialValue: properties.first?.key ?? "")
    }

    private var property: SchemaProperty? { properties.first { $0.key == key } }
    private var choices: [String]? {
        guard let property else { return nil }
        switch property.type {
        case "checkbox": return ["true", "false"]
        case "select", "status": return property.options
        default: return nil
        }
    }
    private var value: FrontmatterValue?? {
        guard let property else { return nil }
        let text = raw.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return .some(nil) }
        return CollectionCSV.value(text, as: property).map { .some($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space4) {
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                Text("Set a property on \(count) \(count == 1 ? "note" : "notes")")
                    .font(MacTokens.font(MacTokens.textLg, .semibold)).foregroundStyle(MacTokens.text)
                Text("Writes the value into each note’s frontmatter. An empty value clears the property instead.")
                    .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            pills(properties.map { ($0.key, $0.name) }, selected: key) { key = $0; raw = "" }
            if let choices {
                pills(choices.map { ($0, $0 == "true" ? "Checked" : $0 == "false" ? "Unchecked" : $0) }, selected: raw) { raw = raw == $0 ? "" : $0 }
            } else {
                KeyField(text: $raw, placeholder: "Empty clears the property", size: MacTokens.textSm, weight: .regular,
                         accessibilityLabel: "Value", submit: commit, cancel: cancel)
                    .padding(.horizontal, MacTokens.space3)
                    .frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(MacTokens.surfaceHover))
            }
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button(raw.trimmingCharacters(in: .whitespaces).isEmpty ? "Clear property" : "Set property", action: commit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(value == nil)
            }
        }
        .padding(MacTokens.space5)
        .frame(width: 440)
        .background(MacTokens.surface)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bulk.property")
    }

    private func commit() {
        guard let property, let value else { return }
        apply(property, value)
    }

    private func pills(_ items: [(String, String)], selected: String, pick: @escaping (String) -> Void) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: MacTokens.space1) {
                ForEach(items, id: \.0) { id, label in
                    Button { pick(id) } label: {
                        Text(label).font(MacTokens.font(MacTokens.textXs)).lineLimit(1)
                            .foregroundStyle(id == selected ? MacTokens.text : MacTokens.textSecondary)
                            .padding(.horizontal, MacTokens.space3)
                            .frame(height: 28)
                            .background(Capsule().fill(id == selected ? MacTokens.surfaceActive : MacTokens.surfaceHover))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.korePlain)
                    .accessibilityAddTraits(id == selected ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.never)
    }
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


/// `-KoreHitLog` (CI flows): logs which view each click lands on.
enum HitLog {
    private static var monitor: Any?
    static func install() {
        guard monitor == nil, ProcessInfo.processInfo.arguments.contains("-KoreHitLog") else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
            guard let window = event.window, let content = window.contentView else { return event }
            let hit = content.superview?.hitTest(event.locationInWindow) ?? content.hitTest(event.locationInWindow)
            var chain: [String] = []
            var view = hit
            while let v = view, chain.count < 14 { chain.append("\(type(of: v))\(v.frame.integral)"); view = v.superview }
            let entry = "\(event.type == .leftMouseDown ? "down" : "up") \(window.className) \(window.frame.integral) at \(event.locationInWindow) -> \(chain.joined(separator: " < "))\n"
            // In the vault: the flow reads it back (its runner can read the vault).
            if let vault = UserDefaults.standard.string(forKey: "KoreVaultPath") {
                let url = URL(fileURLWithPath: vault).appendingPathComponent(".kore-hitlog.txt")
                if let handle = try? FileHandle(forWritingTo: url) { handle.seekToEndOfFile(); handle.write(Data(entry.utf8)); try? handle.close() }
                else { try? entry.write(to: url, atomically: true, encoding: .utf8) }
            }
            return event
        }
    }
}

/// SwiftUI content in an AppKit hosting view of its own, sized to fit: a
/// control that must take clicks inside a page's hosting view.
struct OwnHost<Content: View>: NSViewRepresentable {
    let content: Content
    init(_ content: Content) { self.content = content }

    func makeNSView(context: Context) -> NSHostingView<Content> {
        let view = NSHostingView(rootView: content)
        view.sizingOptions = [.intrinsicContentSize]
        return view
    }

    func updateNSView(_ view: NSHostingView<Content>, context: Context) { view.rootView = content }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSHostingView<Content>, context: Context) -> CGSize? {
        nsView.fittingSize
    }
}
