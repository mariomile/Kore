import SwiftUI

/// What the list under the Graph's map asks of its page.
enum NearGraphAction {
    case walk(String)
    case open(String)
    /// Makes the note a link names.
    case create(String)
    case tag(String)
    case showDays
    case turnMeaningOn
    case ask(RelationAsk)
    case remove(RelationGroup.Written, RelationGroup.End)
    case accept(RelationSuggestion)
    case dismiss(RelationSuggestion)
}

/// The notes near the one at the centre, by relation. A tap walks to a note,
/// its ••• names, changes or removes what ties it; under them, the notes Kore
/// proposes, a tap away from being linked.
struct NearGraphRows: View {
    let model: NearGraphModel
    let near: Nearby
    let tag: String?
    /// The dot of a note, or of a `#tag`.
    let color: (String) -> Color
    let isMeaningOn: Bool
    let act: (NearGraphAction) -> Void

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: Tokens.space5) {
                NearGraphHead(note: near.center.note, act: act)
                let relations = near.groups.filter { $0.adds != nil }
                if !relations.isEmpty {
                    KoreCard { ForEach(relations) { RelationBlock(group: $0, rows: members($0), act: act) } }
                }
                ForEach(near.groups.filter { $0.adds == nil }) { group in
                    KoreSection(label: group.title, count: group.members.count) { members(group) }.id(group.id)
                }
                if let tag {
                    KoreSection(label: "Tag") {
                        NearNoteButton(title: "#" + tag, color: color("#" + tag), isRing: true) { act(.tag(tag)) }.padding(.leading, Tokens.rowPadding)
                    }
                }
                if near.isAlone { quiet("No links yet. Add a relation, or link this note from its text.") }
                if near.hiddenDays > 0 {
                    KoreTextButton(title: near.hiddenDays == 1 ? "Show 1 daily note linked here" : "Show \(near.hiddenDays) daily notes linked here") { act(.showDays) }
                        .padding(.horizontal, KoreLayout.cardContent)
                }
                offered
            }
            .padding(.horizontal, KoreLayout.margin)
            .padding(.top, Tokens.space1)
            .padding(.bottom, Tokens.space8)
        }
        .accessibilityIdentifier("graph.list")
    }

    private func members(_ group: RelationGroup) -> NearMembers {
        NearMembers(group: group, shown: model.shown(group), marked: model.marked, color: color, open: { model.opened.insert(group.id) }, act: act)
    }

    private func quiet(_ words: String) -> some View {
        Text(words).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, KoreLayout.cardContent)
    }

    @ViewBuilder private var offered: some View {
        if !model.suggestions.isEmpty || model.isReading {
            KoreSection(label: "Not linked yet", count: model.suggestions.isEmpty ? nil : model.suggestions.count) {
                ForEach(model.suggestions) { suggestion in
                    NearSuggestionRow(suggestion: suggestion, color: color(suggestion.id), act: act)
                }
                if model.isReading { quiet("Reading your notes\u{2026}").padding(.vertical, Tokens.space2) }
            }
        }
        if !isMeaningOn {
            VStack(alignment: .leading, spacing: 0) {
                quiet("Search by meaning is off, so similar notes don\u{2019}t show.")
                KoreTextButton(title: "Turn it on") { act(.turnMeaningOn) }.padding(.horizontal, KoreLayout.cardContent)
            }
        }
    }
}

/// The note at the centre: its name, its first words, and what to do with it.
private struct NearGraphHead: View {
    let note: NoteSummary
    let act: (NearGraphAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space1) {
            Text(note.displayTitle)
                .font(.kore(.title)).foregroundStyle(Color(token: Tokens.text))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if !note.preview.isEmpty {
                Text(note.preview).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary)).lineLimit(2)
            }
            HStack(spacing: Tokens.space2) {
                KorePill(title: "Open note", icon: "Note", kind: .soft) { act(.open(note.path)) }
                    .accessibilityIdentifier("graph.open")
                KorePill(title: "Add relation", icon: "Plus", kind: .soft) { act(.ask(RelationAsk())) }
                    .accessibilityIdentifier("graph.add")
            }
            .padding(.top, Tokens.space2)
        }
        .padding(.horizontal, KoreLayout.cardContent)
    }
}

/// A relation: its name, which adds another note to it, beside its notes.
private struct RelationBlock: View {
    let group: RelationGroup
    let rows: NearMembers
    let act: (NearGraphAction) -> Void
    private static let labelWidth: CGFloat = 112

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Button { act(.ask(RelationAsk(relation: group.adds))) } label: {
                Text(group.title)
                    .font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
                    .lineLimit(2).multilineTextAlignment(.leading)
                    .padding(.leading, Tokens.rowPadding)
                    .frame(width: Self.labelWidth, alignment: .leading)
                    .frame(minHeight: NearNoteButton.height)
                    .contentShape(Rectangle())
            }
            .buttonStyle(KorePressStyle())
            .accessibilityLabel("\(group.title): add another")
            VStack(spacing: 0) { rows }
        }
        .id(self.group.id)
    }
}

/// The notes of one group, the first few until the rest are asked for.
private struct NearMembers: View {
    let group: RelationGroup
    let shown: [RelationGroup.Member]
    let marked: Set<NearRowID>
    let color: (String) -> Color
    let open: () -> Void
    let act: (NearGraphAction) -> Void

    var body: some View {
        BatchedRows(items: shown, upTo: shown.first { marked.contains(NearRowID(group: self.group.id, note: $0.id)) }?.id) { member in
            let row = NearRowID(group: self.group.id, note: member.id)
            NearMemberRow(member: member, color: color(member.id), isRelation: group.adds != nil, isMarked: marked.contains(row), act: act).id(row)
        }
        if shown.count < group.members.count {
            KoreTextButton(title: "Show \(group.members.count - shown.count) more", action: open)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, group.adds == nil ? Tokens.rowPadding : Tokens.space1)
        }
    }
}

/// A note tied to the centre, and what can be done with the tie.
private struct NearMemberRow: View {
    let member: RelationGroup.Member
    let color: Color
    let isRelation: Bool
    let isMarked: Bool
    let act: (NearGraphAction) -> Void

    var body: some View {
        HStack(spacing: 0) {
            if let linked = member.linked {
                NearNoteButton(title: member.title, color: color, isLocked: linked.isPrivate,
                               note: isRelation ? nil : DatePrefs.shortDate(linked.note.modified)) { act(.walk(linked.id)) }
            } else {
                // No page to walk to: the whole row says what can be done.
                Menu { actions } label: { NearNoteLabel(title: member.title, color: color, isRing: true, note: isRelation ? nil : RelationGroup.Member.missing) }
                    .accessibilityLabel("\(member.title), no note yet")
            }
            Menu { actions } label: {
                KoreIcon(name: "MoreHorizontal", size: 18)
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .frame(width: KoreLayout.target, height: NearNoteButton.height)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Options for \(member.title)")
        }
        .padding(.leading, isRelation ? Tokens.space1 : Tokens.rowPadding)
        .background(RoundedRectangle(cornerRadius: Tokens.radiusMd, style: .continuous)
            .fill(isMarked ? Color(token: Tokens.surfaceHover) : .clear).animation(.koreFade, value: isMarked))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("graph.row")
    }

    @ViewBuilder private var actions: some View {
        if let linked = member.linked {
            Button { act(.open(linked.id)) } label: { MenuLabel("Open note", icon: "Note") }
        } else {
            Button { if case .missing(let target) = member.end { act(.create(target)) } } label: { MenuLabel("Create note", icon: "Plus") }
        }
        if let written = member.written {
            Button { act(.ask(RelationAsk(end: member.end, replacing: written))) } label: { MenuLabel("Change relation…", icon: "Pencil") }
            Button(role: .destructive) { act(.remove(written, member.end)) } label: { MenuLabel("Remove relation", icon: "Trash", destructive: true) }
        } else {
            Button { act(.ask(RelationAsk(end: member.end))) } label: { MenuLabel("Name this link…", icon: "Pencil") }
        }
    }
}

/// A note like the centre and not linked: why, and the relation it could have.
private struct NearSuggestionRow: View {
    let suggestion: RelationSuggestion
    let color: Color
    let act: (NearGraphAction) -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button { act(.walk(suggestion.id)) } label: {
                HStack(spacing: Tokens.space3) {
                    NearDot(color: color, isRing: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(suggestion.note.note.displayTitle).font(.kore(.row)).foregroundStyle(Color(token: Tokens.text))
                        Text(suggestion.why).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, Tokens.rowPadding)
                .frame(minHeight: KoreLayout.rowNote)
                .contentShape(Rectangle())
            }
            .buttonStyle(KorePressStyle())
            .accessibilityIdentifier("graph.suggestion")
            Button { act(.dismiss(suggestion)) } label: {
                KoreIcon(name: "Close", size: 16)
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .frame(width: KoreLayout.target, height: KoreLayout.target)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("Don\u{2019}t suggest")
            KorePill(title: suggestion.relation.map { Relation.label($0.relation, $0.side) } ?? "Relation…", icon: "Plus", kind: .soft, compact: true) {
                act(.accept(suggestion))
            }
            .fixedSize()
            .padding(.trailing, Tokens.space2)
            .accessibilityIdentifier("graph.accept")
        }
    }
}

/// A row that goes to a note, or to a tag's.
private struct NearNoteButton: View {
    static let height: CGFloat = 48
    let title: String
    let color: Color
    var isRing = false
    var isLocked = false
    var note: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) { NearNoteLabel(title: title, color: color, isRing: isRing, isLocked: isLocked, note: note) }
            .buttonStyle(KorePressStyle())
    }
}

private struct NearNoteLabel: View {
    let title: String
    let color: Color
    var isRing = false
    var isLocked = false
    /// Said at the end of the row.
    var note: String? = nil

    var body: some View {
        HStack(spacing: Tokens.space3) {
            NearDot(color: color, isRing: isRing)
            Text(title).font(.kore(.row)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
            Spacer(minLength: 0)
            if isLocked { KoreIcon(name: "Lock", size: 14).foregroundStyle(Color(token: Tokens.textMuted)) }
            if let note { Text(note).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textMuted)).fixedSize() }
        }
        .frame(minHeight: NearNoteButton.height)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isLocked ? "\(title), private" : title)
    }
}

private struct NearDot: View {
    let color: Color
    let isRing: Bool

    var body: some View {
        Circle().strokeBorder(color, lineWidth: 1.5)
            .background(Circle().fill(isRing ? Color.clear : color))
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }
}
