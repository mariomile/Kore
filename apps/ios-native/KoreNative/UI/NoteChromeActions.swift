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
                case .cover: NoteCoverSheet(model: model)
                case .types: TypePickerSheet(model: model)
                }
            }
    }
}

/// Cover and privacy, in the note menu as Kore's note actions
/// (mobile/note-actions-menu.tsx). A daily or weekly note is named by its
/// date and has no cover. An icon a note already has shows and can be taken
/// off; Kore no longer offers one (Mario, 2026-12-18).
enum NoteChromeMenuItems {
    struct Appearance: View {
        let model: NoteChromeModel
        let periodic: Bool

        var body: some View {
            if !periodic {
                let appearance = model.appearance
                if appearance.icon != nil {
                    Button {
                        Haptics.impact(.light)
                        model.set("icon", nil)
                    } label: { Label("Remove icon", image: "Close") }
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
            let allowed = signedIn && !model.link.isPrivate
            if let gist = model.link.gist {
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
                            Label(model.link.stale ? "Update gist with latest note" : "Update published gist", image: "Refresh")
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
/// line" is on: when the page opens, and again when the editor takes in
/// another writer's text. What is typed here has no agent, so it needs no asking.
struct LineAuthorsLoader: ViewModifier {
    let path: String
    let chrome: NoteChromeModel
    @Environment(VaultStore.self) private var store
    @Environment(KoreCloudSync.self) private var cloud: KoreCloudSync?
    @AppStorage(EditorPrefs.lineAuthorsKey) private var on = false
    @State private var wasOn: Bool?

    func body(content: Content) -> some View {
        content
            .task(id: "\(path)|\(on)|\(on ? chrome.outsideChanges : 0)") { await load() }
    }

    private func load() async {
        let justAsked = wasOn == false && on
        wasOn = on
        guard on else { chrome.lineAgents = nil; return }
        if VersionsDemo.on {
            let current = (try? store.vault.read(path)) ?? ""
            chrome.lineAgents = LineAgents(history: VersionsDemo.history(current: current), agreed: (5, current))
            return
        }
        guard let cloud, let client = cloud.client else { chrome.lineAgents = nil; return }
        do {
            let history = try await client.history(path: path)
            let agreed = await cloud.agreed(on: path)
            let found = await Task.detached(priority: .userInitiated) { LineAgents(history: history, agreed: agreed) }.value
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
                return images.fileURL(source).flatMap(EditorImages.dataURI)
            }
            // Earlier pages, perhaps of a locked note, go: all but the last
            // hour's, which a share sheet may still be copying.
            let files = FileManager.default
            let exports = files.temporaryDirectory.appendingPathComponent("export", isDirectory: true)
            for old in (try? files.contentsOfDirectory(at: exports, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
                let made = (try? old.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
                if made.timeIntervalSinceNow < -3600 { try? files.removeItem(at: old) }
            }
            let home = exports.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try files.createDirectory(at: home, withIntermediateDirectories: true)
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

    /// Whether the note that was at `path` is locked now: in the open editor,
    /// or in its file once the closed page's last words are in it.
    @MainActor
    private func isLocked(at path: String, since: Int) async -> Bool {
        if path == self.path, let liveText { return NoteText.isPrivate(liveText) }
        await written()
        let home = await store?.whereabouts(of: path, since: since) ?? path
        return (try? vault?.read(home)).map(NoteText.isPrivate) ?? false
    }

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
        let path = self.path, since = store?.fileMoves.count ?? 0
        store?.beginLinkWork("Publishing…", on: path)
        defer { store?.endLinkWork(on: path, since: since) }
        do {
            // Before the text is read: a sign-in to renew takes a while, and
            // a note locked meanwhile must not go out.
            let key = try await token()
            guard let text = liveText else { throw NoteGist.Failure.failed("Open the note and try again.") }
            guard !NoteText.isPrivate(text) else { throw NoteGist.Failure.privateNote }
            let before = NoteGist.record(in: text)
            let published = try await NoteGist.publish(text: text, title: store?.note(at: path)?.displayTitle ?? title, token: key)
            let isNew = published.record.id != before?.id
            if isNew, await isLocked(at: path, since: since) {
                try await takeBack(published.record, key: key, because: "locked")
            }
            switch await keep(published.record, at: path, since: since) {
            case .kept:
                UIPasteboard.general.string = published.url
            case .unsaved:
                UIPasteboard.general.string = published.url
                throw NoteGist.Failure.failed("The link is live and copied, but the note couldn\u{2019}t save it.")
            case .gone:
                guard isNew else { throw NoteGist.Failure.failed("The note was deleted before its link was updated.") }
                // A gist no note knows of could never be unpublished from here.
                try await takeBack(published.record, key: key, because: "deleted")
            }
            Haptics.notify(.success)
            IntentInbox.shared.notice = "Gist link copied"
        } catch {
            Operations.shared.fail("Publishing gist", error.localizedDescription)
        }
    }

    /// Deletes a gist just made for a note that was `because` (deleted,
    /// locked) meanwhile, and says so; it always throws.
    @MainActor
    private func takeBack(_ record: NoteGist.Record, key: String?, because reason: String) async throws {
        do {
            try await NoteGist.unpublish(record, token: key)
        } catch {
            UIPasteboard.general.string = record.url
            throw NoteGist.Failure.failed("The note was \(reason) but its gist is still online. Its link is copied: delete it on GitHub.")
        }
        throw NoteGist.Failure.failed("The note was \(reason), so its link was deleted.")
    }

    /// Deletes the gist, then its record: a refused delete keeps the link.
    @MainActor
    func unpublishLink(token: () async throws -> String? = { try await GitHubAuth.shared.token() }) async {
        guard linkBusy == nil, let text = liveText, let record = NoteGist.record(in: text) else { return }
        let path = self.path, since = store?.fileMoves.count ?? 0
        store?.beginLinkWork("Unpublishing…", on: path)
        defer { store?.endLinkWork(on: path, since: since) }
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
