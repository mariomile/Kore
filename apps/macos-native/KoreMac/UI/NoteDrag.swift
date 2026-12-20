import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// A note card being dragged (Info.plist exports it): its own type, so a
    /// text view never takes it as the note's path in plain text.
    static let koreNote = UTType(exportedAs: "app.kore.native.note")
}

/// What a dragged note card carries: the note's vault path.
struct NoteDrag: Transferable {
    let path: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(contentType: .koreNote) { Data($0.path.utf8) } importing: { NoteDrag(path: String(decoding: $0, as: UTF8.self)) }
    }
}

/// A folder that takes notes dropped on it (Tauri's folder drop targets in
/// the grid and the sidebar): the note moves there, its links follow as
/// with Move To. While a note hovers, the target takes the accent wash.
struct NoteDropTarget: ViewModifier {
    let folder: String
    var radius: CGFloat = MacTokens.radiusLg
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var over = false

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(MacTokens.accentSoft.opacity(over ? 1 : 0))
                    .allowsHitTesting(false)
            }
            .dropDestination(for: NoteDrag.self) { drags, _ in
                let notes = drags.compactMap { store.note(at: $0.path) }.filter { $0.folder != folder }
                for note in notes { FileActions.move(note, to: folder, store: store, session: session) }
                if !notes.isEmpty {
                    session.notify(notes.count == 1 ? "Moved to \((folder as NSString).lastPathComponent)" : "Moved \(notes.count) notes to \((folder as NSString).lastPathComponent)")
                }
                return !notes.isEmpty
            } isTargeted: { over = $0 }
            .animation(MacTokens.snappy, value: over)
    }
}

extension View {
    func takesNotes(into folder: String, radius: CGFloat = MacTokens.radiusLg) -> some View {
        modifier(NoteDropTarget(folder: folder, radius: radius))
    }
}
