import SwiftUI

/// Activity: what agents did to the vault, and what you did, one row a
/// session, the same as on the Mac (`ActivityModel`). Reached from the Notes
/// home, search and See changes on today's card.
struct ActivityScreen: View {
    @Environment(VaultStore.self) private var store
    @Environment(KoreCloudSync.self) private var cloud
    @Environment(\.openNote) private var openNote

    var body: some View {
        let model = ActivityModel.shared(of: store, cloud: cloud)
        KorePage {
            filters(model)
            if let failure = model.failure, model.isLoaded == false {
                EmptyState(title: "Activity can’t be read now", icon: "CloudOff", message: failure, action: ("Try again", { Task { await model.refresh() } }))
            } else if !model.isLoaded {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
            } else if model.sessions.isEmpty {
                EmptyState(title: "Nothing here yet", icon: "History", message: empty(model))
            } else {
                ForEach(model.days()) { day in
                    KoreSection(label: day.label) {
                        ForEach(day.sessions) { session in row(session, model) }
                    }
                }
                if model.hasMore {
                    KorePill(title: "Show older sessions", busy: model.isLoading) { Task { await model.loadMore() } }
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .koreCollectionTitle("Activity", withBack: true)
        .koreFeedback(.selection, trigger: model.filter)
        .task(id: Reading(filter: model.filter == .owner, revision: store.revision)) {
            // Notes that change one after the other are read once.
            if model.isLoaded { try? await Task.sleep(for: .seconds(1)) }
            guard !Task.isCancelled else { return }
            await model.refresh()
        }
    }

    /// What the list was read for.
    private struct Reading: Equatable {
        let filter: Bool
        let revision: Int
    }

    private func empty(_ model: ActivityModel) -> String {
        model.filter == .owner && !model.listsOwner
            ? "Your own sessions show here once the vault is on Kore Cloud."
            : "The next note \(model.filter == .owner ? "you change" : "an agent changes") shows up here."
    }

    private func filters(_ model: ActivityModel) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: Tokens.space2) {
                chip("Agents", .agents, model)
                ForEach(model.agents, id: \.key) { chip($0.label, .agent($0.key), model, author: $0) }
                chip(ActivityAuthor.owner.label, .owner, model, author: .owner)
            }
            .padding(.horizontal, KoreLayout.margin)
        }
        .scrollIndicators(.never)
        .padding(.horizontal, -KoreLayout.margin)
    }

    private func chip(_ title: String, _ filter: ActivityModel.Filter, _ model: ActivityModel, author: ActivityAuthor? = nil) -> some View {
        Button { model.filter = filter } label: {
            KorePillLabel(title: title, leading: author.map { AnyView(ActivityAuthorMark(author: $0, size: 16)) }, kind: .chip(active: model.filter == filter))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityAddTraits(model.filter == filter ? .isSelected : [])
    }

    private func row(_ session: ActivitySession, _ model: ActivityModel) -> some View {
        let isUndone = model.undone(session) != nil
        return KoreButtonRow(row: KoreRow(
            leading: AnyView(ActivityAuthorTile(author: session.author, size: KoreLayout.glyphSlot, isLive: model.isLive(session))
                .opacity(model.keepsTexts(session) ? 1 : 0.65)),
            title: session.title(name: store.shownTitle), subtitle: model.line(session, in: store), accessory: .chevron,
            tint: isUndone ? Tokens.textMuted : Tokens.text, titleLines: 2
        )) { openNote.route(.activitySession(session.id)) }
        .accessibilityIdentifier("activity-session")
    }
}

extension ActivityModel {
    /// The open vault's log on the iPhone: Kore Cloud's, else the week this
    /// iPhone knows.
    static func shared(of store: VaultStore, cloud: KoreCloudSync) -> ActivityModel {
        shared(of: store, from: DeviceActivity(cloud: cloud.client.map { CloudActivity(cloud: $0) }), place: cloud.access?.url ?? "device", host: Host(store))
    }
}

/// Who a session is by: the agent's logo, or the owner's face.
struct ActivityAuthorMark: View {
    let author: ActivityAuthor
    let size: CGFloat

    var body: some View {
        switch author {
        case .agent(let name): AgentGlyph(agent: name.lowercased(), size: size)
        case .host: AgentGlyph(agent: "kore", size: size)
        case .owner: KoreIcon(name: "User", size: size).accessibilityHidden(true)
        }
    }
}

/// The same on a disc, with a ring that turns while the agent writes.
struct ActivityAuthorTile: View {
    let author: ActivityAuthor
    let size: CGFloat
    var isLive = false

    var body: some View {
        ActivityAuthorMark(author: author, size: size * 0.5)
            .foregroundStyle(Color(token: Tokens.textSecondary))
            .frame(width: size, height: size)
            .background(Color(token: Tokens.surfaceActive), in: Circle())
            .overlay { if isLive { WorkingRing(size: size + 4).foregroundStyle(Color(token: Tokens.accent)) } }
    }
}

/// One session: the words it put in each note and took out, and its Undo.
struct ActivitySessionScreen: View {
    let id: ActivitySession.ID
    @Environment(VaultStore.self) private var store
    @Environment(KoreCloudSync.self) private var cloud
    @Environment(\.openNote) private var openNote
    @Environment(\.tabBarClearance) private var tabBarClearance
    @State private var notes: [SessionNoteDetail]?
    @State private var failure: String?

    private static let linesShown = 60

    var body: some View {
        let model = ActivityModel.shared(of: store, cloud: cloud)
        Group {
            if let session = model.session(id) { page(session, model) } else {
                EmptyState(title: "This session is no longer listed", icon: "History")
            }
        }
        .background(Color(token: Tokens.surfaceApp))
        .koreCollectionTitle("Session", withBack: true)
    }

    private func page(_ session: ActivitySession, _ model: ActivityModel) -> some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 0) {
                Text(session.title(name: store.shownTitle))
                    .font(.kore(.title)).foregroundStyle(Color(token: Tokens.text))
                    .tracking(Tokens.trackingSnug * 28)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: Tokens.space2) {
                    ActivityAuthorMark(author: session.author, size: 16)
                    Text(model.span(session))
                }
                .font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
                .accessibilityElement(children: .combine)
                .padding(.top, Tokens.space2)
                if !model.keepsTexts(session) { quiet(ActivityModel.tooOld) }
                if let failure { quiet(failure) }
                VStack(alignment: .leading, spacing: Tokens.space5) {
                    ForEach(notes ?? []) { note($0, by: session.author) }
                }
                .padding(.top, Tokens.space5)
            }
            .padding(.horizontal, Tokens.space6)
            .padding(.top, Tokens.space4)
            .padding(.bottom, KoreTabBar.clearance)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { foot(session, model) }
        .task(id: Reading(writes: session.writes.count, isUndone: model.undone(session) != nil, revision: store.revision)) { await read(session, model) }
    }

    /// What the words shown were read for.
    private struct Reading: Equatable {
        let writes: Int
        let isUndone: Bool
        let revision: Int
    }

    private func read(_ session: ActivitySession, _ model: ActivityModel) async {
        do {
            let read = try await model.detail(session)
            guard !Task.isCancelled else { return }
            failure = nil
            withAnimation(notes == nil ? nil : .koreSnappy) { notes = read }
        } catch is CancellationError {
        } catch {
            if notes == nil { failure = "The words of this session can’t be read now: \(error.localizedDescription)" }
        }
    }

    private func quiet(_ text: String) -> some View {
        Text(text).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, Tokens.space4)
    }

    private func note(_ detail: SessionNoteDetail, by author: ActivityAuthor) -> some View {
        let opened = store.note(at: detail.note.path) ?? store.note(at: detail.note.pathBefore)
        return VStack(alignment: .leading, spacing: 0) {
            Button { if let opened { openNote(opened) } } label: {
                HStack(spacing: Tokens.space2) {
                    KoreIcon(name: detail.note.kind == .added ? "NotePlus" : "Note", size: 18).foregroundStyle(Color(token: Tokens.textSecondary))
                    Text(store.shownTitle(detail.note.path)).font(.kore(.row, .medium)).foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: Tokens.space2)
                    Text(detail.words).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary)).layoutPriority(1)
                }
                .frame(minHeight: KoreLayout.target)
                .contentShape(Rectangle())
            }
            .buttonStyle(KorePressStyle())
            .disabled(opened == nil)
            .accessibilityHint(opened == nil ? "" : "Opens the note")
            ForEach(detail.lines.prefix(Self.linesShown)) { ActivityLineView(line: $0, author: author).transition(.opacity) }
            if detail.lines.count > Self.linesShown {
                Text("and \(detail.lines.count - Self.linesShown) more lines").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                    .padding(.leading, KoreLayout.glyphSlot).padding(.top, Tokens.space1)
            }
        }
    }

    /// What Undo leaves alone, and Undo or Put back, clear of the tab bar.
    @ViewBuilder private func foot(_ session: ActivitySession, _ model: ActivityModel) -> some View {
        let isUndone = model.undone(session) != nil
        if model.keepsTexts(session) {
            HStack(spacing: Tokens.space3) {
                Text(model.footer(session) ?? (session.author == .owner ? "" : "What you wrote stays."))
                    .font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("activity-foot")
                if isUndone {
                    KorePill(title: "Put back", kind: .soft, busy: model.isUndoing) { Task { say(await model.putBack(session)) } }
                } else if !model.isLive(session) {
                    KorePill(title: "Undo session", icon: "Undo", kind: .primary, busy: model.isUndoing) { Task { await undo(session, model) } }
                }
            }
            .padding(.leading, Tokens.space4)
            .padding(.trailing, Tokens.space2)
            .padding(.vertical, Tokens.space2)
            .frame(minHeight: 60)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous))
            .padding(.horizontal, Tokens.space4)
            .padding(.bottom, Tokens.space3 + tabBarClearance)
        }
    }

    private func undo(_ session: ActivitySession, _ model: ActivityModel) async {
        do {
            say(try await model.undo(session))
        } catch {
            Haptics.notify(.error)
            IntentInbox.shared.notice = "The session can’t be undone now: \(error.localizedDescription)"
        }
    }

    /// `words` are about notes that were left as they are.
    private func say(_ words: String?) {
        Haptics.notify(words == nil ? .success : .warning)
        if let words { IntentInbox.shared.notice = words }
    }
}

/// A line a session wrote or took out.
private struct ActivityLineView: View {
    let line: SessionLine
    let author: ActivityAuthor

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
            mark.frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(line.text)
                    .font(.kore(.control))
                    .strikethrough(line.kind == .removed)
                    .foregroundStyle(Color(token: line.kind == .removed ? Tokens.textMuted : Tokens.text))
                if line.kind == .yours {
                    Text(line.whose(author)).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var mark: some View {
        switch line.kind {
        case .added:
            Text("+").font(.kore(.control, .medium)).foregroundStyle(Color(token: author == .owner ? Tokens.textMuted : Tokens.success)).accessibilityLabel("added")
        case .removed:
            Text("−").font(.kore(.control, .medium)).foregroundStyle(Color(token: Tokens.textMuted)).accessibilityLabel("removed")
        case .yours:
            KoreIcon(name: "User", size: 16).foregroundStyle(Color(token: Tokens.text)).accessibilityHidden(true)
        case .back:
            Color.clear.frame(height: 1).accessibilityLabel("back")
        }
    }
}
