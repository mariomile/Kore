import SwiftUI

/// A page that global search opens by name: Kore's own, or one of Settings.
enum SearchPage: Hashable, NamedPage {
    case daily, allNotes, tasks, chat, canvases, livePages, memory, activity, recentlyDeleted, settings
    case settingsPage(SettingsPage)

    static let all: [SearchPage] = [.daily, .allNotes, .tasks, .chat, .canvases, .livePages, .memory, .activity, .recentlyDeleted, .settings]
        + SettingsPage.allCases.map(SearchPage.settingsPage)

    var title: String {
        switch self {
        case .daily: "Daily"
        case .allNotes: "All notes"
        case .tasks: "Tasks"
        case .chat: "Chat"
        case .canvases: "Canvases"
        case .livePages: "Live pages"
        case .memory: "Memory"
        case .activity: "Activity"
        case .recentlyDeleted: "Recently deleted"
        case .settings: "Settings"
        case .settingsPage(let page): page.title
        }
    }

    /// The icon it has where it lives: its tab, its row on the Notes home or in Settings.
    var icon: String {
        switch self {
        case .daily: AppTab.daily.icon
        case .allNotes: "Notes"
        case .tasks: AppTab.tasks.icon
        case .chat: "Chat"
        case .canvases: "BoardView"
        case .livePages: "Sym-pulse"
        case .memory: "Notebook"
        case .activity: "History"
        case .recentlyDeleted: "Trash"
        case .settings: "Settings"
        case .settingsPage(let page): page.icon
        }
    }

    /// Where it is, beside its name.
    var detail: String? { if case .settingsPage = self { "Settings" } else { nil } }

    var keywords: [String] {
        switch self {
        case .daily: ["today", "journal"]
        case .allNotes: ["notes", "list"]
        case .tasks: ["todo"]
        case .chat: ["ask", "ai"]
        case .canvases: ["board"]
        case .livePages: ["web", "html", "dashboard", "artifacts"]
        case .memory: ["agents", "sessions", "decisions"]
        case .activity: ["changes", "history", "agents", "undo", "log"]
        case .recentlyDeleted: ["trash", "bin", "restore"]
        case .settings: ["preferences", "options"]
        case .settingsPage(.sync): ["kore cloud", "github", "backup", "devices"]
        case .settingsPage(.ai): ["ai", "model", "provider", "api key"]
        case .settingsPage(.agents): ["mcp", "claude", "chatgpt", "codex"]
        case .settingsPage(.connected): ["apps", "integrations", "calendar", "readwise", "granola"]
        case .settingsPage(.appearance): ["theme", "dark", "light", "font", "accent"]
        case .settingsPage(.writing): ["editor", "templates", "dates"]
        case .settingsPage(.vault): ["storage", "folder", "backup"]
        case .settingsPage(.about): ["version", "update"]
        }
    }
}

/// A folder that global search opens by name.
struct FolderHit: Identifiable, NamedPage {
    let path: String
    var id: String { path }
    var title: String { (path as NSString).lastPathComponent }
    let keywords: [String] = []

    /// Every folder that holds one of `notes`, at any depth, those nearest the top first.
    static func all(of notes: [NoteSummary]) -> [FolderHit] {
        var paths = Set<String>()
        for note in notes {
            var folder = note.folder
            while !folder.isEmpty, paths.insert(folder).inserted { folder = Vault.folder(of: folder) }
        }
        return paths.sorted { ($0.count { $0 == "/" }, $0) < ($1.count { $0 == "/" }, $1) }.map { FolderHit(path: $0) }
    }
}

/// The folders a search names, in a card over the notes it finds.
struct SearchFolderCard: View {
    let folders: [FolderHit]
    let open: (FolderHit) -> Void
    @Environment(VaultStore.self) private var store

    var body: some View {
        if !folders.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionLabel(text: "Folders")
                    .padding(.horizontal, Tokens.sectionInset)
                    .padding(.bottom, Tokens.space1)
                Card {
                    ForEach(folders) { folder in
                        PlaceRow(icon: store.folderIcon(folder.path), glyph: store.type(homedIn: folder.path)?.glyph, title: folder.title,
                                 count: store.noteCount(in: folder.path)) { open(folder) }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("search-folders")
        }
    }
}

/// The pages a search names, in a card over the notes it finds.
struct SearchPageCard: View {
    let pages: [SearchPage]
    let open: (SearchPage) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(text: "Pages")
                .padding(.horizontal, Tokens.sectionInset)
                .padding(.bottom, Tokens.space1)
            Card {
                ForEach(pages, id: \.self) { page in
                    PlaceRow(icon: page.icon, title: page.title, detail: page.detail) { open(page) }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search-pages")
    }
}
