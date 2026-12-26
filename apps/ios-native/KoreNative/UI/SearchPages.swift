import SwiftUI

/// A page that global search opens by name: Kore's own, or one of Settings.
enum SearchPage: Hashable {
    case daily, allNotes, tasks, chat, canvases, memory, recentlyDeleted, settings
    case settingsPage(SettingsPage)

    static let all: [SearchPage] = [.daily, .allNotes, .tasks, .chat, .canvases, .memory, .recentlyDeleted, .settings]
        + SettingsPage.clusters.flatMap { $0 }.map(SearchPage.settingsPage) + [.settingsPage(.vault)]

    var title: String {
        switch self {
        case .daily: "Daily"
        case .allNotes: "All notes"
        case .tasks: "Tasks"
        case .chat: "Chat"
        case .canvases: "Canvases"
        case .memory: "Memory"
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
        case .memory: "Notebook"
        case .recentlyDeleted: "Trash"
        case .settings: "Settings"
        case .settingsPage(let page): page.icon
        }
    }

    /// Where it is, beside its name.
    var detail: String? { if case .settingsPage = self { "Settings" } else { nil } }

    /// Other words people look for it with.
    private var keywords: [String] {
        switch self {
        case .daily: ["today", "journal"]
        case .allNotes: ["notes", "list"]
        case .tasks: ["todo"]
        case .chat: ["ask", "ai"]
        case .canvases: ["board"]
        case .memory: ["agents", "sessions", "decisions"]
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

    /// The pages `words` name, best first, as the Mac's Quick Open ranks them:
    /// the name begins with the words, then a word of it, then a keyword.
    /// Three at most, so the notes stay in sight under them.
    static func matching(_ words: String, in pages: [SearchPage] = all) -> [SearchPage] {
        let words = words.lowercased()
        guard !words.isEmpty else { return [] }
        func rank(_ page: SearchPage) -> Int? {
            let title = page.title.lowercased()
            if title.hasPrefix(words) { return 0 }
            if title.contains(" " + words) { return 1 }
            return page.keywords.contains { $0.hasPrefix(words) } ? 2 : nil
        }
        let ranked = pages.map { ($0, rank($0)) }
        return Array((0...2).flatMap { wanted in ranked.filter { $0.1 == wanted }.map(\.0) }.prefix(3))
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
