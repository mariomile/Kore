import SwiftUI

/// A vault file that opens as a screen of its own rather than a note
/// (Tauri's fileScreenRoute): a canvas as its board, a base as a database.
enum FileRoute: Hashable {
    case canvas(String)
    /// A `.base` file and the view a `#View` link named, if any.
    case base(String, view: String?)
    /// A live page (`LivePageFile`).
    case page(String)
    /// Every canvas in the vault as a card (Tauri's Canvases page).
    case canvases
    /// Every live page, by name.
    case livePages
    /// What the agents remember, in a vault with a memory kit.
    case memory
    case memorySession(MemoryEpisodeEntry)
    /// What agents and the owner did to the vault, session by session.
    case activity
    case activitySession(ActivitySession.ID)
    /// Notes Kore Cloud keeps after they were deleted anywhere.
    case recentlyDeleted
    /// The Graph around a note.
    case graph(String)
    /// A file opened from Files or another app, where it is.
    case outside(OutsideGrant)

    /// The kind of screen a link target opens as: nil for a note.
    static func opens(_ target: String) -> Bool {
        CanvasDocument.isCanvas(target) || isBase(target)
    }

    static func isBase(_ path: String) -> Bool {
        (path.split(separator: "#", maxSplits: 1).first.map(String.init) ?? path).lowercased().hasSuffix(".base")
    }

    /// The screen of a web page that says it reads notes, even with a mark
    /// that does not read; nil for any other, which only Quick Look shows.
    @MainActor static func page(at path: String, in store: VaultStore) -> FileRoute? {
        guard LivePageDocument.isWeb(path), let kind = LivePageFile(headOf: store.vault.url(for: path)), kind != .sealed else { return nil }
        return .page(path)
    }

    /// The route for a vault file, a `#View` suffix kept for a base.
    static func of(_ path: String, view: String? = nil) -> FileRoute {
        isBase(path) ? .base(path, view: view) : .canvas(path)
    }

    @MainActor @ViewBuilder var screen: some View {
        switch self {
        case .canvas(let path): CanvasScreen(path: path)
        case .base(let path, let view): BaseScreen(path: path, view: view)
        case .page(let path): LivePageScreen(path: path)
        case .canvases: CanvasesScreen()
        case .livePages: LivePagesScreen()
        case .memory: MemoryScreen(withBack: true)
        case .memorySession(let entry): SessionDetail(entry: entry, withBack: true)
        case .activity: ActivityScreen()
        case .activitySession(let id): ActivitySessionScreen(id: id)
        case .recentlyDeleted: RecentlyDeletedScreen()
        case .graph(let path): NearGraphScreen(path: path)
        case .outside(let grant): OutsideScreen(grant: grant)
        }
    }
}

/// What a pushed note opens as: a canvas or a base is its own screen
/// whichever way it was reached (search, a folder, recents, a deep link),
/// never its file text in the editor.
struct NoteDestination: View {
    private let opened: NoteSummary
    /// The note where it is now, once it was renamed or moved elsewhere
    /// while this page was open (from a list, with its folder, on another device).
    @State private var followed: NoteSummary?
    /// How many moves the store had made when the page opened.
    @State private var since: Int?
    /// The page's own menu is moving it: it closes and opens again itself.
    @State private var leaving = false
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    init(note: NoteSummary) { opened = note }

    private var note: NoteSummary { followed ?? opened }

    var body: some View {
        page
            .id(note.path)
            .onAppear {
                if since == nil { since = store.fileMoves.count }
                follow()
                leaveIfTrashed()
            }
            .onChange(of: store.revision) { follow() }
    }

    private func follow() {
        guard !leaving, let since else { return }
        let path = store.place(of: opened.path, since: since)
        guard path != note.path, !path.hasPrefix(".trash/") else { return }
        if let caret = CaretMemory.saved(note.path) { CaretMemory.remember(caret, for: path) }
        followed = store.summary(at: path)
    }

    /// Back on a note deleted from another page: its editor saves nothing any
    /// more, so the page goes too.
    private func leaveIfTrashed() {
        guard !leaving, let since else { return }
        let path = store.place(of: opened.path, since: since)
        if path != opened.path, path.hasPrefix(".trash/") { dismiss() }
    }

    @ViewBuilder private var page: some View {
        if FileRoute.opens(note.path) {
            FileRoute.of(note.path).screen
        } else {
            NoteEditorScreen(note: note, leaving: $leaving)
                // Pull down at the top of the page: search, as on Daily and Tasks.
                .pullToSearch()
                .shows(.note(note.path))
                // Handoff: the Mac's Kore Native offers to open this note.
                .userActivity(NoteHandoff.type) { activity in
                    activity.title = note.title
                    activity.userInfo = ["path": note.path]
                    activity.isEligibleForHandoff = true
                }
        }
    }
}

/// Handoff with the Mac (Kore Native on macOS advertises and accepts the same type).
enum NoteHandoff {
    static let type = "app.kore.note"
}
