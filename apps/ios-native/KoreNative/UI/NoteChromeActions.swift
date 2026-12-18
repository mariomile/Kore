import SwiftUI
import UniformTypeIdentifiers

/// The sheets the note page opens over itself: properties, icon, cover. The
/// header and the note menu ask for them through the page's model.
struct NoteChromeSheets: ViewModifier {
    let model: NoteChromeModel
    let note: NoteSummary
    @State private var sheet: ChromeSheet?

    func body(content: Content) -> some View {
        content
            .onAppear { model.present = { sheet = $0 } }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case let .properties(focus): PropertiesSheet(model: model, focus: focus)
                case .addProperty:
                    AddPropertySheet(model: model) { key in
                        // The new field's editor, once this sheet is down.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.sheet = .properties(key) }
                    }
                case .outline: OutlineSheet(model: model)
                case .icon: NoteAppearanceSheet(part: .icon, model: model)
                case .cover: NoteAppearanceSheet(part: .cover, model: model)
                case .types: TypePickerSheet(model: model)
                }
            }
    }
}

/// Icon, cover and privacy, in the note menu as Kore's note actions
/// (mobile/note-actions-menu.tsx). A daily or weekly note is named by its
/// date and has no icon or cover.
enum NoteChromeMenuItems {
    struct Appearance: View {
        let model: NoteChromeModel
        let periodic: Bool

        var body: some View {
            if !periodic {
                let appearance = model.appearance
                Button { model.present(.icon) } label: {
                    Label(appearance.icon == nil ? "Add icon" : "Change icon", image: "Sparkles")
                }
                Button { model.present(.cover) } label: {
                    Label(appearance.cover == nil ? "Add cover" : "Change cover", image: "Image")
                }
            }
        }
    }

    struct Lock: View {
        let model: NoteChromeModel

        var body: some View {
            Button {
                Haptics.impact(.light)
                model.togglePrivate()
            } label: {
                Label(model.isPrivate ? "Unlock note" : "Lock note", image: "Lock")
            }
        }
    }

    /// "Share with private link" (Tauri's note-gist-action.tsx), and once the
    /// note has its link, the "Published URL" section's actions with it. Only
    /// offered with GitHub connected, and never on a locked note; a link
    /// published before either stays there to open and copy, as on Tauri.
    struct PrivateLink: View {
        let model: NoteChromeModel
        let signedIn: Bool
        @Environment(\.openURL) private var openURL

        var body: some View {
            let text = model.currentText
            let allowed = signedIn && !NoteText.isPrivate(text)
            if let gist = NoteGist.record(in: text) {
                let stale = gist.hash != NoteGist.bodyHash(String(NoteText.splitFrontmatter(text).1))
                Menu {
                    if let url = URL(string: gist.url), url.scheme == "https" || url.scheme == "http" {
                        Button { openURL(url) } label: { Label(gist.url, image: "ExternalLink") }
                    }
                    Button {
                        UIPasteboard.general.string = gist.url
                        Haptics.selection()
                        IntentInbox.shared.notice = "Published URL copied"
                    } label: { Label("Copy published URL", image: "Copy") }
                    if allowed {
                        Button { Task { await model.publishLink() } } label: {
                            Label(stale ? "Update gist with latest note" : "Update published gist", image: "Refresh")
                        }
                        .disabled(model.linkBusy != nil)
                        Button { Task { await model.unpublishLink() } } label: {
                            Label("Unpublish link", image: "CloudOff")
                        }
                        .disabled(model.linkBusy != nil)
                    }
                } label: { Label(model.linkBusy ?? "Published URL", image: "Globe") }
            } else if allowed {
                Button { Task { await model.publishLink() } } label: {
                    Label(model.linkBusy ?? "Share with private link", image: "Cloud")
                }
                .disabled(model.linkBusy != nil)
            }
        }
    }

    /// "Export as HTML" (Tauri's note-export.tsx): the note as one page, in
    /// the app's theme, its pictures inside it, handed to the share sheet.
    struct ExportHTML: View {
        let model: NoteChromeModel
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            let name = model.exportName
            ShareLink(item: NoteHTML(model: model, dark: scheme == .dark), subject: Text(name), preview: SharePreview(name)) {
                Label("Export as HTML", image: "Note")
            }
        }
    }

    /// "Show who wrote each line" (Tauri's `editorLineAuthors`), for every
    /// note at once. Only offered with Kore Cloud, which knows the writers.
    struct LineAuthors: View {
        @AppStorage(EditorPrefs.lineAuthorsKey) private var on = false

        var body: some View {
            Button {
                Haptics.selection()
                on.toggle()
            } label: {
                Label(on ? "Hide who wrote each line" : "Show who wrote each line", image: "Bot")
            }
        }
    }
}

/// Reads who wrote a note's lines from Kore Cloud while "Show who wrote each
/// line" is on: when the page opens, and again when the file changes from
/// outside the editor. What is typed here has no agent, so it needs no asking.
struct LineAuthorsLoader: ViewModifier {
    let path: String
    let chrome: NoteChromeModel
    @Environment(VaultStore.self) private var store
    @Environment(KoreCloudSync.self) private var cloud: KoreCloudSync?
    @AppStorage(EditorPrefs.lineAuthorsKey) private var on = false
    @State private var wasOn: Bool?
    @State private var changes = 0

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .koreNoteChangedOnDisk)) { note in
                if on, note.object as? String == path { changes += 1 }
            }
            .task(id: "\(path)|\(on)|\(changes)") { await load() }
    }

    private func load() async {
        let justAsked = wasOn == false && on
        wasOn = on
        guard on else { chrome.lineAgents = nil; return }
        let vault = store.vault, path = path
        if VersionsDemo.on {
            let current = (try? vault.read(path)) ?? ""
            chrome.lineAgents = LineAgents(history: VersionsDemo.history(current: current), agreed: (5, current))
            return
        }
        guard let access = cloud?.access else { chrome.lineAgents = nil; return }
        do {
            let history = try await CloudClient(access: access).history(path: path)
            let found = await Task.detached(priority: .userInitiated) {
                let agreed = CloudSyncState(for: access, vault: vault.root).synced(path)
                return LineAgents(history: history, agreed: agreed.map { ($0.version, $0.source) })
            }.value
            if !Task.isCancelled { chrome.lineAgents = found }
        } catch {
            // Said to who just asked for it, not on every note opened offline.
            if justAsked, !Task.isCancelled { Operations.shared.fail("Showing who wrote each line", error.localizedDescription) }
        }
    }
}

/// The note as an HTML file, written only once the share sheet asks for it.
struct NoteHTML: Transferable {
    let model: NoteChromeModel
    let dark: Bool

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .html) { page in
            SentTransferredFile(try await page.model.writeHTML(dark: page.dark))
        }
    }
}

extension NoteChromeModel {
    @MainActor
    var exportName: String { store?.note(at: path)?.displayTitle ?? title }

    /// Writes the page to a temporary file named after the note, its text as
    /// the editor holds it now.
    @MainActor
    func writeHTML(dark: Bool) async throws -> URL {
        guard let vault else { throw CocoaError(.fileNoSuchFile) }
        let body = String(NoteText.splitFrontmatter(currentText).1)
        let name = exportName, folder = (path as NSString).deletingLastPathComponent
        let palette = Palette.palette(UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        return try await Task.detached(priority: .userInitiated) {
            let images = EditorImages(vault: vault, folder: folder)
            let page = RichText.page(body, title: name, palette: palette) { source in
                // A picture on the web stays a link to it, as on any page.
                if EditorImages.isWeb(source) { return source }
                guard let file = images.fileURL(source), let kind = UTType(filenameExtension: file.pathExtension), kind.conforms(to: .image),
                      let mime = kind.preferredMIMEType, let data = try? Data(contentsOf: file) else { return nil }
                return "data:\(mime);base64," + data.base64EncodedString()
            }
            let home = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            let file = home.appendingPathComponent(RichText.pageFileName(name))
            try Data(page.utf8).write(to: file, options: .atomic)
            return file
        }.value
    }
}

/// The note's private link: a secret GitHub gist (NoteGist), recorded in the
/// note's `gist` property through the editor, so merge and sync treat it as
/// any other edit. Undo leaves it alone: it can't bring a gist back, or delete one.
extension NoteChromeModel {
    /// An older version's text, with the link the note has now: the version's
    /// own may be deleted since, and the live one must stay in reach.
    @MainActor
    func restoreVersion(_ source: String) {
        edit { now in NoteGist.setting(NoteGist.record(in: now), in: source) }
    }

    /// The open editor's text as it would be saved, unsaved typing included;
    /// nil when no editor shows the note.
    @MainActor
    var liveText: String? {
        var text: String?
        edit { text = $0; return nil }
        guard let text else { return nil }
        return NoteEditor.Coordinator.unseeded(text)
    }

    /// The note's text for a menu: the editor's, else the file's.
    @MainActor
    var currentText: String {
        liveText ?? (try? vault?.read(path)) ?? ""
    }

    private enum Kept { case kept, gone, unsaved }

    /// Writes the link's record (nil removes it) into the note that was at
    /// `path`: in the open editor's text as it is now, or in the file when
    /// the page closed meanwhile, wherever the note has been moved since.
    @MainActor
    private func keep(_ record: NoteGist.Record?, at path: String, since: Int) async -> Kept {
        var taken = false
        // The same page may show another file by now (a new daily notes folder).
        if path == self.path {
            settle { now in
                taken = true
                return NoteGist.setting(record, in: now)
            }
        }
        if taken { return .kept }
        // The closed page's last words first, then any rename under way.
        await written()
        let home = await store?.whereabouts(of: path, since: since) ?? path
        guard let vault else { return .unsaved }
        guard !home.hasPrefix(".trash/"), Vault.present(vault.url(for: home)) else { return .gone }
        do {
            try vault.rewrite(home) { NoteGist.setting(record, in: $0) }
        } catch {
            return .unsaved
        }
        // The lists, and an editor opened on it again, take it in.
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: home)
        return .kept
    }

    /// Publishes the note, or updates the gist it already has, then copies its
    /// link. `token` is the app's GitHub sign-in.
    @MainActor
    func publishLink(token: () async throws -> String? = { try await GitHubAuth.shared.token() }) async {
        guard linkBusy == nil else { return }
        linkBusy = "Publishing…"
        defer { linkBusy = nil }
        do {
            guard let text = liveText else { throw NoteGist.Failure.failed("Open the note and try again.") }
            guard !NoteText.isPrivate(text) else { throw NoteGist.Failure.privateNote }
            let before = NoteGist.record(in: text)
            let path = self.path, since = store?.fileMoves.count ?? 0
            let key = try await token()
            let published = try await NoteGist.publish(text: text, title: store?.note(at: path)?.displayTitle ?? title, token: key)
            switch await keep(published.record, at: path, since: since) {
            case .kept:
                UIPasteboard.general.string = published.url
            case .unsaved:
                UIPasteboard.general.string = published.url
                throw NoteGist.Failure.failed("The link is live and copied, but the note couldn\u{2019}t save it.")
            case .gone:
                guard published.record.id != before?.id else {
                    throw NoteGist.Failure.failed("The note was deleted before its link was updated.")
                }
                // A gist no note knows of could never be unpublished from here.
                do {
                    try await NoteGist.unpublish(published.record, token: key)
                } catch {
                    UIPasteboard.general.string = published.url
                    throw NoteGist.Failure.failed("The note is gone but its gist is still online. Its link is copied: delete it on GitHub.")
                }
                throw NoteGist.Failure.failed("The note was deleted, so its link was too.")
            }
            Haptics.notify(.success)
            IntentInbox.shared.notice = "Gist link copied"
        } catch {
            Operations.shared.fail("Publishing gist", error.localizedDescription)
        }
    }

    /// Deletes the gist, then its record: a refused delete keeps the link.
    @MainActor
    func unpublishLink(token: () async throws -> String? = { try await GitHubAuth.shared.token() }) async {
        guard linkBusy == nil, let text = liveText, let record = NoteGist.record(in: text) else { return }
        linkBusy = "Unpublishing…"
        defer { linkBusy = nil }
        let path = self.path, since = store?.fileMoves.count ?? 0
        do {
            try await NoteGist.unpublish(record, token: try await token())
            if await keep(nil, at: path, since: since) == .unsaved {
                throw NoteGist.Failure.failed("The link is deleted, but the note couldn\u{2019}t save that.")
            }
            Haptics.notify(.success)
        } catch {
            Operations.shared.fail("Unpublishing gist", error.localizedDescription)
        }
    }
}
