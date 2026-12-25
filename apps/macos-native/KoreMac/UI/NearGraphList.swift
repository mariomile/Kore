import AppKit
import SwiftUI

/// The notes near the one at the centre, by relation: each opens the walk,
/// and its menu names, changes or removes what ties it. Under them, the notes
/// Kore proposes, a click away from being linked.
struct NearGraphList: View {
    let model: NearGraphModel
    let near: Nearby
    let tag: String?
    let colors: GraphColors
    let isMeaningOn: Bool
    let walk: (String) -> Void
    let open: (String) -> Void
    let showDays: () -> Void
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: MacTokens.space5) {
                head
                let relations = near.groups.filter { $0.adds != nil }
                if !relations.isEmpty {
                    VStack(alignment: .leading, spacing: MacTokens.space2) {
                        ForEach(relations) { group in
                            RelationRow(group: group, model: model, add: { addNote(to: $0) }) { rows(of: group) }
                        }
                    }
                }
                ForEach(near.groups.filter { $0.adds == nil }) { group in
                    section(group.title, count: group.members.count, group: group) { rows(of: group) }.id(group.id)
                }
                if let tag {
                    section("Tag") { NearRow(title: "#" + tag, color: colors.ink(tag), isRing: true) { session.open(.tag(tag)) } }
                }
                if near.isAlone {
                    section("Links") { quiet("No links yet. Add a relation, or link this note from its text.") }
                }
                if near.hiddenDays > 0 {
                    SettingsButton(title: near.hiddenDays == 1 ? "Show 1 daily note linked here" : "Show \(near.hiddenDays) daily notes linked here",
                                   kind: .quiet, action: showDays)
                        .padding(.leading, -MacTokens.space1)
                }
                offered
            }
            .padding(.horizontal, MacTokens.space5)
            .padding(.top, MacTokens.space2)
            .padding(.bottom, MacTokens.space8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("graph.list")
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            Text(near.center.note.displayTitle)
                .font(MacTokens.font(MacTokens.textLg, .semibold)).foregroundStyle(MacTokens.text)
                .fixedSize(horizontal: false, vertical: true)
            if !near.center.note.preview.isEmpty {
                Text(near.center.note.preview).font(MacTokens.row).foregroundStyle(MacTokens.textSecondary).lineLimit(2)
            }
            HStack(spacing: MacTokens.space2) {
                SettingsButton(title: "Open note", icon: "Note", kind: .soft) { open(near.center.id) }
                    .accessibilityIdentifier("graph.open")
                SettingsButton(title: "Add relation", icon: "Plus", kind: .soft) { addRelation() }
                    .accessibilityIdentifier("graph.add")
            }
            .padding(.top, MacTokens.space1)
        }
        .padding(.leading, MacTokens.space2)
    }

    // MARK: Groups

    private func section(_ title: String, count: Int? = nil, group: RelationGroup? = nil, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: MacTokens.space1) {
            HStack(spacing: MacTokens.space2) {
                Text(title).foregroundStyle(MacTokens.textSecondary)
                if let count { Text(count.formatted()).foregroundStyle(MacTokens.textMuted).monospacedDigit() }
            }
            .font(MacTokens.meta)
            .padding(.leading, MacTokens.space2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onPointer { if let group { model.light(group: $0 ? group : nil) } }
            VStack(spacing: 0, content: rows)
        }
    }

    @ViewBuilder private func rows(of group: RelationGroup) -> some View {
        let members = group.members
        // One more than fits is shown: a button would take its place.
        let shown = model.opened.contains(group.id) || members.count <= NearGraphModel.rows + 1 ? members : Array(members.prefix(NearGraphModel.rows))
        ForEach(shown) { member in
            NearRow(title: member.title, color: colors.ink(member.linked.flatMap { store.noteTags[$0.id]?.first }), isRing: member.linked == nil,
                    trailing: member.linked.map { DatePrefs.shortDate($0.note.modified) } ?? "No note yet",
                    isLocked: member.linked?.isPrivate == true, id: member.id, model: model,
                    menu: { menu(member) }) {
                if let linked = member.linked { walk(linked.id) } else { popUp(menu(member)) }
            }
        }
        if shown.count < members.count {
            SettingsButton(title: "Show \(members.count - shown.count) more", kind: .quiet) {
                withAnimation(MacTokens.snappy) { _ = model.opened.insert(group.id) }
            }
            .padding(.leading, -MacTokens.space1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func quiet(_ words: String) -> some View {
        Text(words).font(MacTokens.row).foregroundStyle(MacTokens.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, MacTokens.space2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Not linked yet

    @ViewBuilder private var offered: some View {
        if !model.suggestions.isEmpty || !isMeaningOn {
            section("Not linked yet", count: model.suggestions.isEmpty ? nil : model.suggestions.count) {
                ForEach(model.suggestions) { suggestion in
                    SuggestionRow(suggestion: suggestion, model: model, color: colors.ink(store.noteTags[suggestion.id]?.first),
                                  accept: { accept(suggestion) }, dismiss: { write { try model.dismiss(suggestion, vault: store.vault) } }) { walk(suggestion.id) }
                }
                if !isMeaningOn {
                    HStack(alignment: .firstTextBaseline, spacing: MacTokens.space1) {
                        quiet("Search by meaning is off, so similar notes don’t show.")
                        SettingsButton(title: "Turn it on", kind: .link) { session.openSettings(.vault) }
                    }
                }
            }
        }
    }

    // MARK: Writing

    private var editor: RelationEditor {
        RelationEditor(vault: store.vault, center: near.center.id, title: { [store] in store.note(at: $0)?.displayTitle ?? NoteNaming.stem($0) },
                       edit: { [store, session] in try FileActions.write($0, store: store, session: session, $1) })
    }

    private var picker: RelationPicker { RelationPicker(near: near, editor: editor, store: store) }

    private func write(_ change: () throws -> RelationEditor.Done) {
        do {
            let done = try change()
            session.notify(done.notice) { [session] in
                do { try done.undo() } catch { session.notify(error.localizedDescription, failed: true) }
            }
        } catch {
            session.notify(error.localizedDescription, failed: true)
        }
    }

    private func addRelation() { picker.pickRelation { addNote(to: $0) } }

    private func addNote(to relation: RelationGroup.Written) {
        picker.pickNote(for: relation) { end in write { try editor.add(relation, to: end) } }
    }

    private func accept(_ suggestion: RelationSuggestion) {
        if let relation = suggestion.relation {
            write { try editor.add(relation, to: .note(suggestion.note)) }
        } else {
            picker.pickRelation { relation in write { try editor.add(relation, to: .note(suggestion.note)) } }
        }
    }

    private func menu(_ member: RelationGroup.Member) -> [MenuAction] {
        let opening: MenuAction = if let linked = member.linked {
            .button("Open note", icon: "Note") { open(linked.id) }
        } else {
            .button("Create note", icon: "Plus") { _ = store.createLinkedNote(member.title) }
        }
        guard let written = member.written else {
            return [opening, .button("Name this link…", icon: "Pencil") { picker.pickRelation { relation in write { try editor.add(relation, to: member.end) } } }]
        }
        return [opening,
                .button("Change relation…", icon: "Pencil") { picker.pickRelation { relation in write { try editor.change(written, to: relation, for: member.end) } } },
                .divider,
                .button("Remove relation", icon: "Trash", destructive: true) { write { try editor.remove(written, from: member.end) } }]
    }
}

@MainActor private func popUp(_ items: [MenuAction]) {
    NSMenu(items).popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
}

// MARK: - Rows

/// A relation: its name, which adds another note to it, beside its notes.
private struct RelationRow<Rows: View>: View {
    let group: RelationGroup
    let model: NearGraphModel
    let add: (RelationGroup.Written) -> Void
    @ViewBuilder let rows: () -> Rows
    @State private var isHovering = false

    var body: some View {
        HStack(alignment: .top, spacing: MacTokens.space1) {
            Button { group.adds.map(add) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(group.title).font(MacTokens.meta).foregroundStyle(isHovering ? MacTokens.text : MacTokens.textSecondary)
                        .lineLimit(2).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    KoreIcon(name: "Plus", size: 12).foregroundStyle(MacTokens.textSecondary).opacity(isHovering ? 1 : 0)
                }
                .padding(.leading, MacTokens.space2)
                .padding(.vertical, 8)
                .frame(width: 100, alignment: .topLeading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .rowFocusRing()
            .onPointer { inside in
                isHovering = inside
                model.light(group: inside ? group : nil)
            }
            .help("Add another")
            .accessibilityLabel("\(group.title): add another")
            VStack(spacing: 0, content: rows)
        }
        .id(self.group.id)
    }
}

/// A note near the centre.
private struct NearRow: View {
    let title: String
    let color: Color
    /// Nothing there yet, or a tag: a ring for a dot.
    var isRing = false
    var trailing: String? = nil
    var isLocked = false
    var id: String? = nil
    var model: NearGraphModel? = nil
    var menu: (() -> [MenuAction])? = nil
    let action: () -> Void
    @State private var isHovering = false

    private var isLit: Bool { isHovering || id.map { model?.lit.contains($0) == true } == true }

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space2) {
                NearRowDot(color: color, isRing: isRing)
                Text(title).font(MacTokens.row).foregroundStyle(isRing && trailing != nil ? MacTokens.textSecondary : MacTokens.text).lineLimit(1)
                if isLocked { KoreIcon(name: "Lock", size: 12, spoken: "Private").foregroundStyle(MacTokens.textMuted) }
                Spacer(minLength: MacTokens.space1)
                if let trailing, !(isHovering && menu != nil) {
                    Text(trailing).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).fixedSize()
                }
            }
            .padding(.leading, MacTokens.space2)
            .padding(.trailing, isHovering && menu != nil ? 32 : MacTokens.space2)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(isLit ? MacTokens.surfaceHover : .clear).toneFade(isLit))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .rowFocusRing(radius: MacTokens.radiusMd)
        .overlay(alignment: .trailing) {
            if let menu, isHovering {
                StripButton(icon: "MoreHorizontal", size: 14, muted: true, help: "Options") { popUp(menu()) }.padding(.trailing, 2)
            }
        }
        .onPointer { inside in
            isHovering = inside
            if let id { model?.light(inside ? id : nil) }
        }
        .contextMenu { if let menu { MenuItems(items: menu()) } }
        .accessibilityLabel(trailing == "No note yet" ? "\(title), no note yet" : title)
        .accessibilityIdentifier("graph.row")
    }
}

/// A note like the centre and not linked: why, and the relation it could have.
private struct SuggestionRow: View {
    let suggestion: RelationSuggestion
    let model: NearGraphModel
    let color: Color
    let accept: () -> Void
    let dismiss: () -> Void
    let action: () -> Void
    @State private var isHovering = false

    private var isLit: Bool { isHovering || model.lit.contains(suggestion.id) }

    var body: some View {
        HStack(spacing: MacTokens.space1) {
            Button(action: action) {
                HStack(spacing: MacTokens.space2) {
                    NearRowDot(color: color, isRing: true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(suggestion.note.note.displayTitle).font(MacTokens.row).foregroundStyle(MacTokens.text)
                        Text(suggestion.why).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, MacTokens.space2)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .rowFocusRing(radius: MacTokens.radiusMd)
            .accessibilityIdentifier("graph.suggestion")
            StripButton(icon: "Close", size: 12, muted: true, help: "Don’t suggest", action: dismiss)
                .opacity(isHovering ? 1 : 0)
            SettingsButton(title: suggestion.relation.map { Relation.label($0.relation, $0.side) } ?? "Relation…", icon: "Plus", kind: .soft, action: accept)
                .accessibilityIdentifier("graph.accept")
        }
        .padding(.trailing, MacTokens.space1)
        .frame(height: 46)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(isLit ? MacTokens.surfaceHover : .clear).toneFade(isLit))
        .onPointer { inside in
            isHovering = inside
            model.light(inside ? suggestion.id : nil)
        }
    }
}

private struct NearRowDot: View {
    let color: Color
    let isRing: Bool

    var body: some View {
        Circle().strokeBorder(color, lineWidth: 1.5)
            .background(Circle().fill(isRing ? Color.clear : color))
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }
}
