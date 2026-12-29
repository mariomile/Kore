import SwiftUI

/// Pushes a note on the navigation stack the caller lives in. Each tab's
/// stack installs its own, so a link opens in the tab you tapped it in.
struct OpenNoteAction: Equatable {
    let push: (NoteSummary) -> Void
    /// Pushes a file's own screen: a `.canvas` board, a `.base` database.
    var route: (FileRoute) -> Void = { _ in }
    /// The tab stack it pushes on. Two actions of the same stack are the
    /// same action: the app rebuilds them each time its root redraws (a
    /// note opened, a tab switched), and a new closure every time made
    /// every screen that reads `openNote` redraw too, the Tasks list in all
    /// its rows (300 ms a note open on Projects).
    var stack: String?

    /// True on a tab's stack, which holds routes only: a page put on it with a
    /// link of its own is gone as soon as a route goes over it, and Back skips it.
    var onTab: Bool { stack != nil }

    static func == (a: Self, b: Self) -> Bool { a.stack != nil && a.stack == b.stack }
    func callAsFunction(_ note: NoteSummary) { push(note) }

    /// Opens the note at `path` on the line at `offset` in its text; at 0, as
    /// it was left.
    @MainActor func callAsFunction(path: String, at offset: Int, in store: VaultStore) {
        Perf.shared.begin("note_open")
        IntentInbox.shared.anchor = offset > 0 ? NoteAnchor(path: path, spot: .offset(offset)) : nil
        push(store.summary(at: path))
    }

    /// Opens a tapped `[[link]]`. A date (a chip) opens that day in Daily;
    /// a name with no note becomes one, as Tauri does.
    @MainActor func callAsFunction(link: String, in store: VaultStore) {
        let target = VaultStore.linkTarget(link)
        if target.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil, let day = TaskDates.iso.date(from: target) {
            IntentInbox.shared.day = day
            return
        }
        if FileRoute.opens(target) {
            // `[[Board.base#View]]` opens that view of the base.
            let view = link.split(separator: "#", maxSplits: 1).dropFirst().first.map { String($0).trimmingCharacters(in: .whitespaces) }
            if let path = store.filePath(target) { route(FileRoute.of(path, view: view)) } else { Haptics.notify(.warning) }
            return
        }
        guard !target.isEmpty else { Haptics.notify(.warning); return }
        if LivePageDocument.isWeb(target), let path = store.filePath(target) {
            if let page = FileRoute.page(at: path, in: store) { route(page) } else { FilePreview.show(store.vault.url(for: path)) }
            return
        }
        let listed = store.resolve(link)
        // The index has no claim: the files on disk answer before anything is
        // created, so the first read of a vault never makes an empty copy (Tauri #968).
        let onDisk: LinkLookup = listed == nil
            ? store.vault.lookupNoteFile(named: (target as NSString).lastPathComponent, templates: NoteTemplates.Layout.load(root: store.vault.root).folder)
            : .missing
        switch LinkOpening.plan(listed: listed?.path, onDisk: onDisk, firstReadDone: store.loaded) {
        case .open(let path):
            Perf.shared.begin("note_open")
            // `[[Note#Heading]]`, `[[Note#^id]]`: the editor scrolls there.
            let spot = link.split(separator: "#", maxSplits: 1).dropFirst().first
                .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            IntentInbox.shared.anchor = spot.isEmpty ? nil : NoteAnchor(path: path, spot: .fragment(spot))
            push(listed ?? store.summary(at: path))
        case .download(let path):
            let waiting = IntentInbox.shared.tell("Downloading “\(target)” from iCloud…")
            let url = store.vault.url(for: path)
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            Task { @MainActor in
                for _ in 0..<60 {
                    try? await Task.sleep(for: .milliseconds(500))
                    let status = (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus
                    if FileManager.default.fileExists(atPath: url.path), status == nil || status == .current || status == .downloaded {
                        IntentInbox.shared.forget(waiting)
                        push(store.summary(at: path))
                        return
                    }
                }
                IntentInbox.shared.tell("“\(target)” isn’t on this iPhone yet. Try again in a moment.")
            }
        case .notYet:
            Haptics.notify(.warning)
            IntentInbox.shared.tell(LinkOpening.notYet(target))
        case .create:
            guard let note = store.createLinkedNote(target) else { Haptics.notify(.warning); return }
            Haptics.impact(.light)
            push(note)
        }
    }
}

extension EnvironmentValues {
    @Entry var openNote = OpenNoteAction { _ in }
}

extension VaultStore {
    /// Opens a note listed at the foot of a page, on the line at `offset` in
    /// it when one is given: a daily note shows in Daily at its date.
    func openSource(_ note: NoteSummary, at offset: Int?, push: (NoteSummary) -> Void) {
        IntentInbox.shared.anchor = offset.map { NoteAnchor(path: note.path, spot: .offset($0)) }
        if let day = dailyDate(of: note.path) {
            NotificationCenter.default.post(name: .koreOpenDay, object: day)
            NotificationCenter.default.post(name: .koreLand, object: note.path)
        } else {
            Perf.shared.begin("note_open")
            push(note)
        }
    }

    /// The `.canvas` or `.base` file a link names: by vault path, else by file name.
    func filePath(_ target: String) -> String? {
        if exists(target) { return target }
        let name = (target as NSString).lastPathComponent.lowercased()
        return vault.files().first { ($0.path as NSString).lastPathComponent.lowercased() == name }?.path
    }

    /// The note a link names: before any `#heading` or `^block`, trimmed.
    static func linkTarget(_ link: String) -> String {
        link.split(separator: "#", maxSplits: 1).first.map(String.init)?
            .split(separator: "^", maxSplits: 1).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
    }
}
