import SwiftUI

@main
struct KoreNativeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    /// Which vault is open (switching, first run, iCloud). Its store and
    /// Kore Cloud sync are replaced when another vault opens.
    @State private var session = VaultSession()
    /// A `korenative://pair?…` link that opened the app.
    @State private var pairLink: PairLink?
    @State private var approvalLink: ApprovalLink?
    /// What the old iPhone app left for this one, on offer until it is in.
    @State private var oldKore: TauriMove?
    /// The tab on screen and what each has open: never read in this body.
    @State private var tabs = OpenTabs()
    @State private var reportedLaunch = false
    /// Timings sheet, for the bench harness: `korenative://perf`.
    @State private var showPerf = false
    /// After an update: "Kore updated to X" with its headline change.
    @State private var announcement: WhatsNew.Announcement?
    /// What's new, opened from that toast (`since`: the version before the update).
    @State private var showsWhatsNew = false
    @State private var showCapture = false
    @State private var showChat = false
    /// Settings, opened on one of its pages: the sync pill's tap, or search.
    @State private var settingsPage: SettingsPage?
    /// Global search, opened by pulling down from the top of a root screen.
    @State private var showSearch = false
    /// What a `kore://search?q=` link opens the search with.
    @State private var searchSeed = ""
    /// The chat or Settings page picked in search: each shows over the app, so
    /// it waits for search to be gone.
    @State private var pageAfterSearch: SearchPage?
    /// A chat picked from the Chat button's long-press menu.
    @State private var chatToOpen: UUID?
    @State private var chatAskAbout: String?
    @State private var chatDraft: String?
    @State private var recentChats: [(id: UUID, title: String)] = []
    /// The capture sheet's Task with nothing typed: a new task once it closes.
    @State private var newTaskAsked = false
    /// A task captured with text: its edit sheet opens once the capture sheet is gone.
    @State private var capturedTask: TaskItem?
    /// The notes are loaded: the tabs not on screen are built (`TabPages`).
    @State private var otherTabsBuilt = false
    /// The vault whose launch passes ran: the foreground runs them again only after that.
    @State private var launchedGeneration: Int?
    /// The calendar day the app was last in front on (wake to today).
    @State private var lastSeenDay = Calendar.current.startOfDay(for: .now)
    @State private var inbox = IntentInbox.shared
    @State private var keyboard = KeyboardWatch()
    /// The tab bar slides away while you scroll down a page.
    @State private var bar = BarVisibility.shared
    @State private var blocks = BlockSelectionModel.shared
    /// Settings, Appearance: the theme's scheme and the rebuild that repaints the pages.
    @State private var appearance = AppearanceSignal.shared

    /// Files opened with Kore before the vault was read.
    @State private var waitingFiles: [OutsideGrant] = []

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
            .opacity(bar.hidden || bar.button?.fadesPage == false ? 0 : 1)
            .allowsHitTesting(false)
    }

    init() {
        SpeedRecorder.shared.launched()
        if PerfBench.on { Perf.shared.record("launch_main", ms: ProcessInfo.msSinceStart()) }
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
                            tabs.openToday()
                        }, tasks: {
                            tabs.open(.tasks)
                            newTaskAsked = true
                        }, note: openNewNote, open: openNote(at:), created: { task in
                            tabs.open(.tasks)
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
                        .coverSurface()
                        .navigationTransition(.zoom(sourceID: KoreTabBar.chatSource, in: chatZoom))
                    }
                    .sheet(item: $settingsPage) { SettingsSheet(start: $0) }
                    // After an update: a toast, and What's new from its button.
                    .overlay(alignment: .bottom) {
                        if let announcement, session.phase == .ready {
                            UpdateToast(announcement: announcement) {
                                withAnimation(.koreSnappy) { self.announcement = nil }
                                showsWhatsNew = true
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
                    .sheet(isPresented: $showsWhatsNew) { WhatsNewView() }
                    .fullScreenCover(isPresented: $showSearch, onDismiss: {
                        // Cancelled, or taken down by another sheet: the field goes back.
                        PullSearch.shared.putBack(.koreSnappy.reduced(UIAccessibility.isReduceMotionEnabled))
                        if let page = pageAfterSearch { pageAfterSearch = nil; open(page) }
                    }) {
                        GlobalSearchSheet(seed: $searchSeed, open: { openNote(at: $0.path) }, openPage: pick, closed: { coverSearch(false) })
                        .environment(store)
                        .environment(cloud)
                    }
                    .sheet(item: $pairLink) { link in
                        NavigationStack { SyncPage(link: link.url) }
                            .environment(\.closeSettings, { pairLink = nil })
                    }
                    .sheet(item: $approvalLink) { link in AgentApprovalSheet(link: link) }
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
                        store.onTakenAway = { [weak store] left in Task { await store?.follow(left) } }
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
                        // Once the list is on screen: its model, loaded while
                        // the list is laid out, held it back 0.3 s.
                        DispatchQueue.main.async { indexMeanings() }
                        if !reportedLaunch {
                            reportedLaunch = true
                            // The list is on screen on the next runloop turn.
                            DispatchQueue.main.async {
                                // Woken in the background: nobody waited for it.
                                guard UIApplication.shared.applicationState != .background else { return }
                                Perf.shared.record("launch_to_list", ms: ProcessInfo.msSinceStart())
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
                tabs.reset()
                bar.show()
            }
            .task { while await NetworkReturn.wait() { fillSourceNotes() } }
            .onChange(of: store.loaded) { _, loaded in
                guard loaded else { return }
                fillSourceNotes()
                publishShareTargets()
                if inbox.newNote { openNewNote() }
                if inbox.captureTask || inbox.record { showCapture = true }
                if let target = inbox.openPath { inbox.openPath = nil; openNote(at: target) }
                let files = waitingFiles
                waitingFiles = []
                files.forEach(openFile)
            }
        }
    }

    /// The front page's own button, in the tab bar's place.
    private func pageButton(_ button: PageButton) -> some View {
        PageButtonBar(button: button)
            .frame(maxWidth: .infinity)
            .background(alignment: .bottom) { barFade }
            .transition(.move(edge: .bottom).combined(with: .opacity))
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
                                    .panelWidth(upTo: 480)
                                    .transition(.move(edge: .bottom).combined(with: .opacity))
                            } else if !keyboard.visible, let button = bar.button {
                                pageButton(button)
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
                        } else if !keyboard.visible, let button = bar.button {
                            pageButton(button)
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
                tabs.open(.all)
            }
            // A date link or chip tapped in a note: that day in Daily.
            .onChange(of: inbox.day) { _, day in
                guard let day else { return }
                inbox.day = nil
                tabs.open(day: day)
            }
            // A #tag tapped in a note, as Tauri's use-tag-navigation.
            .onChange(of: inbox.tag) { _, tag in
                guard tag != nil else { return }
                tabs.open(.all)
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
                tabs.open(day: day)
            }
            // A tag chip: All notes, filtered by it.
            .onReceive(NotificationCenter.default.publisher(for: .koreOpenTag)) { note in
                guard let tag = note.object as? String else { return }
                tabs.open(.all, NavigationPath([NoteListScreen.Place(tags: [tag])]))
            }
            // A breadcrumb segment in a note's bar: that folder's page,
            // pushed over the note on Notes, from another tab on Notes.
            .onReceive(NotificationCenter.default.publisher(for: .koreOpenFolder)) { note in
                guard let folder = note.object as? String else { return }
                if tabs.tab != .all { tabs.open(.all) }
                tabs.all.append(NoteListScreen.Place(folder: folder))
            }
            // A type pill's "Open all": that type's page on Notes.
            .onReceive(NotificationCenter.default.publisher(for: .koreOpenType)) { note in
                guard let key = note.object as? String else { return }
                tabs.open(.all, NavigationPath([NoteListScreen.Place(typeKey: key)]))
            }
    }

    private var stacks: some View {
        TabPages(tabs: tabs, keyboard: keyboard, othersBuilt: otherTabsBuilt, search: OpenSearchAction { search("") }).equatable()
    }

    private func tabBar(vertical: Bool, chatZoom: Namespace.ID) -> some View {
        KoreTabBar(tab: $tabs.tab, reselect: popToRoot, doubleTap: doubleTap, chat: openNewChat, new: { showCapture = true },
                   quick: quickItems, recentChats: recentChats.map { chat in
                       QuickItem(id: chat.id.uuidString, title: chat.title, icon: "Chat") { chatToOpen = chat.id; chatAskAbout = nil; chatDraft = nil; showChat = true }
                   }, vertical: vertical, chatZoom: chatZoom, openSync: { settingsPage = .sync })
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
                    tabs.open(day: day)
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

    private func fillSourceNotes() {
        let vault = store.vault
        Task { await ShareArrivals.take(into: vault) }
    }

    private func publishShareTargets() {
        let vault = store.vault
        Task.detached(priority: .utility) {
            ShareTargetList.publish(from: vault)
            ShareWake.publish(cloud: CloudAccess.saved?.url)
        }
    }

    /// The Chat button's long-press menu: the six latest chats.
    private func loadRecentChats() {
        let history = ChatHistory()
        recentChats = history.conversations.prefix(6).map { ($0.id, $0.title) }
    }

    /// Global search on `query`, or empty.
    private func search(_ query: String) {
        pageAfterSearch = nil
        searchSeed = query
        coverSearch(true)
    }

    /// A page picked in search. One of a tab opens under it as it fades.
    private func pick(_ page: SearchPage) {
        switch page {
        case .chat, .settingsPage: pageAfterSearch = page
        default:
            pageAfterSearch = nil
            open(page)
        }
    }

    private func open(_ page: SearchPage) {
        switch page {
        case .daily: tabs.openToday()
        case .allNotes: tabs.open(.all, NavigationPath([NoteListScreen.Place()]))
        case .tasks: tabs.open(.tasks)
        case .canvases: tabs.open(.all, NavigationPath([FileRoute.canvases]))
        case .memory: tabs.open(.all, NavigationPath([FileRoute.memory]))
        case .recentlyDeleted: tabs.open(.all, NavigationPath([FileRoute.recentlyDeleted]))
        case .settings: tabs.open(.daily, NavigationPath([SettingsRoute()]))
        case .settingsPage(let page): settingsPage = page
        case .chat: openNewChat()
        }
    }

    private func openNewChat() {
        chatToOpen = nil
        chatAskAbout = nil
        chatDraft = nil
        showChat = true
    }

    /// Search moves in and out by itself (`GlobalSearchSheet`): its cover only appears.
    private func coverSearch(_ shown: Bool) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { showSearch = shown }
    }

    /// Tauri's double tap on a tab: Daily lands on today with the caret at
    /// its end, Notes opens All notes searching, Tasks focuses its search.
    private func doubleTap(_ item: AppTab) {
        switch item {
        case .daily:
            tabs.openToday()
            let path = store.daily.path(for: .now)
            // After the pager settles on today and its editor is built.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                NotificationCenter.default.post(name: .koreWriteAtEnd, object: path)
            }
        case .all:
            tabs.open(.all, NavigationPath([NoteListScreen.Place(focusSearch: true)]))
        case .tasks:
            tabs.open(.tasks)
            NotificationCenter.default.post(name: .koreFocusTaskSearch, object: nil)
        }
    }

    /// Tauri's wake to today: back in the foreground on a later calendar day
    /// than the app was last seen on, it opens on today.
    private func wakeToToday() {
        let today = Calendar.current.startOfDay(for: .now)
        defer { lastSeenDay = today }
        guard today > lastSeenDay else { return }
        tabs.openToday()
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
            tabs.open(day: day)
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

    /// The open tab tapped again: its first screen. Notes, already there, goes home.
    private func popToRoot(_ item: AppTab) {
        if !tabs.popToRoot(item), item == .all { NotificationCenter.default.post(name: .koreNotesHome, object: nil) }
    }

    /// Opens a note by its vault path on the All notes tab, as a tap would.
    private func openNote(at target: String) {
        guard let note = store.note(at: target) ?? store.vault.summary(of: target) else { return }
        Perf.shared.begin("note_open")
        tabs.open(.all, NavigationPath([note]))
    }

    /// A file from Files or another app, on the Notes tab: one of the vault
    /// on its own page, any other where it is.
    private func openFile(_ grant: OutsideGrant) {
        guard store.loaded else { waitingFiles.append(grant); return }
        let path = store.vault.path(holding: grant.file.url)
        presentAlone {
            showChat = false
            showSearch = false
            if let path, path.hasSuffix(".md") { return openNote(at: path) }
            let route = path.flatMap { FileRoute.opens($0) ? FileRoute.of($0) : nil }
            tabs.open(.all, NavigationPath([route ?? .outside(grant)]))
        }
    }

    private func openNewNote() {
        inbox.newNote = false
        guard let note = store.newNote() else { return }
        tabs.open(.all, NavigationPath([note]))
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
    /// the way a tap does; `korenative://today`, `settings`, `all`, `canvases`, `tasks` and `chat` show those screens; `korenative://pair?url=…&code=…` connects Kore Cloud; `korenative://approve?url=…&id=…` asks to let an AI app in; `korenative://report`
    /// prints the timing summary; `korenative://search?q=` opens global search on
    /// those words; `korenative://bench?do=scroll|type` runs a bench driver (PerfBench).
    private func open(_ url: URL) {
        if url.isFileURL {
            guard let grant = OutsideGrant(url) else { inbox.notice = "Kore can’t show “\(url.lastPathComponent)”"; return }
            return openFile(grant)
        }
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
            tabs.tab = .daily
        case "settings":
            open(SearchPage.settings)
        case "tasks":
            Perf.shared.begin("tasks_open")
            tabs.tab = .tasks
        case "all":
            tabs.open(.all)
        case "canvases":
            open(SearchPage.canvases)
        case "deleted":
            open(SearchPage.recentlyDeleted)
        case "chat":
            chatDraft = nil
            showChat = true
        case "pair":
            // The same link twice (a double tap) must not restart a claim
            // whose one-time code is already spent.
            let link = PairLink(url: url.absoluteString)
            guard pairLink?.id != link.id else { return }
            presentAlone { pairLink = link }
        case "approve":
            guard let link = ApprovalLink(url), approvalLink != link else { return }
            presentAlone { approvalLink = link }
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
