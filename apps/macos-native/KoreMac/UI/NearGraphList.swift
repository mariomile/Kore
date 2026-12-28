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
    let turnMeaningOn: () -> Void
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
                    GraphSection(title: group.title, count: group.members.count, light: { model.light(group: $0 ? group : nil) }) { rows(of: group) }.id(group.id)
                }
                if let tag {
                    GraphSection(title: "Tag") { GraphRow(title: "#" + tag, face: .ring(colors.ink(tag))) { session.open(.tag(tag)) } }
                }
                if near.isAlone {
                    GraphSection(title: "Links") { GraphWords("No links yet. Add a relation, or link this note from its text.") }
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

    @ViewBuilder private func rows(of group: RelationGroup) -> some View {
        let shown = model.shown(group)
        BatchedRows(items: shown, upTo: shown.first { model.marked.contains(NearRowID(group: group.id, note: $0.id)) }?.id) { member in
            let row = NearRowID(group: group.id, note: member.id)
            let ink = colors.ink(member.linked.flatMap { store.noteTags[$0.id]?.first })
            GraphRow(title: member.title, face: member.linked == nil ? .ring(ink) : .dot(ink),
                     trailing: member.linked.map { DatePrefs.shortDate($0.note.modified) } ?? RelationGroup.Member.missing,
                     isMissing: member.linked == nil, isLocked: member.linked?.isPrivate == true,
                     light: GraphLight(isLit: { model.marked.contains(row) || model.lit.contains(member.id) }, set: { model.light($0 ? member.id : nil) }),
                     menu: { menu(member) }, action: member.linked.map { linked in { walk(linked.id) } })
                .id(row)
        }
        if shown.count < group.members.count {
            SettingsButton(title: "Show \(group.members.count - shown.count) more", kind: .quiet) {
                withAnimation(MacTokens.snappy) { _ = model.opened.insert(group.id) }
            }
            .padding(.leading, -MacTokens.space1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Not linked yet

    @ViewBuilder private var offered: some View {
        if !model.suggestions.isEmpty || !isMeaningOn || model.isReading {
            GraphSection(title: "Not linked yet", count: model.suggestions.isEmpty ? nil : model.suggestions.count, light: model.lightSuggestions) {
                ForEach(model.suggestions) { suggestion in
                    SuggestionRow(suggestion: suggestion, model: model, color: colors.ink(store.noteTags[suggestion.id]?.first),
                                  accept: { accept(suggestion) }, dismiss: { write { try model.dismiss(suggestion, vault: store.vault) } }) { walk(suggestion.id) }
                }
                if model.isReading { GraphWords("Reading your notes…").padding(.vertical, MacTokens.space2) }
                if !isMeaningOn {
                    HStack(alignment: .firstTextBaseline, spacing: MacTokens.space1) {
                        GraphWords("Search by meaning is off, so similar notes don’t show.")
                        SettingsButton(title: "Turn it on", kind: .link, action: turnMeaningOn)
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
            picker.pickRelation(with: .note(suggestion.note)) { relation in write { try editor.add(relation, to: .note(suggestion.note)) } }
        }
    }

    /// Makes the note a link names, and stays here: its dot fills in.
    private func create(_ target: String) {
        if let note = store.createLinkedNote(target) {
            session.notify(note.createdNotice)
        } else {
            session.notify("The note couldn’t be made", failed: true)
        }
    }

    private func menu(_ member: RelationGroup.Member) -> [MenuAction] {
        let opening: MenuAction = switch member.end {
        case .note(let linked): .button("Open note", icon: "Note") { open(linked.id) }
        case .missing(let target): .button("Create note", icon: "Plus") { create(target) }
        }
        guard let written = member.written else {
            return [opening, .button("Name this link…", icon: "Pencil") { picker.pickRelation(with: member.end) { relation in write { try editor.add(relation, to: member.end) } } }]
        }
        return [opening,
                .button("Change relation…", icon: "Pencil") { picker.pickRelation(with: member.end, insteadOf: written) { relation in write { try editor.change(written, to: relation, for: member.end) } } },
                .divider,
                .button("Remove relation", icon: "Trash", destructive: true) { write { try editor.remove(written, from: member.end) } }]
    }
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
                GraphIdeaLabel(title: suggestion.note.note.displayTitle, detail: suggestion.why, color: color)
            }
            .buttonStyle(.korePlain)
            .rowFocusRing(radius: MacTokens.radiusMd)
            .accessibilityIdentifier("graph.suggestion")
            QuietRowButton(icon: "Close", size: 12, help: "Don’t suggest", isFull: isHovering, action: dismiss)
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
