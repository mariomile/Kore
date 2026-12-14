import SwiftUI

/// A vault file that opens as a screen of its own rather than a note
/// (Tauri's fileScreenRoute): a canvas as its board, a base as a database.
enum FileRoute: Hashable {
    case canvas(String)
    /// A `.base` file and the view a `#View` link named, if any.
    case base(String, view: String?)
    /// Every canvas in the vault as a card (Tauri's Canvases page).
    case canvases
    /// Notes Kore Cloud keeps after they were deleted anywhere.
    case recentlyDeleted

    /// The kind of screen a link target opens as: nil for a note.
    static func opens(_ target: String) -> Bool {
        CanvasDocument.isCanvas(target) || isBase(target)
    }

    static func isBase(_ path: String) -> Bool {
        (path.split(separator: "#", maxSplits: 1).first.map(String.init) ?? path).lowercased().hasSuffix(".base")
    }

    /// The route for a vault file, a `#View` suffix kept for a base.
    static func of(_ path: String, view: String? = nil) -> FileRoute {
        isBase(path) ? .base(path, view: view) : .canvas(path)
    }

    @MainActor @ViewBuilder var screen: some View {
        switch self {
        case .canvas(let path): CanvasScreen(path: path)
        case .base(let path, let view): BaseScreen(path: path, view: view)
        case .canvases: CanvasesScreen()
        case .recentlyDeleted: RecentlyDeletedScreen()
        }
    }
}

/// What a pushed note opens as: a canvas or a base is its own screen
/// whichever way it was reached (search, a folder, recents, a deep link),
/// never its file text in the editor.
struct NoteDestination: View {
    let note: NoteSummary

    var body: some View {
        if FileRoute.opens(note.path) {
            FileRoute.of(note.path).screen
        } else {
            NoteEditorScreen(note: note)
                // Pull down at the top of the page: search, as on Daily and Tasks.
                .pullToSearch()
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
