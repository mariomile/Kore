import AppKit
import SwiftUI

/// The page's ••• in its pane's corner (Mario 2026-12-18, "niente sidebar,
/// solo split"): what the right sidebar used to hold for the page in front.
/// Asking about it and its local graph open in a split beside it; its
/// versions cover it; its actions run here. Under them, the agents that
/// worked on it this week; the foot says who wrote it last, how long it is,
/// what links to it and when it was made.
struct PageMenuButton: View {
    let route: MacRoute
    let pane: MacPane.ID
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var open = false
    @State private var hovering = false

    /// The pages with a ••• of their own: a note, a day, a folder, a board, a live page.
    static func shows(_ route: MacRoute) -> Bool {
        switch route {
        case .note, .today, .day, .folder, .canvas: true
        case .file(let path): MacSession.current?.store?.pages.entry(path) != nil
        default: false
        }
    }

    var body: some View {
        Group {
            // A board's is the menu its card has.
            if case .canvas(let path) = route {
                Menu { MenuItems(items: MenuAction.canvas(path, isOpen: true, store: store, session: session)) } label: { dots }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
            } else {
                card
            }
        }
        .onPointer { hovering = $0 }
        .iconHelp("More")
        .accessibilityIdentifier("page.more")
    }

    private var dots: some View {
        KoreIcon(name: "MoreHorizontal", size: 14)
            .foregroundStyle(hovering || open ? MacTokens.text : MacTokens.textMuted)
            .frame(width: 28, height: 28)
            .background(Circle().fill(hovering || open ? MacTokens.surfaceHover : .clear).toneFade(hovering))
            .contentShape(Circle())
    }

    private var card: some View {
        Button { open.toggle() } label: { dots }
            .buttonStyle(.korePlain)
            .background { if let page = session.livePages[pane] { MenuAnchor(spot: page.corner).id(ObjectIdentifier(page)) } }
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
    /// The note's text, read as the menu opens and after a change made in it.
    @State private var text = ""
    /// The link was just copied.
    @State private var copied = false
    /// The work on the private link is taking it away, not updating it.
    @State private var removing = false

    private var path: String? { session.writtenPath(on: route) }

    /// The page whose agents show: the note, or the folder.
    private var agentsPage: PageAgents.Page? {
        if case .folder(let folder) = route { return .folder(folder) }
        return path.map(PageAgents.Page.note)
    }

    private var isNote: Bool {
        if case .note = route { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isNote, let path, let note = store.note(at: path) {
                tiles(note)
                gap
            }
            if let subject = AskSubject.of(route, store: store) {
                MenuRow(icon: "Sparkles", title: "Ask about this \(subject.noun)", hint: "opens right") {
                    run { subject.ask(in: session, beside: pane) }
                }
            }
            if let path {
                around(path)
                gap
                if isNote {
                    fields(path)
                    gap
                }
                reading
                gap
                sharing(path)
                if isNote, let note = store.note(at: path) {
                    gap
                    MenuRow(icon: "Trash", title: "Move to Trash", destructive: true) {
                        run { FileActions.trash([note], store: store, session: session) }
                    }
                }
            }
            if let agentsPage { PageAgents(page: agentsPage) }
            if let foot {
                gap
                footer(foot)
            }
        }
        .menuCard(width: 280)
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

    /// What a note's menu is opened for most, at its top.
    private func tiles(_ note: NoteSummary) -> some View {
        let pinned = NoteFrontmatter(text).pin.isPinned
        return HStack(spacing: MacTokens.space1) {
            MenuTile(icon: pinned ? "PinOff" : "Pin", title: pinned ? "Unpin" : "Pin", active: pinned) {
                FileActions.togglePin(note.path, store: store, session: session)
                text = session.currentText(of: note.path) ?? text
            }
            MenuTile(icon: "FolderMove", title: "Move to") {
                run {
                    // The folders as a native submenu, at the pointer.
                    let menu = NSMenu([MenuAction.moveTo(current: note.folder, store: store) { FileActions.move(note, to: $0, store: store, session: session) }])
                    if let folders = menu.items.first?.submenu { _ = folders.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) }
                }
            }
            MenuTile(icon: copied ? "Check" : "Link", title: copied ? "Copied" : "Copy link") {
                FileActions.copyLink(note)
                copied = true
            }
            .task(id: copied) {
                guard copied, (try? await Task.sleep(for: .seconds(1.2))) != nil else { return }
                copied = false
            }
        }
    }

    /// The pages about this one.
    @ViewBuilder private func around(_ path: String) -> some View {
        MenuRow(icon: "Notes", title: "Similar notes", hint: "⌥⌘S") {
            run { session.tabs.front.focus(pane); session.openToTheRight(.similar(path)) }
        }
        if isNote {
            MenuRow(icon: "Graph", title: "Graph", hint: "opens right") {
                run { session.tabs.front.focus(pane); session.openToTheRight(.localGraph(path)) }
            }
        }
        MenuRow(icon: "History", title: "Version history", hint: "⌥⌘H") {
            run { session.tabs.front.focus(pane); session.historyPath = path }
        }
        // A note's is the tile above.
        if !isNote {
            let pinned = NoteFrontmatter(text).pin.isPinned
            MenuRow(icon: pinned ? "PinOff" : "Pin", title: pinned ? "Unpin" : "Pin", active: pinned) {
                run { FileActions.togglePin(path, store: store, session: session) }
            }
        }
    }

    @ViewBuilder private func fields(_ path: String) -> some View {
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
        MenuRow(icon: "Plus", title: "Add property") {
            run { session.tabs.front.focus(pane); session.addingPropertyOn = path }
        }
        let folded = PropertyPanelPrefs.shared.isFolded(path)
        MenuRow(icon: folded ? "Eye" : "EyeClosed", title: folded ? "Show properties" : "Hide properties") {
            run { PageFold.perform { PropertyPanelPrefs.shared.toggleFold(path) } }
        }
    }

    /// How the page is shown, wherever one goes next.
    @ViewBuilder private var reading: some View {
        MenuRow(icon: "Maximize", title: MacAppearance.focusMode ? "Leave focus mode" : "Focus mode", hint: "⌃⇧⌘F") {
            run {
                UserDefaults.standard.set(!MacAppearance.focusMode, forKey: MacAppearance.focusModeKey)
                NotificationCenter.default.post(name: .koreFocusMode, object: nil)
            }
        }
        MenuRow(icon: "Bot", title: lineAuthors ? "Hide who wrote each line" : "Show who wrote each line", active: lineAuthors) {
            run { lineAuthors.toggle(); MacAppearance.changed() }
        }
    }

    /// Who can read it, and what leaves with it.
    @ViewBuilder private func sharing(_ path: String) -> some View {
        let locked = NoteText.isPrivate(text)
        MenuRow(icon: "Lock", title: locked ? "Unlock" : "Lock from AI", active: locked) {
            run { FileActions.edit(path, store: store, session: session) { NoteText.settingProperty($0, key: "private", value: locked ? nil : .bool(true)) } }
        }
        .help("Locks this note out of AI. Backup and sync still include it.")
        if !locked, shareablePath == path { privateLink(path) }
        if let note = store.note(at: path) {
            // A note's own is the tile above.
            if !isNote { MenuRow(icon: "Link", title: "Copy link") { run { FileActions.copyLink(note) } } }
            MenuRow(icon: "Link", title: "Copy app link") { run { FileActions.copyAppLink(note) } }
            MenuRow(icon: "Note", title: "Export as HTML…") { run { FileActions.exportHTML(note, store: store) } }
        }
    }

    /// The note as a secret gist. It keeps the text it was shared with until it is updated.
    @ViewBuilder private func privateLink(_ path: String) -> some View {
        let sharing = session.sharingNotes.contains(path)
        if let gist = NoteGist.record(in: text) {
            MenuRow(icon: "Globe", title: "Copy private link") { run { FileActions.copy(gist.url) } }
            MenuRow(icon: "Refresh", title: sharing && !removing ? "Updating…" : "Update private link") {
                removing = false
                share(path, nil, republish: true)
            }
                .disabled(sharing)
            MenuRow(icon: "CloudOff", title: sharing && removing ? "Removing…" : "Remove private link") {
                removing = true
                share(path, gist)
            }
                .disabled(sharing)
        } else {
            MenuRow(icon: "Globe", title: sharing ? "Sharing…" : "Share with private link") { share(path, nil) }
                .disabled(sharing)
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
            if let created = foot.created { Text("Created \(created.formatted(.dateTime.month(.abbreviated).day().locale(Locale(identifier: "en_US"))))") }
        }
        .font(MacTokens.meta)
        .foregroundStyle(MacTokens.textSecondary)
        .lineLimit(1)
        .padding(.horizontal, MacTokens.space2)
        .padding(.bottom, MacTokens.space1)
    }

    /// "812 words, 3 notes link here".
    static func facts(_ foot: Foot) -> String {
        let links = switch foot.linksIn {
        case 0: "no note links here"
        case 1: "1 note links here"
        default: "\(foot.linksIn) notes link here"
        }
        return "\(foot.words) word\(foot.words == 1 ? "" : "s"), \(links)"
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
                    if !republish { FileActions.copy(published.url) }
                }
                self.text = session.currentText(of: path) ?? self.text
            } catch {
                FileActions.fail(error, doing: gist == nil ? "share the note" : "remove the private link")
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
    @State private var shareRow = MenuAnchor.Spot()
    /// The menu of what it can be sent as is open beside this one.
    @State private var isSharing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let page = store.pages.pinned(path)
            MenuRow(icon: "Pencil", title: "Rename…") { run { LivePageActions.rename(page, store: store, session: session) } }
            MenuRow(icon: "Sparkles", title: "Ask to change it", hint: "opens right") {
                run { session.ask(about: path, beside: pane) }
            }
            let pin = VaultPin(kind: .page, target: path), pinned = store.isPinned(page: path)
            MenuRow(icon: pinned ? "PinOff" : "Pin", title: pinned ? "Unpin" : "Pin", active: pinned) { run { store.togglePin(pin) } }
            if let page = session.livePages[pane], let sharing = page.seat?.sharing, sharing != .no {
                MenuRow(icon: "Share", title: "Share", hint: "PDF, web, image", isOpen: isSharing, off: sharing.refusal()?.hint) {
                    isSharing = true
                    let menu = OpenLivePage.menu(sharing) { format in run { page.share(format, in: session) } }
                    shareRow.popBeside(menu) { isSharing = false }
                }
                .background(MenuAnchor(spot: shareRow))
            }
            if let file, file.before != nil {
                MenuRow(icon: "History", title: "Previous version") { run { LivePageActions.bringBack(file, store: store) } }
            }
            if case .live(let manifest)? = file?.kind, !manifest.changes.isEmpty {
                let acts = store.letsLivePage(path, manifest) == true
                MenuRow(icon: acts ? "Lock" : "CheckCircle", title: acts ? "Keep it read-only" : "Let it change notes") {
                    run { store.letLivePage(path, manifest, act: !acts) }
                }
            }
            Color.clear.frame(height: MacTokens.space2)
            MenuRow(icon: "Trash", title: "Move to Trash", destructive: true) {
                run { FileActions.trashFile(page.path, named: page.name, store: store, session: session) }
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
        .menuCard(width: 296)
        .task { file = await store.livePage(at: path) }
    }

    private func run(_ action: @escaping () -> Void) {
        dismiss()
        DispatchQueue.main.async(execute: action)
    }
}

/// A row of the ••• menu: its glyph, its words, a muted hint at the end.
struct MenuRow: View {
    let icon: String
    let title: String
    var hint: String? = nil
    var active = false
    var destructive = false
    /// A menu of its own stands open beside it.
    var isOpen = false
    /// Why it can't be picked now, in the hint's place.
    var off: String? = nil
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                KoreIcon(name: icon, size: 16)
                    .foregroundStyle(off != nil ? MacTokens.textMuted : destructive ? MacTokens.destructive : active ? MacTokens.accent : MacTokens.textSecondary)
                Text(title)
                    .font(MacTokens.row)
                    .foregroundStyle(off != nil ? MacTokens.textMuted : destructive ? MacTokens.destructive : MacTokens.text)
                    .lineLimit(1)
                Spacer(minLength: MacTokens.space2)
                if let hint = off ?? hint {
                    Text(hint).font(MacTokens.meta).foregroundStyle(off != nil ? MacTokens.textSecondary : MacTokens.textMuted)
                }
            }
            .padding(.horizontal, MacTokens.space2)
            .frame(height: MacTokens.rowSingle)
            .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous)
                .fill(isOpen || (hovering && enabled && off == nil) ? MacTokens.surfaceHover : .clear).toneFade(hovering))
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.5)
        }
        .buttonStyle(.korePlain)
        .disabled(off != nil)
        .rowFocusRing()
        .onPointer { hovering = $0 }
    }
}

/// One of the actions at the menu's top: its glyph over its words.
private struct MenuTile: View {
    let icon: String
    let title: String
    var active = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: MacTokens.space1) {
                KoreIcon(name: icon, size: 16).foregroundStyle(active ? MacTokens.accent : MacTokens.textSecondary)
                Text(title).font(MacTokens.secondary).foregroundStyle(MacTokens.text).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous)
                .fill(hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover).toneFade(hovering))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
    }
}
