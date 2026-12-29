import SwiftUI

/// What was asked, from a menu, of a file that is no note: a photo, a PDF, a
/// canvas, a live page. By its path.
enum FileChange: Equatable {
    case rename(String), move(String), trash(String)
}

extension View {
    /// Asks what `change` needs, does it, and offers Undo over whatever screen
    /// is up then. `left` runs once the file is in the trash.
    func changesFiles(_ change: Binding<FileChange?>, left: @escaping () -> Void = {}) -> some View {
        modifier(ChangesFiles(change: change, left: left))
    }
}

private struct ChangesFiles: ViewModifier {
    @Binding var change: FileChange?
    let left: () -> Void
    @Environment(VaultStore.self) private var store
    @State private var naming: NameAsk?
    @State private var moving: Moving?
    @State private var trashing: TrashAsk?

    private struct Moving: Identifiable { let id: String }

    func body(content: Content) -> some View {
        content
            .asksName($naming)
            .asksTrash($trashing)
            .sheet(item: $moving) { file in
                FolderPicker(current: (file.id as NSString).deletingLastPathComponent) { move(file.id, to: $0) }
                    .environment(store)
            }
            .onChange(of: change) { _, asked in
                guard let asked else { return }
                change = nil
                Task { await ask(asked) }
            }
    }

    private func ask(_ change: FileChange) async {
        switch change {
        case .rename(let path) where CanvasDocument.isCanvas(path): await renameCanvas(path)
        case .rename(let path): renamePage(path)
        case .move(let path): moving = Moving(id: path)
        case .trash(let path): await trash(path)
        }
    }

    private func renamePage(_ path: String) {
        // The other names, to refuse a second page of one.
        store.pages.list()
        naming = NameAsk(title: "Rename live page", name: store.pages.pinned(path).name, limit: LivePageManifest.nameLimit,
                         hint: "Pins and permissions stay. The title inside the page doesn’t change.",
                         problem: { store.pages.problem($0, for: path) }) { name in
            do { try store.renameLivePage(path, to: name) } catch { Operations.shared.fail("Renaming the page", error.localizedDescription) }
        }
    }

    private func renameCanvas(_ path: String) async {
        let vault = store.vault
        let boards = await Task.detached(priority: .userInitiated) { vault.files().filter { $0.kind == .canvas }.map(\.path) }.value
        naming = NameAsk(title: "Rename canvas", name: CanvasDocument.displayName(path), hint: "Notes that link here are updated too.",
                         problem: { CanvasLibrary.problem($0, renaming: path, existing: boards) }) { name in
            Task {
                do { _ = try await store.renameCanvas(path, to: name) } catch { Operations.shared.fail("Renaming the canvas", error.localizedDescription) }
            }
        }
    }

    private func move(_ path: String, to folder: String) {
        let name = shownName(path), before = (path as NSString).deletingLastPathComponent
        Task {
            do {
                let now = try await store.moveFile(path, toFolder: folder)
                IntentInbox.shared.tell("Moved “\(name)” to \(FolderTree.name(of: folder))", icon: "FolderMove") {
                    Task {
                        do { _ = try await store.moveFile(now, toFolder: before) } catch { Operations.shared.fail("Moving “\(name)” back", error.localizedDescription) }
                    }
                }
            } catch { Operations.shared.fail("Moving “\(name)”", error.localizedDescription) }
        }
    }

    private func trash(_ path: String) async {
        let name = shownName(path), count = await store.notesShowing(file: path)
        let shown = count == 0 ? "" : "It shows in \(noteCountLabel(count)). "
        trashing = TrashAsk(name: name, title: "Move “\(name)” to Trash?",
                            words: shown + "You can undo it right after. Later it’s in the vault’s trash folder, which only opens on your Mac.") {
            Task {
                do {
                    let gone = try await store.trashFile(path)
                    left()
                    IntentInbox.shared.tell("Moved “\(name)” to Trash", icon: "Trash") {
                        Task {
                            guard await !store.restoreFile(gone) else { return }
                            Operations.shared.fail("Couldn’t put back “\(name)”", "Look in the vault’s trash folder, on your Mac.")
                        }
                    }
                } catch { Operations.shared.fail("Moving “\(name)” to Trash", error.localizedDescription) }
            }
        }
    }

    private func shownName(_ path: String) -> String { store.pages.entry(path)?.name ?? CanvasDocument.displayName(path) }
}

/// The menu of a file in a list or a grid, under its name and day.
struct FileMenu: View {
    let file: VaultFile
    let open: () -> Void
    let ask: (FileChange) -> Void
    @Environment(VaultStore.self) private var store

    private var place: URL { store.vault.url(for: file.path) }

    var body: some View {
        Section("\(file.name)\n\(file.modified.koreShort)") {
            Button(action: open) { MenuLabel("Open", icon: "ArrowRight") }
            if file.kind == .canvas || store.pages.entry(file.path) != nil {
                Button { ask(.rename(file.path)) } label: { MenuLabel("Rename…", icon: "Pencil") }
            }
            Button { ask(.move(file.path)) } label: { MenuLabel("Move to…", icon: "FolderMove") }
            ShareLink(item: place) { MenuLabel("Send a copy…", icon: "Share") }
        }
        TrashMenuButton { ask(.trash(file.path)) }
    }
}
