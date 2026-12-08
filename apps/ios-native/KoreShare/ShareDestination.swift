import SwiftUI

/// Where a share goes: today's daily note, a note picked from the vault, or a
/// new note named after what was shared.
enum ShareDestination: Equatable {
    case daily
    case note(path: String, title: String)
    case new

    private static let whereKey = "share.where"
    private static let noteKey = "share.note"

    /// The last choice, so a repeat share is one tap. A note that has since
    /// gone from the vault falls back to today.
    static func remembered(in notes: [NoteSummary]) -> ShareDestination {
        let defaults = Vault.shared
        switch defaults?.string(forKey: whereKey) {
        case "note":
            guard let path = defaults?.string(forKey: noteKey), let note = notes.first(where: { $0.path == path }) else { return .daily }
            return .note(path: note.path, title: note.displayTitle)
        case "new": return .new
        default: return .daily
        }
    }

    func remember() {
        let defaults = Vault.shared
        switch self {
        case .daily: defaults?.set("daily", forKey: Self.whereKey)
        case .note(let path, _):
            defaults?.set("note", forKey: Self.whereKey)
            defaults?.set(path, forKey: Self.noteKey)
        case .new: defaults?.set("new", forKey: Self.whereKey)
        }
    }
}

/// The sheet's "Where": three round-cornered rows, as the Tauri share sheet
/// has them. "A note" opens a search of the vault right under it; "New note"
/// opens a title field.
struct ShareWhere: View {
    let model: ShareModel
    @FocusState private var focus: Field?
    private enum Field { case search, title }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            Text("Where")
                .font(.inter(13, .medium))
                .foregroundStyle(Color(token: Tokens.textMuted))
                .padding(.horizontal, Tokens.space2)
            VStack(spacing: Tokens.space1) {
                ChoiceRow(icon: "Calendar", title: "Today", detail: todayDetail, selected: model.destination == .daily, id: "share-where-today") {
                    model.choose(.daily)
                }
                ChoiceRow(icon: "Note", title: noteTitle ?? "A note…", detail: noteDetail, selected: noteTitle != nil, id: "share-where-note") {
                    model.picking.toggle()
                    if model.picking { focus = .search }
                }
                if model.picking { picker }
                ChoiceRow(icon: "NotePlus", title: "New note", detail: newDetail, selected: model.destination == .new, id: "share-where-new") {
                    model.choose(.new)
                    focus = .title
                }
                if model.destination == .new { titleField }
            }
            .padding(Tokens.space1)
            .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
        }
    }

    private var picker: some View {
        VStack(spacing: Tokens.space1) {
            HStack(spacing: Tokens.space2) {
                KoreIcon(name: "Search", size: 20).foregroundStyle(Color(token: Tokens.textMuted))
                TextField("Search notes", text: Binding(get: { model.query }, set: { model.query = $0 }))
                    .font(.inter(16))
                    .focused($focus, equals: .search)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("share-note-search")
            }
            .padding(.horizontal, Tokens.space3)
            .frame(minHeight: 44)
            .background(Capsule().fill(Color(token: Tokens.surfaceActive)))
            let found = model.matches
            if found.isEmpty {
                Text(model.notes.isEmpty ? "Open Kore once and your notes appear here." : "No note matches “\(model.query)”.")
                    .font(.inter(14))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Tokens.space4)
            } else {
                ForEach(found) { note in
                    ChoiceRow(icon: "Note", title: note.displayTitle, detail: note.folder.isEmpty ? "Vault" : note.folder, selected: false, id: "share-note-row") {
                        model.choose(.note(path: note.path, title: note.displayTitle))
                    }
                }
            }
        }
        .padding(.horizontal, Tokens.space2)
        .padding(.bottom, Tokens.space2)
    }

    private var titleField: some View {
        TextField("Title", text: Binding(get: { model.newTitle }, set: { model.newTitle = $0 }))
            .font(.inter(17, .semibold))
            .focused($focus, equals: .title)
            .submitLabel(.done)
            .padding(.horizontal, Tokens.space4)
            .frame(minHeight: 48)
            .background(Capsule().fill(Color(token: Tokens.surfaceActive)))
            .padding(.horizontal, Tokens.space2)
            .padding(.bottom, Tokens.space2)
            .accessibilityIdentifier("share-new-title")
    }

    private var todayDetail: String {
        let day = Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide))
        return model.landsUnderLinks ? "\(day) · under Links" : day
    }

    private var noteTitle: String? {
        if case .note(_, let title) = model.destination { return title }
        return nil
    }

    private var noteDetail: String {
        guard case .note(let path, _) = model.destination else { return "Search your notes" }
        let folder = (path as NSString).deletingLastPathComponent
        return folder.isEmpty ? "At the end" : "\(folder) · at the end"
    }

    private var newDetail: String {
        model.destination == .new ? "Today gets a link to it" : "Named after what you share"
    }
}

/// One choice: a round icon, its name and a line under it. The chosen row
/// takes a step up the surface ramp.
private struct ChoiceRow: View {
    let icon: String
    let title: String
    let detail: String
    let selected: Bool
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.space3) {
                KoreIcon(name: icon, size: 22)
                    .foregroundStyle(Color(token: selected ? Tokens.textOnAccent : Tokens.textSecondary))
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color(token: selected ? Tokens.accentFill : Tokens.surfaceActive)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                    Text(detail).font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
                }
                Spacer(minLength: Tokens.space2)
                if selected { KoreIcon(name: "Check", size: 20).foregroundStyle(Color(token: Tokens.text)) }
            }
            .padding(.horizontal, Tokens.space3)
            .frame(minHeight: 56)
            .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(selected ? Color(token: Tokens.surfaceHover) : .clear))
            .contentShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}
