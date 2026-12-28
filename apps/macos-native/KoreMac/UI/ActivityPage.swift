import SwiftUI

/// Activity: what agents did to the vault, and what you did, one row a
/// session beside the open one's words, the same as on the iPhone
/// (`ActivityModel`). ↑ and ↓ walk the sessions, U takes one back.
struct ActivityPage: View {
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @Environment(\.pageVisibility) private var visibility
    /// Nil until it is known where the log is kept.
    @State private var model: ActivityModel?
    @State private var selected: ActivitySession.ID?
    /// What the last Undo or Put back left as it was, and whose it was.
    @State private var said: (session: ActivitySession.ID, words: String)?
    @FocusState private var hasKeys: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle("Activity")
                .padding(.leading, NotesTable.inset)
                .frame(height: MacTokens.pageBar)
            if let model, model.isLoaded || model.failure != nil {
                filters(model)
                content(model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: Reading(front: visibility.front, isOwner: model?.filter == .owner, revision: store.revision)) { await read() }
    }

    /// What the list was read for.
    private struct Reading: Equatable {
        let front: Bool
        let isOwner: Bool
        let revision: Int
    }

    private func read() async {
        guard visibility.front else { return }
        // Notes that change one after the other are read once.
        if model?.isLoaded == true { try? await Task.sleep(for: .seconds(1)) }
        guard !Task.isCancelled else { return }
        let model = await ActivityModel.shared(of: store, session: session)
        guard !Task.isCancelled else { return }
        self.model = model
        await model.refresh()
    }

    private var working: Set<String> { Set(session.agents.picture.filter(\.isWorking).map(\.agent)) }

    private func filters(_ model: ActivityModel) -> some View {
        ChipFlow {
            chip("Agents", .agents, model)
            ForEach(model.agents, id: \.key) { chip($0.label, .agent($0.key), model, author: $0) }
            chip(ActivityAuthor.owner.label, .owner, model, author: .owner)
        }
        .padding(.leading, NotesTable.inset)
        .padding(.trailing, MacTokens.space6)
        .padding(.bottom, MacTokens.space4)
    }

    private func chip(_ title: String, _ filter: ActivityModel.Filter, _ model: ActivityModel, author: ActivityAuthor? = nil) -> some View {
        let isOn = model.filter == filter
        return Button { model.filter = filter; selected = nil } label: {
            HStack(spacing: 6) {
                if let author { ActivityAuthorMark(author: author, size: 13) }
                Text(title).font(MacTokens.font(MacTokens.textXs, .medium))
            }
            .foregroundStyle(isOn ? MacTokens.text : MacTokens.textSecondary)
            .padding(.horizontal, 10)
            .frame(height: MacTokens.rowSingle)
            .background(Capsule().fill(isOn ? MacTokens.surfaceActive : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    @ViewBuilder private func content(_ model: ActivityModel) -> some View {
        let days = model.days(working: working), rows = days.flatMap(\.sessions)
        if let first = rows.first {
            let shown = rows.first { $0.id == selected } ?? first
            GeometryReader { geo in
                // Narrow (a split pane or a small window): the list, and a
                // picked session in its place with a way back.
                let narrow = geo.size.width < 700
                HStack(alignment: .top, spacing: MacTokens.space6) {
                    if !narrow || selected == nil {
                        list(days, narrow ? nil : shown.id, model)
                            .frame(width: narrow ? nil : min(326, max(240, geo.size.width * 0.32)))
                            .frame(maxWidth: narrow ? 520 : nil, alignment: .leading)
                    }
                    if !narrow || selected != nil {
                        ActivitySessionDetail(session: shown, model: model, working: working, said: said.flatMap { $0.session == shown.id ? $0.words : nil },
                                              undo: { undo(shown, model) }, putBack: { putBack(shown, model) }, back: narrow ? { selected = nil } : nil)
                            .id(shown.id)
                    }
                }
                .onKeyPress(.downArrow) { narrow ? .ignored : step(1, from: shown, in: rows) }
                .onKeyPress(.upArrow) { narrow ? .ignored : step(-1, from: shown, in: rows) }
                .onKeyPress("u") {
                    guard !narrow || selected != nil, model.canUndo(shown, working: working) else { return .ignored }
                    undo(shown, model)
                    return .handled
                }
                .contentShape(Rectangle())
                .focusable()
                .focused($hasKeys)
                .focusEffectDisabled()
            }
            .padding(.leading, NotesTable.inset - MacTokens.space3)
            .padding(.trailing, MacTokens.space6)
            .onAppear { hasKeys = visibility.front }
        } else if let failure = model.failure {
            EmptyState(icon: "CloudOff", title: "Activity can’t be read now", detail: failure, action: ("Try again", { Task { await model.refresh() } }))
        } else if model.filter == .owner && !model.listsOwner {
            EmptyState(icon: "History", title: "Turn on backup to see your own sessions",
                       detail: "They are read from the vault’s backup history, or from Kore Cloud.",
                       action: ("Open backup settings", { session.openSettings(.sync) }))
        } else {
            EmptyState(icon: "History", title: "Nothing here yet", detail: "The next note \(model.filter == .owner ? "you change" : "an agent changes") shows up here.")
        }
    }

    private func list(_ days: [ActivityModel.Day], _ lit: ActivitySession.ID?, _ model: ActivityModel) -> some View {
        ScrollViewReader { scroll in
            PageScroll {
                VStack(alignment: .leading, spacing: MacTokens.space5) {
                    ForEach(days) { day in
                        VStack(alignment: .leading, spacing: MacTokens.space1) {
                            Text(day.label).font(MacTokens.row).foregroundStyle(MacTokens.textSecondary)
                                .padding(.horizontal, MacTokens.space3)
                                .accessibilityAddTraits(.isHeader)
                            VStack(spacing: 2) {
                                ForEach(day.sessions) { row in
                                    SessionRow(session: row, model: model, working: working, lit: row.id == lit) { selected = row.id; hasKeys = true }
                                        .id(row.id)
                                }
                            }
                        }
                    }
                    if model.hasMore {
                        SettingsButton(title: "Show older sessions", kind: .soft, working: model.isLoading) { Task { await model.loadMore() } }
                            .padding(.horizontal, MacTokens.space3)
                    }
                }
                .padding(.bottom, MacTokens.space8)
            }
            .scrollIndicators(.never)
            .onChange(of: selected) { _, id in if let id { scroll.scrollTo(id) } }
        }
    }

    private func step(_ by: Int, from shown: ActivitySession, in rows: [ActivitySession]) -> KeyPress.Result {
        guard let at = rows.firstIndex(where: { $0.id == shown.id }), rows.indices.contains(at + by) else { return .handled }
        selected = rows[at + by].id
        return .handled
    }

    private func undo(_ session: ActivitySession, _ model: ActivityModel) {
        said = nil
        Task {
            do {
                said = try await model.undo(session).map { (session.id, $0) }
            } catch {
                said = (session.id, "The session can’t be undone now: \(error.localizedDescription)")
            }
        }
    }

    private func putBack(_ session: ActivitySession, _ model: ActivityModel) {
        said = nil
        Task { said = await model.putBack(session).map { (session.id, $0) } }
    }

    private struct SessionRow: View {
        let session: ActivitySession
        let model: ActivityModel
        let working: Set<String>
        let lit: Bool
        let action: () -> Void
        @Environment(VaultStore.self) private var store
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                HStack(alignment: .top, spacing: MacTokens.space3) {
                    ActivityAuthorTile(author: session.author, size: 28, isLive: model.isLive(session, working: working))
                        .opacity(model.keepsTexts(session) ? 1 : 0.65)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.title(name: store.shownTitle)).font(MacTokens.row)
                            .foregroundStyle(model.undone(session) == nil ? MacTokens.text : MacTokens.textMuted)
                            .lineLimit(2).multilineTextAlignment(.leading)
                        Text(model.line(session, working: working, in: store)).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, MacTokens.space3)
                .padding(.vertical, MacTokens.space2)
                .frame(minHeight: 52)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
                    .fill(lit ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .onPointer { hovering = $0 }
            .accessibilityIdentifier("activity.session")
            .accessibilityAddTraits(lit ? .isSelected : [])
        }
    }
}

extension ActivityModel {
    /// The open vault's log on the Mac: its Git history, else Kore Cloud's,
    /// else the week this Mac knows.
    static func shared(of store: VaultStore, session: MacSession) async -> ActivityModel {
        let root = store.vault.root
        let history = await Task.detached(priority: .userInitiated) { GitActivity(root: root) }.value
        let host = Host(store) { [weak session] left in
            await session?.apply(store.gone(among: left))
        }
        if let history { return shared(of: store, from: history, place: "git", host: host) }
        let cloud = session.cloud
        return shared(of: store, from: DeviceActivity(cloud: cloud?.client.map { CloudActivity(cloud: $0) }), place: cloud?.access?.url ?? "device", host: host)
    }
}

/// Who a session is by: the agent's logo, or the owner's face.
private struct ActivityAuthorMark: View {
    let author: ActivityAuthor
    let size: CGFloat

    var body: some View {
        switch author {
        case .agent(let name): AgentSymbol(agent: name, size: size).accessibilityHidden(true)
        case .host: AgentSymbol(agent: "kore", size: size).accessibilityHidden(true)
        case .owner: KoreIcon(name: "User", size: size).accessibilityHidden(true)
        }
    }
}

/// The same on a disc, with the arc that turns while the agent writes.
private struct ActivityAuthorTile: View {
    let author: ActivityAuthor
    let size: CGFloat
    var isLive = false

    var body: some View {
        switch author {
        case .agent(let name): AgentAvatar(agent: name, size: size, working: isLive)
        case .host: AgentAvatar(agent: "kore", size: size)
        case .owner:
            ActivityAuthorMark(author: author, size: size * 0.5).foregroundStyle(MacTokens.textSecondary)
                .frame(width: size, height: size)
                .background(Circle().fill(MacTokens.surfaceApp).strokeBorder(MacTokens.border))
        }
    }
}

/// One session: the words it put in each note and took out, and its Undo.
private struct ActivitySessionDetail: View {
    let session: ActivitySession
    let model: ActivityModel
    let working: Set<String>
    /// What its Undo or Put back left as it was.
    let said: String?
    let undo: () -> Void
    let putBack: () -> Void
    /// Back to the list, where there is no room for both.
    let back: (() -> Void)?
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var app
    @State private var notes: [SessionNoteDetail]?
    @State private var failure: String?

    private static let linesShown = 60

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            bar
            PageScroll {
                VStack(alignment: .leading, spacing: 0) {
                    Text(session.title(name: store.shownTitle)).font(MacTokens.font(MacTokens.textXl, .semibold)).foregroundStyle(MacTokens.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if let said {
                        quiet(said).accessibilityIdentifier("activity.undo.left")
                    }
                    if let failure { quiet(failure) }
                    if !model.keepsTexts(session) { quiet(ActivityModel.tooOld) }
                    VStack(alignment: .leading, spacing: MacTokens.space4) {
                        ForEach(notes ?? []) { note($0) }
                    }
                    .padding(.top, MacTokens.space4)
                }
                .padding(.bottom, MacTokens.space8)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
        }
        .padding(.leading, MacTokens.space4)
        .task(id: Reading(writes: session.writes.count, isUndone: model.undone(session) != nil, revision: store.revision)) { await read() }
    }

    /// What the words shown were read for.
    private struct Reading: Equatable {
        let writes: Int
        let isUndone: Bool
        let revision: Int
    }

    private func read() async {
        do {
            let read = try await model.detail(session)
            guard !Task.isCancelled else { return }
            failure = nil
            withAnimation(notes == nil ? nil : MacTokens.snappy) { notes = read }
        } catch is CancellationError {
        } catch {
            if notes == nil { failure = "The words of this session can’t be read now: \(error.localizedDescription)" }
        }
    }

    /// Who and when, then what there is to say about Undo, and Undo.
    private var bar: some View {
        HStack(spacing: MacTokens.space2) {
            if let back {
                Button(action: back) {
                    KoreIcon(name: "ChevronLeft", size: 14, spoken: "Back to the sessions").foregroundStyle(MacTokens.textSecondary)
                        .frame(width: MacTokens.rowSingle, height: MacTokens.rowSingle)
                        .contentShape(Circle())
                }
                .buttonStyle(.korePlain)
            }
            ActivityAuthorTile(author: session.author, size: 20, isLive: model.isLive(session, working: working))
            Text(model.span(session, working: working)).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
            Spacer(minLength: MacTokens.space3)
            if let words = model.footer(session, working: working) {
                Text(words).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
                    .accessibilityIdentifier("activity.foot")
            }
            if model.undone(session) != nil {
                SettingsButton(title: "Put back", kind: .soft, working: model.isUndoing, action: putBack)
            } else if model.isUndoing || model.canUndo(session, working: working) {
                SettingsButton(title: "Undo session", icon: "Undo", kind: .primary, working: model.isUndoing, keys: "U", action: undo)
            }
        }
        .frame(minHeight: MacTokens.rowSingle)
    }

    private func quiet(_ text: String) -> some View {
        Text(text).font(MacTokens.row).foregroundStyle(MacTokens.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, MacTokens.space3)
    }

    private func note(_ detail: SessionNoteDetail) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            NoteLine(detail: detail, name: store.shownTitle(detail.note.path)) { open(detail.note) }
                .disabled(!Vault.present(store.vault.url(for: detail.note.path)))
            ForEach(detail.lines.prefix(Self.linesShown)) { ActivityLineView(line: $0, author: session.author).transition(.opacity) }
            if detail.lines.count > Self.linesShown {
                Text("and \(detail.lines.count - Self.linesShown) more lines").font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
                    .padding(.leading, MacTokens.space6).padding(.top, MacTokens.space1)
            }
        }
    }

    /// The note's history at this session, where Git has it.
    private func open(_ note: SessionNote) {
        if case .git = note.writes[0].texts { app.showHistory(of: note.path, at: note.writes[0].moment) } else { app.go(app.notePage(at: note.path)) }
    }

    private struct NoteLine: View {
        let detail: SessionNoteDetail
        let name: String
        let action: () -> Void
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: MacTokens.space2) {
                    KoreIcon(name: detail.note.kind == .added ? "NotePlus" : "Note", size: 14).foregroundStyle(MacTokens.textSecondary)
                    Text(name).font(MacTokens.headline).foregroundStyle(MacTokens.text).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: MacTokens.space2)
                    Text(detail.words).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).fixedSize()
                }
                .padding(.horizontal, MacTokens.space2)
                .frame(height: 32)
                .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).fill(hovering && isEnabled ? MacTokens.surfaceHover : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .onPointer { hovering = $0 }
            .padding(.horizontal, -MacTokens.space2)
        }
    }
}

/// A line a session wrote or took out.
private struct ActivityLineView: View {
    let line: SessionLine
    let author: ActivityAuthor

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
            mark.frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(line.text).font(MacTokens.font(MacTokens.textSm))
                    .strikethrough(line.kind == .removed)
                    .foregroundStyle(line.kind == .removed ? MacTokens.textMuted : MacTokens.text)
                    .textSelection(.enabled)
                if line.kind == .yours { Text(line.whose(author)).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var mark: some View {
        switch line.kind {
        case .added:
            Text("+").font(MacTokens.font(MacTokens.textSm)).foregroundStyle(author == .owner ? MacTokens.textMuted : MacTokens.success).accessibilityLabel("added")
        case .removed:
            Text("−").font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textMuted).accessibilityLabel("removed")
        case .yours:
            KoreIcon(name: "User", size: 14).foregroundStyle(MacTokens.text).accessibilityHidden(true)
        case .back:
            Color.clear.frame(height: 1).accessibilityLabel("back")
        }
    }
}
