import SwiftUI

/// Where a share goes: today's daily note, a note picked from the vault, or a
/// new note in any folder (`ShareModel.folder`).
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
/// has them. "A note" opens a search of the vault right under it; "A folder"
/// opens the folder pages.
struct ShareWhere: View {
    let model: ShareModel
    @FocusState private var searching: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            Text("Where")
                .font(.kore(.secondary, .medium))
                .foregroundStyle(Color(token: Tokens.textMuted))
                .padding(.horizontal, Tokens.space2)
            VStack(spacing: Tokens.space1) {
                WhereRow(icon: "Calendar", title: "Today", detail: todayDetail, selected: model.destination == .daily, id: "share-where-today") {
                    model.choose(.daily)
                }
                WhereRow(icon: "Note", title: noteTitle ?? "A note…", detail: noteDetail, selected: noteTitle != nil, id: "share-where-note") {
                    model.picking.toggle()
                    if model.picking { searching = true }
                }
                if model.picking { picker }
                WhereRow(icon: "Folder", title: model.destination == .new ? FolderTree.breadcrumb(model.folder.folder) : "A folder…",
                         detail: model.destination == .new ? newDetail : "A new note in any folder", selected: model.destination == .new, id: "share-where-new") {
                    model.choose(.new)
                    model.folder.pages = [.folders]
                }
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
                    .font(.kore(.row))
                    .focused($searching)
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
                    .font(.kore(.control))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Tokens.space4)
            } else {
                ForEach(found) { note in
                    WhereRow(icon: "Note", title: note.displayTitle, detail: note.folder.isEmpty ? "Vault" : note.folder, selected: false, id: "share-note-row") {
                        model.choose(.note(path: note.path, title: note.displayTitle))
                    }
                }
            }
        }
        .padding(.horizontal, Tokens.space2)
        .padding(.bottom, Tokens.space2)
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

    /// What a note of its own keeps beyond the link.
    private var newDetail: String {
        switch model.kind {
        case .video: "New note · transcript saved"
        case .page: "New note · full text saved"
        case .post: "New note · post saved"
        case nil: "New note"
        }
    }
}
