import AppKit
import SwiftUI

/// One row of a Kore picker: what it shows and what a pick does.
struct PickerChoice: Identifiable {
    enum Face {
        /// A type's icon beside `#tag`.
        case type(NoteType)
        /// A Kore icon beside the title.
        case icon(String)
        /// The title drawn as a select option in its colour.
        case option([String: String])
        /// Whose tasks: the avatar beside the name.
        case person(TaskPerson)
    }

    let id: String
    /// The group's heading ("Configured", "Other tags"); rows of one group sit together.
    var section: String? = nil
    let title: String
    var face: Face = .icon("Hash")
    var trailing: String? = nil
    /// Already on the note: a check at the row's end.
    var picked = false
    /// A multi-select keeps the picker open after a pick.
    var keepsOpen = false
    let run: () -> Void
}

/// The picker Kore opens from a "+" or a value (Tauri's cmdk popovers:
/// note-type-picker.tsx, property option pickers): a search field, the
/// choices grouped under quiet headings (space, never lines), arrows move
/// the lit row, Return picks it, Esc closes. The field and the rows share
/// their edges: the lit row is as wide as the field, glyph under glyph.
struct ChoicePicker: View {
    let prompt: String
    let empty: String
    /// The rows for what is typed.
    let rows: (String) -> [PickerChoice]
    let close: () -> Void
    var width: CGFloat = Self.widths.lowerBound
    /// A line over the rows for what is typed: why it can't be used, or what a pick changes.
    var note: (String) -> String? = { _ in nil }
    private static let widths: ClosedRange<CGFloat> = 256...400
    @State private var query = ""
    @State private var lit = LitRow()

    var body: some View {
        let typed = query.trimmingCharacters(in: .whitespaces)
        let shown = rows(typed), said = note(typed)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: MacTokens.space2) {
                KoreIcon(name: "Search", size: 14).foregroundStyle(MacTokens.textMuted).frame(width: 16)
                KeyField(text: $query, placeholder: prompt, weight: .regular, accessibilityLabel: prompt,
                         submit: { lit.light(lit.index); choose(lit.index, in: shown) }, cancel: close, keys: { key in
                             switch key {
                             case .down: lit.light(min(lit.index + 1, max(0, shown.count - 1)))
                             case .up: lit.light(max(lit.index - 1, 0))
                             }
                         })
                    .onChange(of: query) { lit.light(0) }
            }
            .padding(.horizontal, MacTokens.space3)
            .frame(height: 28)
            .background(Capsule().fill(MacTokens.surfaceHover))
            .padding(MacTokens.space2)
            if let said {
                Text(said).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, MacTokens.space5)
                    .padding(.bottom, MacTokens.space2)
                    .accessibilityIdentifier("picker.note")
            }
            PageScroll {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, choice in
                        if let section = choice.section, index == 0 || shown[index - 1].section != section {
                            Text(section)
                                .font(MacTokens.meta)
                                .foregroundStyle(MacTokens.textMuted)
                                .padding(.horizontal, MacTokens.space3)
                                .padding(.top, index == 0 ? 0 : MacTokens.space2)
                                .padding(.bottom, 2)
                        }
                        Button { choose(index, in: shown) } label: { ChoiceRow(choice: choice, lit: index == lit.index) }
                            .buttonStyle(.korePlain)
                            .onContinuousHover { if case .active = $0, let row = lit.pointed(at: index) { lit = row } }
                            .accessibilityIdentifier("picker.row")
                            .accessibilityLabel(choice.title)
                            .accessibilityAddTraits(choice.picked ? .isSelected : [])
                    }
                    if shown.isEmpty, said == nil {
                        Text(empty).font(MacTokens.row).foregroundStyle(MacTokens.textMuted)
                            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                            .padding(.horizontal, MacTokens.space3)
                    }
                }
                .padding(.horizontal, MacTokens.space2)
                .padding(.bottom, MacTokens.space2)
            }
            .frame(maxHeight: 320)
            .fixedSize(horizontal: false, vertical: true)
            // The arrow of a card above its value is a safe area, which a list scrolls under.
            .clipped()
        }
        .panelWidth(width)
        .accessibilityIdentifier("picker")
    }

    /// The width that shows the longest of `options` whole, within reason:
    /// past the widest, the badge shortens in its middle.
    static func width(showing options: [String]) -> CGFloat {
        let widest = options.map(OptionBadge.width).max() ?? 0
        let whole = widest + ChoiceRow.besideBadge + 2 * MacTokens.space2
        return min(max(whole, widths.lowerBound), widths.upperBound)
    }

    private func choose(_ index: Int, in shown: [PickerChoice]) {
        guard shown.indices.contains(index) else { return }
        let choice = shown[index]
        choice.run()
        if choice.keepsOpen { query = "" } else { close() }
    }
}

struct ChoiceRow: View {
    /// What a row holds besides its option's badge: the insets, the check and the gaps
    /// around the spacer (its own least length and the stack's two).
    static let besideBadge = 2 * MacTokens.space3 + 3 * MacTokens.space2 + checkSize
    private static let checkSize: CGFloat = 12
    let choice: PickerChoice
    let lit: Bool

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            switch choice.face {
            case .type(let type):
                TypeGlyph(type: type, size: 14).frame(width: 16)
                Text(choice.title).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
            case .icon(let name):
                KoreIcon(name: name, size: 14).foregroundStyle(MacTokens.textSecondary).frame(width: 16)
                Text(choice.title).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
            case .option(let colors):
                // Options often differ at their end (`… #2`): that stays.
                OptionBadge(option: choice.title, colors: colors, fits: true).truncationMode(.middle)
            case .person(let person):
                TaskPersonFace(person: person, size: 18).frame(width: 18)
                Text(choice.title).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
            }
            Spacer(minLength: MacTokens.space2)
            if let trailing = choice.trailing {
                Text(trailing).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).lineLimit(1)
            }
            if choice.picked {
                KoreIcon(name: "Check", size: Self.checkSize).foregroundStyle(MacTokens.accent)
            }
        }
        .padding(.horizontal, MacTokens.space3)
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(lit ? MacTokens.surfaceActive : .clear))
        .contentShape(Rectangle())
    }
}

extension PickerChoice {
    /// Add tag (DesktopTagPickerPopover): the vault's types the note doesn't
    /// carry, then its other tags by use, then "Create #typed".
    @MainActor static func tags(_ query: String, carried: [String], store: VaultStore, add: @escaping (String) -> Void) -> [PickerChoice] {
        let have = Set(carried.map { $0.lowercased() })
        let q = query.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).lowercased()
        let pick: (String) -> () -> Void = { tag in { store.rememberTag(tag); add(tag) } }
        let types = store.types.filter { !have.contains($0.key) && (q.isEmpty || $0.key.contains(q) || $0.name.lowercased().contains(q)) }
        let typed = Set(store.types.map(\.key))
        let others = store.tagSuggestions(for: q, limit: 12).filter { !have.contains($0.lowercased()) && !typed.contains($0.lowercased()) }
        var rows = types.map { type in
            PickerChoice(id: "type:" + type.key, section: "Configured", title: "#" + type.tag, face: .type(type), trailing: type.name, run: pick(type.tag))
        }
        rows += others.map { tag in PickerChoice(id: "tag:" + tag, section: "Other tags", title: "#" + tag, run: pick(tag)) }
        let exists = rows.contains { $0.title.dropFirst().lowercased() == q } || have.contains(q)
        if !q.isEmpty, !exists {
            let fresh = query.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
            rows.append(PickerChoice(id: "new:" + q, title: "Create #\(fresh)", face: .icon("Plus"), run: pick(fresh)))
        }
        return rows
    }

    /// A select's options in their colours (the one held checked), then
    /// "Create" for a typed one, then Clear.
    static func options(_ query: String, all: [String], picked: [String], colors: [String: String], multi: Bool,
                        set: @escaping ([String]) -> Void) -> [PickerChoice] {
        let q = query.lowercased()
        var rows = all.filter { q.isEmpty || $0.lowercased().contains(q) }.map { option in
            let on = picked.contains(option)
            return PickerChoice(id: "option:" + option, title: option, face: .option(colors), picked: on, keepsOpen: multi) {
                set(multi ? (on ? picked.filter { $0 != option } : picked + [option]) : [option])
            }
        }
        if !q.isEmpty, !all.contains(where: { $0.lowercased() == q }) {
            rows.append(PickerChoice(id: "new:" + q, title: "Create “\(query)”", face: .icon("Plus"), keepsOpen: multi) {
                set(multi ? picked + [query] : [query])
            })
        }
        if !picked.isEmpty, q.isEmpty {
            rows.append(PickerChoice(id: "clear", title: "Clear", face: .icon("Close")) { set([]) })
        }
        return rows
    }
}

extension PickerChoice {
    /// A relation's notes: the linked ones checked and first, then the
    /// newest of the field's type (or of the vault), then "Create" for a
    /// title no note has, then Clear. A field of many links stays open.
    @MainActor static func notes(_ query: String, type: String?, links: [String], many: Bool, store: VaultStore,
                                 set: @escaping ([String]) -> Void) -> [PickerChoice] {
        let kind = type.flatMap { $0.isEmpty ? nil : $0 }
        let pool = kind.map { store.notes(ofType: $0) } ?? store.notes
        // One type's notes are a short, known list; the vault's are not.
        let limit = kind == nil ? 8 : 50
        let link: (NoteSummary) -> String = { "[[\(NoteLink.name(of: $0))]]" }
        func pick(_ note: NoteSummary) { set(many ? links + [link(note)] : [link(note)]) }

        var rows = links.filter { query.isEmpty || NoteField.linkLabel($0).localizedStandardContains(query) }.map { held in
            PickerChoice(id: "linked:" + held, title: NoteField.linkLabel(held), face: .icon("Note"), picked: true, keepsOpen: many) {
                set(links.filter { $0 != held })
            }
        }
        let found = newest(limit, of: pool) { note in
            (query.isEmpty || note.matches(query) || note.displayTitle.localizedStandardContains(query))
                && !links.contains { NoteLink.names($0, note) }
        }
        rows += found.map { note in
            PickerChoice(id: "note:" + note.path, title: note.displayTitle, face: .icon("Note"),
                         trailing: note.folder.isEmpty ? nil : note.folder, keepsOpen: many) { pick(note) }
        }
        if !query.isEmpty, !pool.contains(where: { $0.title.compare(query, options: .caseInsensitive) == .orderedSame }) {
            let made = kind.flatMap { store.type($0) }
            rows.append(PickerChoice(id: "new", title: made.map { "Create “\(query)” in #\($0.tag)" } ?? "Create note “\(query)”",
                                     face: .icon("Plus"), keepsOpen: many) {
                if let note = made.map({ store.newNote(of: $0, titled: query) }) ?? store.createLinkedNote(query) { pick(note) }
            })
        }
        if !links.isEmpty, query.isEmpty {
            rows.append(PickerChoice(id: "clear", title: "Clear", face: .icon("Close")) { set([]) })
        }
        return rows
    }

    /// The `limit` notes changed last among those that `fit`, without
    /// sorting a whole vault at every key.
    static func newest(_ limit: Int, of notes: [NoteSummary], fit: (NoteSummary) -> Bool) -> [NoteSummary] {
        var kept: [NoteSummary] = []
        for note in notes {
            if kept.count == limit, note.modified <= kept[limit - 1].modified { continue }
            guard fit(note) else { continue }
            kept.insert(note, at: kept.firstIndex { $0.modified < note.modified } ?? kept.count)
            if kept.count > limit { kept.removeLast() }
        }
        return kept
    }
}

/// A picker opened from AppKit (a page menu row, a bar button): a popover
/// at the pointer, in the key window.
@MainActor enum ChoicePopover {
    private static var open: NSPopover?

    static func show(prompt: String, empty: String, note: @escaping (String) -> String? = { _ in nil },
                     rows: @escaping (String) -> [PickerChoice]) {
        let at = NSEvent.mouseLocation
        // After the click has finished, so the popover never opens inside the button's own event.
        DispatchQueue.main.async {
            // The picker before this one may still have the keys while it goes.
            let last = open?.contentViewController?.view.window
            open?.close()
            guard let window = [NSApp.keyWindow, NSApp.mainWindow].compactMap({ $0 }).first(where: { $0 !== last }), let view = window.contentView else { return }
            let popover = NSPopover()
            popover.behavior = .transient
            popover.contentViewController = NSHostingController(rootView: ChoicePicker(prompt: prompt, empty: empty, rows: rows, close: { [weak popover] in
                popover?.close()
            }, note: note))
            let point = view.convert(window.convertPoint(fromScreen: at), from: nil)
            popover.show(relativeTo: NSRect(x: point.x, y: point.y, width: 1, height: 1), of: view, preferredEdge: .minY)
            open = popover
        }
    }
}
