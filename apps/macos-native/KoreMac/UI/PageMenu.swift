import AppKit
import SwiftUI

/// The page's ••• in its pane's corner (Mario 2026-12-18, "niente sidebar,
/// solo split"): what the right sidebar used to hold for the page in front.
/// Asking about it and its local graph open in a split beside it; its
/// versions cover it; its actions run here. The foot says who wrote it last,
/// how long it is, what links to it and when it was made.
struct PageMenuButton: View {
    let route: MacRoute
    let pane: MacPane.ID
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var open = false
    @State private var hovering = false

    /// The pages with a ••• of their own: a note, a day, a folder, a live page.
    static func shows(_ route: MacRoute) -> Bool {
        switch route {
        case .note, .today, .day, .folder: true
        case .file(let path): MacSession.current?.store?.pages.entry(path) != nil
        default: false
        }
    }

    var body: some View {
        Button { open.toggle() } label: {
            KoreIcon(name: "MoreHorizontal", size: 14)
                .foregroundStyle(hovering || open ? MacTokens.text : MacTokens.textMuted)
                .frame(width: 28, height: 28)
                .background(Circle().fill(hovering || open ? MacTokens.surfaceHover : .clear).toneFade(hovering))
                .contentShape(Circle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .iconHelp("More")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            Group {
                if case .file(let path) = route {
                    LivePageMenu(path: path, pane: pane) { open = false }
                } else {
                    PageMenu(route: route, pane: pane) { open = false }
                }
            }
            .environment(session)
            .environment(store)
        }
    }
}

private struct PageMenu: View {
    let route: MacRoute
    let pane: MacPane.ID
    let dismiss: () -> Void
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @AppStorage(LineAuthors.showAllKey) private var lineAuthors = false
    @State private var foot: Foot?
    @State private var shareablePath: String?
    /// The note's text, read once as the menu opens.
    @State private var text = ""

    private var path: String? { session.writtenPath(on: route) }

    private var isNote: Bool {
        if case .note = route { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let subject = AskSubject.of(route, store: store) {
                MenuRow(icon: "Sparkles", title: "Ask about this \(subject.noun)", hint: "opens right") {
                    run { subject.ask(in: session, beside: pane) }
                }
            }
            if let path {
                MenuRow(icon: "History", title: "Version history", hint: "⌥⌘H") {
                    run { session.focusPane(pane); session.historyPath = path }
                }
                MenuRow(icon: "Notes", title: "Similar notes", hint: "⌥⌘S") {
                    run { session.focusPane(pane); session.openToTheRight(.similar(path)) }
                }
                if isNote {
                    MenuRow(icon: "Graph", title: "Local graph", hint: "opens right") {
                        run { session.focusPane(pane); session.openToTheRight(.localGraph(path)) }
                    }
                }
                if isNote {
                    gap
                    MenuRow(icon: "Hash", title: "Add tag") {
                        run {
                            let carried = store.noteTags[path] ?? []
                            ChoicePopover.show(prompt: "Add a tag…", empty: "No matching tag.") { query in
                                PickerChoice.tags(query, carried: carried, store: store) { tag in
                                    FileActions.edit(path, store: store, session: session) { NoteText.addingTag($0, tag: tag) ?? $0 }
                                }
                            }
                        }
                    }
                    MenuRow(icon: "Plus", title: "Add a property") {
                        run { session.focusPane(pane); session.addingPropertyOn = path }
                    }
                    let folded = PropertyPanelPrefs.shared.isFolded(path)
                    MenuRow(icon: folded ? "Eye" : "EyeClosed", title: folded ? "Show properties" : "Hide properties") {
                        run { PageFold.perform { PropertyPanelPrefs.shared.toggleFold(path) } }
                    }
                }
                gap
                actions(path)
            }
            if let foot {
                gap
                footer(foot)
            }
        }
        .menuCard(width: 296)
        .task(id: path) {
            guard let path else { return }
            text = session.currentText(of: path) ?? ""
            // Resolve availability once per menu, off the main thread.
            // Keep the credential itself out of view state.
            async let metadata: Void = readFoot(path)
            if !MacSession.isPreviewRun, !NoteText.isPrivate(text) {
                let available = await Task.detached(priority: .utility) { GitHubAuth.saved != nil }.value
                if !Task.isCancelled { shareablePath = available ? path : nil }
            }
            await metadata
        }
    }

    private var gap: some View { Color.clear.frame(height: MacTokens.space2) }

    @ViewBuilder private func actions(_ path: String) -> some View {
        let note = store.note(at: path)
        let pinned = NoteFrontmatter(text).pin.isPinned
        let locked = NoteText.isPrivate(text)
        let gist = NoteGist.record(in: text)
        if let note {
            MenuRow(icon: "Link", title: "Copy link") { run { FileActions.copyDeepLink(note) } }
        }
        if isNote, let note {
            MenuRow(icon: "FolderMove", title: "Move to…") {
                run {
                    // The folders as a native submenu, at the pointer.
                    let menu = NSMenu([MenuAction.moveTo(current: note.folder, store: store) { FileActions.move(note, to: $0, store: store, session: session) }])
                    if let folders = menu.items.first?.submenu { _ = folders.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) }
                }
            }
        }
        MenuRow(icon: "Maximize", title: MacAppearance.focusMode ? "Leave focus mode" : "Focus mode", hint: "⌃⇧⌘F") {
            run {
                UserDefaults.standard.set(!MacAppearance.focusMode, forKey: MacAppearance.focusModeKey)
                NotificationCenter.default.post(name: .koreFocusMode, object: nil)
            }
        }
        if isNote {
            MenuRow(icon: pinned ? "PinOff" : "Pin", title: pinned ? "Un-pin" : "Pin", active: pinned) {
                run { FileActions.edit(path, store: store, session: session) { NoteText.settingFrontmatter($0, key: "pinned", value: pinned ? nil : "true") } }
            }
        }
        MenuRow(icon: "Lock", title: locked ? "Unlock" : "Lock from AI", active: locked) {
            run { FileActions.edit(path, store: store, session: session) { NoteText.settingProperty($0, key: "private", value: locked ? nil : .bool(true)) } }
        }
        .help("Locks this note out of AI. Backup and sync still include it.")
        if !locked, shareablePath == path {
            let sharing = session.sharingNotes.contains(path)
            MenuRow(icon: "Cloud", title: sharing ? "Publishing…" : gist == nil ? "Share with private link" : "Unpublish link", active: gist != nil) {
                share(path, gist)
            }
            .disabled(sharing)
            if let gist {
                MenuRow(icon: "Copy", title: "Copy published URL") { run { Self.copy(gist.url) } }
                // published-url-section.tsx: the gist keeps the text it was
                // published with until it is updated.
                let stale = gist.hash != NoteGist.bodyHash(String(NoteText.splitFrontmatter(text).1))
                MenuRow(icon: "Refresh", title: stale ? "Update gist with latest note" : "Update published gist") {
                    share(path, nil, republish: true)
                }
                .disabled(sharing)
            }
        }
        if let note {
            MenuRow(icon: "Share", title: "Export as HTML") { run { FileActions.exportHTML(note, store: store) } }
        }
        MenuRow(icon: "Bot", title: lineAuthors ? "Hide who wrote each line" : "Show who wrote each line", active: lineAuthors) {
            run { lineAuthors.toggle(); MacAppearance.changed() }
        }
        if isNote, let note {
            MenuRow(icon: "Trash", title: "Move to Trash", destructive: true) {
                run { Task { _ = try? await store.trash(note) } }
            }
        }
    }

    // MARK: Foot

    struct Foot: Equatable {
        var who: String?
        var agent = false
        var when: Date?
        var words = 0
        var linksIn = 0
        var created: Date?
    }

    private func footer(_ foot: Foot) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let who = foot.who, let when = foot.when {
                HStack(spacing: 6) {
                    HistoryAvatar(who: who, agent: foot.agent, size: 16)
                    Text("\(who) edited \(RelativeDay.recency(when))")
                }
            }
            Text(Self.facts(foot))
        }
        .font(MacTokens.font(MacTokens.textXs))
        .foregroundStyle(MacTokens.textMuted)
        .lineLimit(1)
        .padding(.horizontal, MacTokens.space2)
        .padding(.bottom, MacTokens.space1)
    }

    /// "812 words · 3 links in · created Dec 2".
    static func facts(_ foot: Foot) -> String {
        var parts = ["\(foot.words) word\(foot.words == 1 ? "" : "s")", "\(foot.linksIn) link\(foot.linksIn == 1 ? "" : "s") in"]
        if let created = foot.created { parts.append("created " + created.formatted(.dateTime.month(.abbreviated).day().locale(Locale(identifier: "en_US")))) }
        return parts.joined(separator: " · ")
    }

    private func readFoot(_ path: String) async {
        let body = NoteText.splitFrontmatter(text).1
        var next = Foot(words: body.split { $0.isWhitespace || $0.isNewline }.count)
        next.created = try? store.vault.url(for: path).resourceValues(forKeys: [.creationDateKey]).creationDate
        if let note = store.note(at: path) { next.linksIn = await store.linkSources(of: note).count }
        guard !Task.isCancelled else { return }
        foot = next
        if let last = await HistoryItem.lastEdit(path: path, store: store, cloud: session.cloud) {
            guard !Task.isCancelled else { return }
            next.who = last.who
            next.agent = last.agent
            next.when = last.date
            foot = next
        }
    }

    // MARK: Actions

    /// Closes the menu, then acts (a sheet or a menu it opens needs the popover gone).
    private func run(_ action: @escaping () -> Void) {
        dismiss()
        DispatchQueue.main.async(execute: action)
    }

    private static func copy(_ url: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url, forType: .string)
    }

    /// Publishes, republishes (`republish`: the record in the note is PATCHed)
    /// or, given the gist, unpublishes the note.
    private func share(_ path: String, _ gist: NoteGist.Record?, republish: Bool = false) {
        guard session.sharingNotes.insert(path).inserted else { return }
        let title = store.note(at: path)?.displayTitle ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let text = text
        Task {
            defer { session.sharingNotes.remove(path) }
            do {
                // Renewed first when the app token is near expiry (GitHubAuth).
                let token = try await GitHubAuth.shared.token()
                if let gist {
                    try await NoteGist.unpublish(gist, token: token)
                    FileActions.edit(path, store: store, session: session) { NoteGist.setting(nil, in: $0) }
                } else {
                    let published = try await NoteGist.publish(text: text, title: title, token: token)
                    FileActions.edit(path, store: store, session: session) { NoteGist.setting(published.record, in: $0) }
                    if !republish { Self.copy(published.url) }
                }
            } catch {
                FileActions.fail(error, doing: gist == nil ? "publish the note" : "unpublish the link")
            }
        }
    }
}

/// The ••• of a live page: change it by asking, bring back the version
/// before, and at the foot who made it and what it reads.
private struct LivePageMenu: View {
    let path: String
    let pane: MacPane.ID
    let dismiss: () -> Void
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var file: LivePageDocument?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MenuRow(icon: "Sparkles", title: "Ask to change it", hint: "opens right") {
                run { session.ask(about: path, beside: pane) }
            }
            let pin = VaultPin(kind: .page, target: path), pinned = store.isPinned(page: path)
            MenuRow(icon: pinned ? "PinOff" : "Pin", title: pinned ? "Un-pin" : "Pin", active: pinned) { run { store.togglePin(pin) } }
            if let before = file?.before {
                MenuRow(icon: "History", title: "Previous version") { run { LivePageActions.write(before, to: path, store: store) } }
            }
            if case .live(let manifest)? = file?.kind, !manifest.changes.isEmpty {
                let acts = store.letsLivePage(path, manifest) == true
                MenuRow(icon: acts ? "Lock" : "CheckCircle", title: acts ? "Keep it read-only" : "Let it change notes") {
                    run { store.letLivePage(path, manifest, act: !acts) }
                }
            }
            MenuRow(icon: "Trash", title: "Move to Trash", destructive: true) {
                run { LivePageActions.trash(path, store: store, session: session) }
            }
            if case .live(let manifest)? = file?.kind {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(manifest.about(acts: store.letsLivePage(path, manifest) == true), id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
                }
                .font(MacTokens.font(MacTokens.textXs))
                .foregroundStyle(MacTokens.textMuted)
                .padding(.horizontal, MacTokens.space2)
                .padding(.top, MacTokens.space2)
                .padding(.bottom, MacTokens.space1)
            }
        }
        .padding(6)
        .frame(width: 296)
        .task { file = await store.livePage(at: path) }
    }

    private func run(_ action: @escaping () -> Void) {
        dismiss()
        DispatchQueue.main.async(execute: action)
    }
}

/// A row of the ••• menu: its glyph, its words, a muted hint at the end.
private struct MenuRow: View {
    let icon: String
    let title: String
    var hint: String? = nil
    var active = false
    var destructive = false
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                KoreIcon(name: icon, size: 16)
                    .foregroundStyle(destructive ? MacTokens.destructive : active ? MacTokens.accent : MacTokens.textSecondary)
                Text(title)
                    .font(MacTokens.font(MacTokens.textSm))
                    .foregroundStyle(destructive ? MacTokens.destructive : MacTokens.text)
                    .lineLimit(1)
                Spacer(minLength: MacTokens.space2)
                if let hint {
                    Text(hint).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                }
            }
            .padding(.horizontal, MacTokens.space2)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous)
                .fill(hovering && enabled ? MacTokens.surfaceHover : .clear).toneFade(hovering))
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.5)
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
    }
}
