import SwiftUI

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
}

/// The note's private link: a secret GitHub gist (NoteGist), recorded in the
/// note's `gist` property through the editor, so undo, merge and sync treat
/// it as any other edit.
extension NoteChromeModel {
    /// The open editor's text as it would be saved, unsaved typing included;
    /// nil when no editor shows the note.
    var liveText: String? {
        var text: String?
        edit { text = $0; return nil }
        return text.map(NoteEditor.Coordinator.unseeded)
    }

    /// The note's text for a menu: the editor's, else the file's.
    var currentText: String {
        liveText ?? (try? vault?.read(path)) ?? ""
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
            let key = try await token()
            let published = try await NoteGist.publish(text: text, title: store?.note(at: path)?.displayTitle ?? title, token: key)
            // The text may have changed since: the record goes into what the
            // editor holds now.
            var recorded = false
            edit { now in
                recorded = true
                return NoteGist.setting(published.record, in: now)
            }
            if !recorded, published.record.id != before?.id {
                // The page went away meanwhile. A gist no note knows of could
                // never be unpublished from here, so it goes too (note-gist.ts).
                try? await NoteGist.unpublish(published.record, token: key)
                throw NoteGist.Failure.failed("The note was closed before its link was saved. Open it and try again.")
            }
            UIPasteboard.general.string = published.url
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
        do {
            try await NoteGist.unpublish(record, token: try await token())
            edit { NoteGist.setting(nil, in: $0) }
            Haptics.notify(.success)
        } catch {
            Operations.shared.fail("Unpublishing gist", error.localizedDescription)
        }
    }
}
