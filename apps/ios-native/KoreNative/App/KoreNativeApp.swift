import SwiftUI

@main
struct KoreNativeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    /// Which vault is open (switching, first run, iCloud). Its store and
    /// Kore Cloud sync are replaced when another vault opens.
    @State private var session = VaultSession()
    /// A `korenative://pair?…` link that opened the app.
    @State private var pairLink: PairLink?
    /// What the old iPhone app left for this one, on offer until it is in.
    @State private var oldKore: TauriMove?
    /// The Notes tab: its notes, and its pages (All notes, a folder, a type).
    @State private var allPath = NavigationPath()
    /// Heterogeneous: Settings pushes onto Daily beside its notes.
    @State private var dailyPath = NavigationPath()
    @State private var tasksPath = NavigationPath()
    @State private var reportedLaunch = false
    /// Timings sheet, for the bench harness: `korenative://perf`.
    @State private var showPerf = false
    /// After an update: "Kore updated to X" with its headline change.
    @State private var announcement: WhatsNew.Announcement?
    /// What's new, opened from that toast (`since`: the version before the update).
    @State private var whatsNewSince: WhatsNew.Since?
    @State private var showCapture = false
    @State private var fillingSourceNotes = false
    /// Asked for again while one pass ran: a share may have landed since it looked.
    @State private var fillSourceNotesAgain = false
    @State private var showChat = false
    /// The sync pill's tap: Settings, on Sync.
    @State private var showSyncSettings = false
    /// Global search, opened by pulling down from the top of a root screen.
    @State private var showSearch = false
    /// What a `kore://search?q=` link opens the search with.
    @State private var searchSeed = ""
    /// A chat picked from the Chat button's long-press menu.
    @State private var chatToOpen: UUID?
    @State private var chatAskAbout: String?
    @State private var chatDraft: String?
    @State private var recentChats: [(id: UUID, title: String)] = []
    /// The capture sheet's Task with nothing typed: a new task once it closes.
    @State private var newTaskAsked = false
    /// A task captured with text: its edit sheet opens once the capture sheet is gone.
    @State private var capturedTask: TaskItem?
    @State private var dayJump: DayJump?
    @State private var tab = AppTab.daily
    /// The tabs not on screen are built once the notes are loaded, so the
    /// first frame draws only the one you see.
    @State private var otherTabsBuilt = false
    /// The vault whose launch passes ran: the foreground runs them again only after that.
    @State private var launchedGeneration: Int?
    /// Bumped by New, Daily: brings the Daily tab back to today.
    @State private var toToday = 0
    /// The calendar day the app was last in front on (wake to today).
    @State private var lastSeenDay = Calendar.current.startOfDay(for: .now)
    @State private var inbox = IntentInbox.shared
    @State private var keyboard = KeyboardWatch()
    /// The tab bar slides away while you scroll down a page.
    @State private var bar = BarVisibility.shared
    @State private var blocks = BlockSelectionModel.shared
    /// Settings, Appearance: the theme's scheme and the rebuild that repaints the pages.
    @State private var appearance = AppearanceSignal.shared

    @Environment(\.scenePhase) private var scenePhase

    private var store: VaultStore { session.store }
    /// Kore Cloud sync, idle until this iPhone is connected.
    private var cloud: KoreCloudSync { session.cloud }
    private var github: GitHubSync { session.github }

    /// The page fades into the app surface under the bar.
    private var barFade: some View {
        LinearGradient(stops: [.init(color: Color(token: Tokens.surfaceApp).opacity(0), location: 0),
                               .init(color: Color(token: Tokens.surfaceApp).opacity(0.9), location: 0.5),
                               .init(color: Color(token: Tokens.surfaceApp), location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .frame(height: KoreTabBar.clearance + Tokens.space6)
            .ignoresSafeArea(edges: .bottom)
            .opacity(bar.hidden ? 0 : 1)
            .allowsHitTesting(false)
    }

    init() {
        SpeedRecorder.shared.launched()
        if PerfBench.on { Perf.shared.record("launch_main", ms: Perf.msSinceProcessStart()) }
        BackgroundSync.register()
        VaultChangeSignal.observe(Self.applyOutsideChanges)
        TaskReminders.install()
        ScrollProbe.startSyncNotices()
        MainThreadWatch.shared.install()
        SystemReports.shared.start()
        MotionProbe.start()
        PerfBench.stamp("init_done")
    }

    struct PairLink: Identifiable { let url: String; var id: String { url } }

    /// An intent wrote notes, maybe in the widget's process: tell the open
    /// editor and the lists, as for a write made here.
    static func applyOutsideChanges() {
        for path in VaultChangeSignal.drain() {
            NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
        }
        TodayWidgetSync.refresh(Vault.resolve())
    }

    var body: some Scene {
        WindowGroup {
            // The chat grows out of the Chat button and shrinks back into it.
            NamespaceReader { chatZoom in
                routed(pages(chatZoom: chatZoom)
                    // A voice memo in progress: a pill above the tab bar.
                    .overlay(alignment: .bottom) {
                        if !keyboard.visible, !blocks.active {
                            VStack(spacing: Tokens.space2) {
                                OperationsPills()
                                FirstReadPill(progress: store.firstReadShown)
                                AudioMemoPill()
                            }
                            .padding(.bottom, (bar.hidden ? 0 : KoreTabBar.clearance) + Tokens.space2)
                        }
                    }
                    // A held tab's recents, over everything (TabHold).
                    .overlay { TabHoldOverlay() }
                    .overlay { PulledSearchField() }
                    .modifier(BlockActionSheets())
                    .id(appearance.revision)
                    // Another vault: every screen and sheet is rebuilt on it.
                    .id(session.generation)
                    .animation(.koreSnappy, value: keyboard.visible)
                    .onAppear { PerfBench.stamp("root_appear"); PerfBench.launchMark("launch_first_frame") }
                    // Under the keyboard too: while it slides away nothing behind
                    // the pages may show through.
                    .background(Color(token: Tokens.surfaceApp).ignoresSafeArea())
                    .background(WindowBackground(revision: appearance.revision))
                    .preferredColorScheme(appearance.scheme)
                    .sheet(isPresented: $showPerf) {
                        NavigationStack { PerfSheet(count: store.notes.count) }
                            .presentationDetents([.medium, .large])
                    }
                    .sheet(isPresented: $showCapture, onDismiss: {
                        // Asked once the capture sheet is gone: a sheet never
                        // opens over one still closing.
                        if newTaskAsked { newTaskAsked = false; inbox.newTask = true }
                        if let task = capturedTask { capturedTask = nil; inbox.editTask = task }
                    }) {
                        CaptureSheet(daily: {
                            tab = .daily
                            dailyPath = NavigationPath()
                            toToday += 1
                        }, tasks: {
                            tab = .tasks
                            tasksPath = NavigationPath()
                            newTaskAsked = true
                        }, note: openNewNote, open: openNote(at:), created: { task in
                            tab = .tasks
                            tasksPath = NavigationPath()
                            capturedTask = task
                        })
                    }
                    .fullScreenCover(isPresented: $showChat, onDismiss: loadRecentChats) {
                        ChatScreen(openNote: { path in
                            showChat = false
                            openNote(at: path)
                        }, conversation: $chatToOpen, askAbout: $chatAskAbout, draftRequest: $chatDraft)
                        .environment(store)
                        .environment(cloud)
                        .environment(github)
                        .navigationTransition(.zoom(sourceID: KoreTabBar.chatSource, in: chatZoom))
                    }
                    .sheet(isPresented: $showSyncSettings) { SettingsSheet(start: .sync) }
                    // After an update: a toast, and What's new from its button.
                    .overlay(alignment: .bottom) {
                        if let announcement, session.phase == .ready {
                            UpdateToast(announcement: announcement) {
                                withAnimation(.koreSnappy) { self.announcement = nil }
                                whatsNewSince = WhatsNew.Since(version: announcement.since)
                            }
                            .environment(\.tabBarClearance, KoreTabBar.clearance)
                            .task {
                                try? await Task.sleep(for: .seconds(12))
                                withAnimation(.koreSnappy) { self.announcement = nil }
                            }
                        }
                    }
                    .animation(.koreSnappy, value: announcement)
                    // A link that can't open yet says why (Tauri #968).
                    .overlay(alignment: .bottom) {
                        if let notice = inbox.notice {
                            GlassToast(text: notice, icon: "Info")
                                .environment(\.tabBarClearance, keyboard.visible ? 0 : KoreTabBar.clearance)
                                .id(notice)
                                .task(id: notice) {
                                    try? await Task.sleep(for: .seconds(4))
                                    if inbox.notice == notice { withAnimation(.koreSnappy) { inbox.notice = nil } }
                                }
                        }
                    }
                    .animation(.koreSnappy, value: inbox.notice)
                    .sheet(item: $whatsNewSince) { since in WhatsNewView(since: since.version) }
                    .fullScreenCover(isPresented: $showSearch, onDismiss: {
                        // Cancelled, or taken down by another sheet: the field goes back.
                        PullSearch.shared.putBack(.koreSnappy.reduced(UIAccessibility.isReduceMotionEnabled))
                    }) {
                        GlobalSearchSheet(seed: $searchSeed, open: { openNote(at: $0.path) }, closed: { coverSearch(false) })
                        .environment(store)
                    }
                    .sheet(item: $pairLink) { link in
                        NavigationStack { SyncPage(link: link.url) }
                            .environment(\.closeSettings, { pairLink = nil })
                    }
                    .sheet(item: $oldKore, onDismiss: loadRecentChats) { move in
                        TauriMoveSheet(move: move).environment(session)
                    }
                    .task {
                        TauriHandoff.tidy()
                        offerOldKore()
                    }
                    .tint(Color(token: Tokens.accent))
                    .environment(store)
                    .environment(cloud)
                    .environment(session)
                    .environment(github)
                    // First run, a wait for iCloud, or an iCloud that is gone.
                    .overlay {
                        if session.phase != .ready { VaultGate().environment(session) }
                    }
                    .animation(.koreSmooth, value: session.phase)
                    .task(id: session.generation) {
                        guard session.phase == .ready else { return }
                        // Sync starts on the list the vault closed with: a pull
                        // never waits for the check of every file behind it.
                        let store = store
                        await store.showStored()
                        async let checked: Void = store.load()
                        if !store.loaded { await checked }
                        guard !Task.isCancelled else { return }
                        otherTabsBuilt = true
                        launchedGeneration = session.generation
                        store.onLocalChange = { [cloud, github] paths in cloud.localChanged(paths); github.localChanged() }
                        store.onFileMove = { PendingSourceNotes.shared?.moved($0, to: $1) }
                        cloud.resume()
                        session.icloud?.start()
                        startAgentFeed()
                        ConnectorSync.shared.attach(store)
                        github.resume()
                        loadRecentChats()
                        // Harness: `-KoreStartURL korenative://…` opens a screen at
                        // launch, as `simctl openurl` would, without the system's
                        // "Open in Kore Native?" alert that stays over every later shot.
                        if let start = UserDefaults.standard.string(forKey: "KoreStartURL"), let url = URL(string: start) { open(url) }
                        indexMeanings()
                        if !reportedLaunch {
                            reportedLaunch = true
                            // The list is on screen on the next runloop turn.
                            DispatchQueue.main.async {
                                // Woken in the background: nobody waited for it.
                                guard UIApplication.shared.applicationState != .background else { return }
                                Perf.shared.record("launch_to_list", ms: Perf.msSinceProcessStart())
                                print(String(format: "[kore-native] footprint_mb %.1f", Perf.footprintMB()))
                            }
                        }
                        guard announcement == nil, let found = WhatsNew.announce() else { return }
                        UnreadUpdate.shared.mark(since: found.since)
                        try? await Task.sleep(for: .seconds(1))
                        withAnimation(.koreSnappy) { announcement = found }
                    }
                )
            }

            // Pings miss a suspended app: catch up on what the widget did.
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Self.applyOutsideChanges(); wakeToToday() }
                if phase == .background {
                    lastSeenDay = Calendar.current.startOfDay(for: .now)
                    Perf.shared.dropRunning()
                    SpeedRecorder.shared.flush()
                }
                guard launchedGeneration == session.generation else { return }
                if phase == .active { startAgentFeed() } else { AgentActivityFeed.shared.stop() }
                if phase == .active {
                    cloud.resume()
                    github.resume()
                    session.sceneActive()
                    indexMeanings()
                    ConnectorSync.shared.pass()
                    // Memos recorded offline, or by the Mac, finish on the next foreground.
                    Task { await AudioMemos.shared.reconcile(vault: store.vault, asked: false) }
                    fillSourceNotes()
                    if store.loaded { publishShareTargets() }
                } else if phase == .background {
                    publishShareTargets()
                    TodayWidgetSync.refresh(store.vault)
                    cloud.suspend()
                    github.suspend()
                    session.sceneBackground()
                }
            }
            // Another vault opened: back to Daily, nothing of the old one left open.
            .onChange(of: session.generation) { old, _ in
                guard old > 0 else { return }
                tab = .daily
                allPath = NavigationPath()
                dailyPath = NavigationPath()
                tasksPath = NavigationPath()
            }
            // A new screen or tab always starts with the bar in place.
            .onChange(of: tab) { bar.show() }
            .onChange(of: allPath.count) { bar.show() }
            .onChange(of: dailyPath.count) { bar.show() }
            .onChange(of: tasksPath.count) { bar.show() }
            .task { while await NetworkReturn.wait() { fillSourceNotes() } }
            .onChange(of: store.loaded) { _, loaded in
                guard loaded else { return }
                fillSourceNotes()
                publishShareTargets()
                if inbox.newNote { openNewNote() }
                if inbox.captureTask || inbox.record { showCapture = true }
                if let target = inbox.openPath { inbox.openPath = nil; openNote(at: target) }
            }
        }
    }

    /// Kore's layout: three stacks kept alive under one floating bar,
    /// so each tab keeps its place, as in the Kore iPhone app.
    /// The size class lives in a view's environment, never the App's.
    private func pages(chatZoom: Namespace.ID) -> some View {
        WidthClassReader { widthClass in
            if widthClass == .regular {
                // iPad: the same bar as a rail down the left, always
                // there, beside the pages rather than over them.
                HStack(spacing: 0) {
                    tabBar(vertical: true, chatZoom: chatZoom)
                    // The rail stays: selected blocks get their bar
                    // under the page, no wider than an iPhone's.
                    stacks
                        .safeAreaBar(edge: .bottom, spacing: 0) {
                            if blocks.active {
                                BlockActionBar()
                                    .frame(maxWidth: 480)
                                    .transition(.move(edge: .bottom).combined(with: .opacity))
                            }
                        }
                }
            } else {
                // A bar, not an inset: the pages run on under it
                // behind the system's soft scroll edge, so the last
                // lines read through it and nothing jumps when it
                // slides away while you scroll down.
                stacks
                    .environment(\.tabBarClearance, keyboard.visible ? 0 : KoreTabBar.clearance)
                    .safeAreaBar(edge: .bottom, spacing: 0) {
                        // Selected blocks: their action bar takes the tab bar's place.
                        if blocks.active {
                            BlockActionBar()
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        } else if !keyboard.visible, !FocusMode.shared.active {
                            tabBar(vertical: false, chatZoom: chatZoom)
                                .offset(y: bar.hidden ? KoreTabBar.clearance + Tokens.space6 : 0)
                                .opacity(bar.hidden ? 0 : 1)
                                .allowsHitTesting(!bar.hidden)
                                // The page fades into the app surface
                                // under the bar (the editor is UIKit
                                // and gets no scroll edge effect), so
                                // a line never reads through the glass.
                                .background(alignment: .bottom) { barFade }
                        }
                    }
            }
        }
    }

    /// Where links, Shortcuts, widgets and other screens' asks land. Apart from
    /// `body`, whose one expression was past what the compiler can type-check.
    /// The keyboard's room is set here, around the pills over the tab bar too.
    private func routed(_ content: some View) -> some View {
        content
            .keyboardRoom(keyboard)
            .onOpenURL(perform: open)
            // The bench's links, where a simulator asks before opening one.
            .onAppear { PerfBench.watchLinks(open) }
            // Handoff from the Mac: the note it had open, by vault path.
            .onContinueUserActivity(NoteHandoff.type) { activity in
                guard let path = activity.userInfo?["path"] as? String else { return }
                if store.loaded { openNote(at: path) } else { inbox.openPath = path }
            }
            // Open Note: Siri, a Shortcut, or a Kore note tapped in Spotlight.
            .onChange(of: inbox.openPath) { _, target in
                guard let target, store.loaded else { return }
                inbox.openPath = nil
                openNote(at: target)
            }
            // The Add to Today control, or the widget's +: the sheet reads
            // and clears the flag when it opens. With no vault open yet it
            // waits for the list to load (below): a memo needs a vault.
            .onChange(of: inbox.captureTask) { _, pending in
                if pending, session.phase == .ready { showCapture = true }
            }
            // Record: Siri, the widget, the quick action or `korenative://record`.
            .onChange(of: inbox.record) { _, pending in
                if pending, session.phase == .ready { showCapture = true }
            }
            .onChange(of: inbox.search) { _, words in
                guard words != nil else { return }
                tab = .all
                allPath = NavigationPath()
            }
            // A date link or chip tapped in a note: that day in Daily.
            .onChange(of: inbox.day) { _, day in
                guard let day else { return }
                inbox.day = nil
                tab = .daily
                dailyPath = NavigationPath()
                dayJump = DayJump(day: day)
            }
            // A #tag tapped in a note, as Tauri's use-tag-navigation.
            .onChange(of: inbox.tag) { _, tag in
                guard tag != nil else { return }
                tab = .all
                allPath = NavigationPath()
            }
            // A "New Note" Shortcut opened the app: land on a fresh note.
            .onChange(of: inbox.newNote) { _, pending in
                guard pending, store.loaded else { return }
                openNewNote()
            }
            .onReceive(NotificationCenter.default.publisher(for: .koreNoteChangedOnDisk)) { note in
                // Sync already put its batch in the list (notesChangedOnDisk).
                if let path = note.object as? String, note.userInfo?["listed"] == nil { store.noteChangedOnDisk(path) }
            }
            // A backlink from a daily note, a day of a weekly note: Daily at that date.
            // About this note's "Ask about this note": Chat, focused on it.
            .onReceive(NotificationCenter.default.publisher(for: .koreAskAboutNote)) { note in
                guard let path = note.object as? String else { return }
                chatToOpen = nil
                chatAskAbout = path
                chatDraft = nil
                showChat = true
            }
            // A type's "Suggest with AI": a new chat with the request drafted.
            .onReceive(NotificationCenter.default.publisher(for: .koreDraftInChat)) { note in
                guard let request = note.object as? String else { return }
                chatToOpen = nil
                chatAskAbout = nil
                chatDraft = request
                showChat = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .koreOpenDay)) { note in
                guard let day = note.object as? Date else { return }
                tab = .daily
                dailyPath = NavigationPath()
                dayJump = DayJump(day: day)
            }
            // A tag chip: All notes, filtered by it.
            .onReceive(NotificationCenter.default.publisher(for: .koreOpenTag)) { note in
                guard let tag = note.object as? String else { return }
                tab = .all
                allPath = NavigationPath([NoteListScreen.Place(tags: [tag])])
            }
            // A breadcrumb segment in a note's bar: that folder's page,
            // pushed over the note on Notes, from another tab on Notes.
            .onReceive(NotificationCenter.default.publisher(for: .koreOpenFolder)) { note in
                guard let folder = note.object as? String else { return }
                if tab != .all {
                    tab = .all
                    allPath = NavigationPath()
                }
                allPath.append(NoteListScreen.Place(folder: folder))
            }
            // A type pill's "Open all": that type's page on Notes.
            .onReceive(NotificationCenter.default.publisher(for: .koreOpenType)) { note in
                guard let key = note.object as? String else { return }
                tab = .all
                allPath = NavigationPath([NoteListScreen.Place(typeKey: key)])
            }
    }

    private var stacks: some View {
        ZStack {
            stack(.daily, path: $dailyPath) { TodayScreen(toToday: toToday, jump: dayJump) }
            if otherTabsBuilt || tab == .all { notesStack { NoteListScreen(path: $allPath) } }
            if otherTabsBuilt || tab == .tasks { stack(.tasks, path: $tasksPath) { TasksScreen().equatable() } }
        }
    }

    private func tabBar(vertical: Bool, chatZoom: Namespace.ID) -> some View {
        KoreTabBar(tab: $tab, reselect: popToRoot, doubleTap: doubleTap, chat: { chatToOpen = nil; chatAskAbout = nil; chatDraft = nil; showChat = true }, new: { showCapture = true },
                   quick: quickItems, recentChats: recentChats.map { chat in
                       QuickItem(id: chat.id.uuidString, title: chat.title, icon: "Chat") { chatToOpen = chat.id; chatAskAbout = nil; chatDraft = nil; showChat = true }
                   }, vertical: vertical, chatZoom: chatZoom, openSync: { showSyncSettings = true })
            .transition(.move(edge: vertical ? .leading : .bottom).combined(with: .opacity))
    }

    /// Holding a tab: Daily offers the last six days, All notes the notes
    /// opened last on this phone. Tasks has no shortcuts.
    private func quickItems(_ item: AppTab) -> [QuickItem] {
        guard store.loaded else { return [] }
        switch item {
        case .daily:
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: .now)
            return (0..<6).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }.map { day in
                let title = calendar.isDateInToday(day) ? "Today" : calendar.isDateInYesterday(day) ? "Yesterday"
                    : DatePrefs.mobileDayTitle(day)
                return QuickItem(id: day.ISO8601Format(), title: title, icon: "CalendarDays") {
                    tab = .daily
                    dailyPath = NavigationPath()
                    dayJump = DayJump(day: day)
                }
            }
        case .all:
            // Opened on this phone, latest first, as Tauri's noteOpens.
            let notes = store.opens.sorted { $0.value > $1.value }
                .compactMap { open in open.key.hasSuffix(".md") ? store.note(at: open.key) : nil }
                .prefix(6)
            guard !notes.isEmpty else { return [QuickItem(id: "", title: "No notes opened yet", icon: "Note", disabled: true) {}] }
            return notes.map { note in
                QuickItem(id: note.path, title: note.displayTitle, icon: "Note") { openNote(at: note.path) }
            }
        case .tasks:
            return []
        }
    }

    /// Search by meaning: embeds new and changed notes in the background.
    private func indexMeanings() {
        let notes = store.notes, root = store.vault.root
        // Tauri's semantic.excludeFolders stays out, as on the Mac.
        Task.detached(priority: .utility) { await SemanticIndex.shared.update(SemanticExclusions.indexed(notes, root: root), root: root) }
    }

    /// What the share sheet could not write itself goes into the vault (an
    /// X post for the X type always: its note is named once the post is
    /// read), then what was shared gets its whole content, read here: the
    /// sheet saved the link alone rather than wait on the network.
    private func fillSourceNotes() {
        guard let pending = PendingSourceNotes.shared else { return }
        guard !fillingSourceNotes else { fillSourceNotesAgain = true; return }
        fillingSourceNotes = true
        let vault = store.vault
        Task {
            await Task.detached(priority: .utility) {
                // First what needs no network: a slow read of a post never holds it back.
                if let inbox = ShareInbox.shared {
                    for path in inbox.drain(into: vault) { VaultChangeSignal.post(path) }
                    // The index, not the list on screen: that one may not be loaded, nor have the shares just written.
                    for path in await XPostShare.drain(inbox, into: vault, titles: Set(vault.indexedNotes().map { TextRules.fold($0.title) })) { VaultChangeSignal.post(path) }
                }
                await pending.fill(in: vault) { path in
                    await MainActor.run { NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path) }
                }
            }.value
            fillingSourceNotes = false
            if fillSourceNotesAgain {
                fillSourceNotesAgain = false
                fillSourceNotes()
            }
        }
    }

    private func publishShareTargets() {
        let vault = store.vault
        Task.detached(priority: .utility) { ShareTargetList.publish(from: vault) }
    }

    /// The Chat button's long-press menu: the six latest chats.
    private func loadRecentChats() {
        let history = ChatHistory()
        recentChats = history.conversations.prefix(6).map { ($0.id, $0.title) }
    }

    /// Global search on `query`, or empty.
    private func search(_ query: String) {
        searchSeed = query
        coverSearch(true)
    }

    /// Search moves in and out by itself (`GlobalSearchSheet`): its cover only appears.
    private func coverSearch(_ shown: Bool) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { showSearch = shown }
    }

    /// One tab's navigation stack: on screen only while its tab is, alive always.
    private func stack(_ item: AppTab, path: Binding<NavigationPath>, @ViewBuilder root: () -> some View) -> some View {
        NavigationStack(path: path) {
            root().background(SwipeBack().frame(width: 0, height: 0))
                .pageSurface()
                .navigationDestination(for: FileRoute.self) { $0.screen.pageSurface() }
        }
            .environment(\.openNote, OpenNoteAction(push: { path.wrappedValue.append($0) }, route: { path.wrappedValue.append($0) }, stack: "\(item)"))
            .environment(\.openSearch, keyboard.visible ? nil : OpenSearchAction { search("") })
            .environment(\.editorTabActive, tab == item && scenePhase != .background)
            .opacity(tab == item ? 1 : 0)
            .allowsHitTesting(tab == item)
            .accessibilityHidden(tab != item)
    }

    /// The Notes tab's stack, whose path holds notes and pages alike.
    private func notesStack(@ViewBuilder root: () -> some View) -> some View {
        NavigationStack(path: $allPath) {
            root().background(SwipeBack().frame(width: 0, height: 0))
                .pageSurface()
                .navigationDestination(for: FileRoute.self) { $0.screen.pageSurface() }
        }
            .environment(\.openNote, OpenNoteAction(push: { allPath.append($0) }, route: { allPath.append($0) }, stack: "notes"))
            .environment(\.openSearch, keyboard.visible ? nil : OpenSearchAction { search("") })
            .environment(\.editorTabActive, tab == .all && scenePhase != .background)
            .opacity(tab == .all ? 1 : 0)
            .allowsHitTesting(tab == .all)
            .accessibilityHidden(tab != .all)
    }

    /// Tapping the tab you are on goes back to its first screen.
    /// Tauri's double tap on a tab: Daily lands on today with the caret at
    /// its end, Notes opens All notes searching, Tasks focuses its search.
    private func doubleTap(_ item: AppTab) {
        switch item {
        case .daily:
            tab = .daily
            dailyPath = NavigationPath()
            toToday += 1
            let path = store.daily.path(for: .now)
            // After the pager settles on today and its editor is built.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                NotificationCenter.default.post(name: .koreWriteAtEnd, object: path)
            }
        case .all:
            tab = .all
            allPath = NavigationPath([NoteListScreen.Place(focusSearch: true)])
        case .tasks:
            tab = .tasks
            tasksPath = NavigationPath()
            NotificationCenter.default.post(name: .koreFocusTaskSearch, object: nil)
        }
    }

    /// Tauri's wake to today: back in the foreground on a later calendar day
    /// than the app was last seen on, it opens on today.
    private func wakeToToday() {
        let today = Calendar.current.startOfDay(for: .now)
        defer { lastSeenDay = today }
        guard today > lastSeenDay else { return }
        tab = .daily
        dailyPath = NavigationPath()
        toToday += 1
    }

    /// Agents' `open_note` requests, from the vault's activity log: the note
    /// opens (or is already open) and the editor lights the passages.
    private func startAgentFeed() {
        let feed = AgentActivityFeed.shared
        feed.onShow = { request in
            IntentInbox.shared.show = request
            if feed.visiblePath == request.path {
                NotificationCenter.default.post(name: .koreAgentShow, object: request.path)
            } else {
                IntentInbox.shared.openPath = request.path
            }
        }
        feed.start(root: store.vault.root)
    }

    /// `kore://daily/<date>`, `search?q=`, `note/<target>` and the write
    /// links `append`, `checkbox`, `task?text=` (the shared KoreLink); false
    /// hands the link to the verbs both schemes share (`today`, `tasks`, `pair`).
    private func openKoreLink(_ url: URL) -> Bool {
        guard KoreLink.owns(url) else { return false }
        switch KoreLink.parse(url) {
        case .daily(let day):
            tab = .daily
            dailyPath = NavigationPath()
            dayJump = DayJump(day: day)
        case .search(let query):
            search(query)
        case .note(let target):
            if let note = store.resolve(target) {
                openNote(at: note.path)
            } else {
                inbox.notice = "Kore couldn\u{2019}t find \u{201C}\(target)\u{201D}"
            }
        case .capture(let line):
            let path = store.daily.path(for: .now)
            do {
                try store.vault.append(line, to: path)
                NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
                noteChanged(path)
                Haptics.notify(.success)
                inbox.notice = "Added to today\u{2019}s daily"
            } catch {
                inbox.notice = error.localizedDescription
            }
        case nil:
            break
        }
        return true
    }

    private func popToRoot(_ item: AppTab) {
        switch item {
        case .daily: dailyPath = NavigationPath()
        case .all:
            if allPath.isEmpty { NotificationCenter.default.post(name: .koreNotesHome, object: nil) }
            allPath = NavigationPath()
        case .tasks: tasksPath = NavigationPath()
        }
    }

    /// Opens a note by its vault path on the All notes tab, as a tap would.
    private func openNote(at target: String) {
        guard let note = store.note(at: target) ?? store.vault.summary(of: target) else { return }
        tab = .all
        allPath = NavigationPath()
        Perf.shared.begin("note_open")
        allPath.append(note)
    }

    private func openNewNote() {
        inbox.newNote = false
        guard let note = store.newNote() else { return }
        tab = .all
        allPath = NavigationPath([note])
    }

    /// Offers what the old iPhone app handed over, when there is any and it
    /// is not on offer already.
    private func offerOldKore() {
        guard let handoff = TauriHandoff.waiting(), oldKore?.handoff.manifest != handoff.manifest else { return }
        presentAlone { oldKore = TauriMove(handoff) }
    }

    /// A sheet never shows over an open one: takes down whatever is presented
    /// (a note's sheets, Settings, Chat) first, but never a move under way.
    private func presentAlone(_ present: @escaping () -> Void) {
        guard oldKore?.phase != .running else { return }
        let root = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
        if let root, root.presentedViewController != nil {
            root.dismiss(animated: true, completion: present)
        } else {
            present()
        }
    }

    /// Harness hooks: `korenative://open?path=<vault-relative path>` opens a note
    /// the way a tap does; `korenative://today`, `settings`, `all`, `canvases`, `tasks` and `chat` show those screens; `korenative://pair?url=…&code=…` connects Kore Cloud; `korenative://report`
    /// prints the timing summary; `korenative://search?q=` opens global search on
    /// those words; `korenative://bench?do=scroll|type` runs a bench driver (PerfBench).
    private func open(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        // Tauri's `kore://` grammar (lib/deep-links/parse.ts): a link from
        // outside is untrusted, so anything it doesn't name does nothing.
        if url.scheme?.lowercased() == "kore", openKoreLink(url) { return }
        switch url.host?.lowercased() {
        case "open":
            guard let target = items.first(where: { $0.name == "path" })?.value else { return }
            openNote(at: target)
        case "today":
            Perf.shared.begin("today_open")
            tab = .daily
        case "settings":
            tab = .daily
            dailyPath = NavigationPath([SettingsRoute()])
        case "tasks":
            Perf.shared.begin("tasks_open")
            tab = .tasks
        case "all":
            tab = .all
            allPath = NavigationPath()
        case "canvases":
            tab = .all
            allPath = NavigationPath()
            allPath.append(FileRoute.canvases)
        case "deleted":
            tab = .all
            allPath = NavigationPath()
            allPath.append(FileRoute.recentlyDeleted)
        case "chat":
            chatDraft = nil
            showChat = true
        case "pair":
            // The same link twice (a double tap) must not restart a claim
            // whose one-time code is already spent.
            let link = PairLink(url: url.absoluteString)
            guard pairLink?.id != link.id else { return }
            presentAlone { pairLink = link }
        case "import":
            // The old iPhone app opens this once its handoff is ready.
            offerOldKore()
        case "capture":
            inbox.captureTask = true
        case "new":
            inbox.newNote = true
        case "record":
            inbox.record = true
        case "perf":
            showPerf = true
        case "search":
            // The global search sheet on these words, as `kore://search?q=` opens it.
            guard let query = items.first(where: { $0.name == "q" })?.value else { return }
            search(query)
        case "bench":
            PerfBench.run(items, store: store)
        case "report":
            for row in Perf.shared.summary() {
                print(String(format: "[kore-native] summary %@ n=%d median=%.2f p95=%.2f", row.name, row.count, row.median, row.p95))
            }
            print(String(format: "[kore-native] footprint_mb %.1f", Perf.footprintMB()))
        default:
            break
        }
    }
}

/// Hands its content a namespace: the App itself cannot hold one.
private struct NamespaceReader<Content: View>: View {
    @Namespace private var namespace
    @ViewBuilder let content: (Namespace.ID) -> Content

    var body: some View { content(namespace) }
}

/// Hands its content the window's horizontal size class.
private struct WidthClassReader<Content: View>: View {
    @Environment(\.horizontalSizeClass) private var widthClass
    @ViewBuilder let content: (UserInterfaceSizeClass?) -> Content

    var body: some View { content(widthClass) }
}
