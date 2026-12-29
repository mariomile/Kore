import SwiftUI

extension View {
    /// Runs `read` as the page shows, and again when a note changes or a file
    /// that is no note comes, goes or moves: those never touch the notes, so
    /// `VaultStore.revision` alone doesn't tell of them. A newer read cancels
    /// the one under way, which must then leave the page as it is.
    func readingFiles(_ read: @escaping () async -> Void) -> some View { modifier(FileReading(read: read)) }
}

private struct FileReading: ViewModifier {
    let read: () async -> Void
    @Environment(VaultStore.self) private var store
    @State private var filesTurn = 0

    private struct Turn: Equatable { let notes: Int, files: Int }

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .koreFilesChangedOnDisk).receive(on: RunLoop.main)) { _ in filesTurn += 1 }
            .task(id: Turn(notes: store.revision, files: filesTurn)) { await read() }
    }
}
