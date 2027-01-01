import AppKit
import Observation
import SwiftUI

/// Where the window is: Tauri's routes (apps/desktop/src/routing/route.ts),
/// the subset this build draws.
enum MacRoute: Hashable, Codable {
    case today
    case day(Date)
    case allNotes
    case tasks
    case graph
    /// A part of the whole vault's map: a group, two of them, the notes with no links.
    case graphPart(GraphPart)
    /// One note's neighbourhood on the map (••• > Local graph).
    case localGraph(String)
    /// The notes closest in meaning to one note (••• > Similar notes, ⌥⌘S).
    case similar(String)
    case chat
    case note(String)
    case folder(String)
    case type(String)
    case tag(String)
    case canvases
    case livePages
    case canvas(String)
    case memory
    case insights
    /// What you and your agents changed, from the vault's Git history.
    case activity
    /// Notes deleted anywhere that Kore Cloud still keeps.
    case trash
    /// An Obsidian base (`.base`) and the view a link named.
    case base(String, String?)
    /// A PDF, web page or picture in the vault, read as a page.
    case file(String)
    /// A file opened from Finder that is not in the vault: its path on disk.
    case outside(String)
    /// A read-only file from a coding agent's folder: its root id, its path.
    case library(String, String)
    /// Kore's built-in browser, one session for the whole app.
    case browser
    /// What a new split pane shows until something is picked (Tauri's PaneLauncher).
    case launcher

    /// The signpost a visit to this page is measured under (ActionSignpost).
    var signpost: String {
        switch self {
        case .today, .day: "open.daily"
        case .allNotes: "open.allNotes"
        case .tasks: "open.tasks"
        case .graph, .graphPart: "open.graph"
        case .localGraph: "open.localGraph"
        case .similar: "open.similar"
        case .chat: "open.chat"
        case .note: "open.note"
        case .folder: "open.folder"
        case .type: "open.type"
        case .tag: "open.tag"
        case .canvases: "open.canvases"
        case .livePages: "open.livePages"
        case .canvas: "open.canvas"
        case .memory: "open.memory"
        case .insights: "open.insights"
        case .activity: "open.activity"
        case .trash: "open.trash"
        case .base: "open.base"
        case .file, .outside: "open.file"
        case .library: "open.library"
        case .browser: "open.browser"
        case .launcher: "open.launcher"
        }
    }

    /// Today is a day like any other once it is not today any more.
    var isDaily: Bool {
        switch self {
        case .today, .day: true
        default: false
        }
    }

    /// A file that is not in the vault: its page has the pane's title line.
    var isOutside: Bool {
        if case .outside = self { return true }
        return false
    }

    /// The daily page of `day`: today's own while it is today.
    static func on(_ day: Date) -> MacRoute { Calendar.current.isDateInToday(day) ? .today : .day(day) }

    /// The page as one tab holds it: today's day is `.today` however it was opened.
    var settled: MacRoute {
        if case .day(let day) = self { return .on(day) }
        return self
    }
}

/// The app's state above one vault: which vault is open, the route with its
/// back and forward history, and the window's panels.
@MainActor
@Observable
final class MacSession {
    private(set) var store: VaultStore?
    /// Kore Cloud for the open vault (the shared engine the iPhone runs).
    private(set) var cloud: KoreCloudSync?
    /// The Kore app (Tauri) is open: it syncs this Mac's vault itself, so
    /// this app holds its own sync off rather than run a second one.
    private(set) var koreAppRunning = false
    /// The open tabs, each a page with its own back and forward (Tauri's
    /// tab strip); `active` is the one in front.
    private(set) var tabs: [MacTab] = [MacTab(route: .today)] { didSet { saveTabs() } }
    private(set) var active = 0 { didSet { saveTabs() } }
    var route: MacRoute { tabs[active].route }
    /// The day the Daily notes page shows.
    let clock = DayClock()

    /// The chat (shared with the iPhone's model), kept across pages.
    let chat: ChatController
    /// Outside agents reading, writing and showing notes in this vault.
    let agents = AgentsLive()
    var showsQuickOpen = false
    /// What ⌘K opens with typed in (a `search?q=` link), taken once.
    var quickOpenSeed: String?
    /// The What's new sheet, from About Kore or the Help menu.
    var showsWhatsNew = false
    /// Help > Keyboard Shortcuts, and the palette's command.
    var showsShortcuts = false
    /// The type editor sheet (Tauri's TagConfigDialog), nil when closed.
    var editingType: EditingType?
    /// The view looking for a note to be shown in, nil when that dialog is closed.
    var showing: ViewToShow?
    /// The tag being renamed across the vault, nil when that dialog is closed.
    var renamingTag: RenamingTag?
    /// Open from GitHub is open, over this vault or on the first page.
    var opensFromGitHub = false
    /// The dialog that names a new canvas is open.
    var namesCanvas = false
    /// The view just made: the block or the page that shows it asks for its name.
    var namingView: String?
    /// The note whose reusable collection is being configured.
    var configuringCollection: NoteSummary?
    /// Replace in vault, open with its starting text.
    var replacing: VaultReplaceRequest?
    /// Find in the open note, nil while its bar is closed: one per window (Tauri).
    var noteFind: NoteFind?
    /// The open Kore dialog, drawn over the whole window (KoreDialog.swift).
    var dialog: KoreDialogItem?
    /// Words a new chat opens with in its composer, unsent (Suggest with AI); the composer takes them.
    var chatDraft: String?
    /// A dialog or Settings lies over the pages: they take no pointer.
    var isCovered: Bool { dialog != nil || showsSettings }
    /// Something over the pages has the keyboard: a dialog, Settings or the palette.
    var keysAreCovered: Bool { isCovered || showsQuickOpen }
    /// The front page's floating actions (CollectionBulk.swift), nil when none.
    var actionBar: KoreActionBarItem?
    /// Settings, a card over the window as in Tauri (⌘,).
    var showsSettings = false {
        didSet {
            if showsSettings { settingsBuilt = true }
            if showsSettings != oldValue { ActionSignpost.begin(showsSettings ? "settingsOpen" : "settingsClose") }
        }
    }
    /// Settings stays built while its card travels back to its button
    /// (SettingsSheet says when it has arrived).
    var settingsBuilt = false

    /// The palette with `query` already typed, also when it is open.
    func openPalette(on query: String) {
        quickOpenSeed = query
        showsQuickOpen = true
    }

    /// What the palette starts from, once.
    func takeQuickOpenSeed() -> String? {
        defer { if quickOpenSeed != nil { quickOpenSeed = nil } }
        return quickOpenSeed
    }

    /// Settings (the card over the window) on one page.
    func openSettings(_ page: SettingsSheet.Page) {
        UserDefaults.standard.set(page.rawValue, forKey: SettingsSheet.pageKey)
        showsSettings = true
    }
    /// Daily zoomed out to its month.
    var showsMonth = false {
        didSet { if showsMonth != oldValue { ActionSignpost.begin(showsMonth ? "monthOpen" : "monthClose") } }
    }
    /// The live pages on screen, by the pane they are in.
    private(set) var livePages: [MacPane.ID: OpenLivePage] = [:]
    /// The live page in front, when it is one.
    var livePage: OpenLivePage? { livePages[tabs[active].focus] }

    /// `page` came to the front of its pane; nil: `seat`'s left it, and the
    /// one that took its place stays.
    func show(_ page: OpenLivePage?, of seat: LivePageSeat, in pane: MacPane.ID) {
        if page != nil || livePages[pane]?.seat === seat { livePages[pane] = page }
    }

    /// The open page's text as typed, read on demand (the ••• menu). No view
    /// observes it: a view that did would redraw on every key.
    @ObservationIgnored var liveText = ""
    var livePath = ""
    /// The open note's editor, so property edits and restores go through it.
    @ObservationIgnored weak var liveHandle: EditorHandle?

    /// The text of the page in front, as it opens and as it is typed. The path
    /// is set when it differs, so views that read it alone do not redraw on
    /// every key.
    func setLive(_ path: String, _ text: String, _ handle: EditorHandle) {
        if livePath != path { livePath = path }
        liveText = text
        liveHandle = handle
    }

    /// Midnight passed. The Daily notes page moves to the new day, but never
    /// from under someone writing: a day typed in a moment ago stays on
    /// screen as that day (daily-page.tsx), and ⌘D opens the new one.
    func dayEnded(_ day: Date, now: Date = .now) {
        guard route == .today, let path = store?.daily.path(for: day),
              let typed = liveEditor(of: path)?.session?.typedAt, now.timeIntervalSince(typed) < 10 * 60 else { return }
        tabs[active].replace(.day(day), in: tabs[active].focus)
    }
    /// The open editor of the note at `path`, when it is the live one: a
    /// change made through any other would land in another note.
    func liveEditor(of path: String) -> EditorHandle? {
        livePath == path && liveHandle?.session?.path == path ? liveHandle : nil
    }
    /// The frontmatter block of `text` with its fences, "" when it has none.
    static func head(of text: String) -> String {
        guard text.hasPrefix("---"), let split = NoteFrontmatter.split(text) else { return "" }
        return String(text[..<split.body])
    }
    /// Where a followed link or quote leads, until its note's editor has it.
    @ObservationIgnored private var landing: (path: String, spot: NoteSpot)?
    /// The note whose Version history covers its page (••• > Version history, ⌥⌘H).
    var historyPath: String?
    /// The Git commit the history opens on (a sitting picked on Activity), taken once.
    var historyCommit: String?
    /// ••• > Add a property on this note: its properties open the form.
    var addingPropertyOn: String?
    /// Notes publishing or unpublishing a private link now: one at a time
    /// per note, however often its menu closes and opens meanwhile.
    var sharingNotes: Set<String> = []
    /// Incoming backlinks and On this day start folded each session; opened
    /// once, they stay open across notes and days until Kore quits (Tauri #1007).
    var backlinksOpen = false
    var onThisDayOpen = false
    /// Unlinked mentions start open, and stay folded until Kore quits.
    var unlinkedOpen = true
    /// The sources folded at the foot of a page, by that page's path: they
    /// stay so until Kore quits.
    private(set) var foldedSources: [String: Set<String>] = [:]
    func fold(_ sources: [String], on page: String, _ isFolded: Bool) {
        PageFold.perform(.row) {
            if isFolded { foldedSources[page, default: []].formUnion(sources) } else { foldedSources[page]?.subtract(sources) }
        }
    }

    /// The sidebar's width now, as its edge is dragged (`SidebarDrag`).
    private(set) var sidebarWidth = MacSession.keptSidebarWidth
    /// The width it opens at: the one its edge was last let go at.
    private static var keptSidebarWidth: CGFloat {
        get { UserDefaults.standard.object(forKey: "kore.mac.sidebarWidth") as? CGFloat ?? MacTokens.sidebarWidth }
        set { UserDefaults.standard.set(newValue, forKey: "kore.mac.sidebarWidth") }
    }

    /// The edge is at `width`: a closed sidebar opens there.
    func pullSidebar(to width: CGFloat) {
        if !showsSidebar { showsSidebar = true }
        if sidebarWidth != width { sidebarWidth = width }
    }

    /// The edge was let go. A drag that closed the sidebar keeps the width from before it.
    func keepSidebarWidth() {
        if showsSidebar { Self.keptSidebarWidth = sidebarWidth }
    }

    var showsSidebar = UserDefaults.standard.object(forKey: "kore.mac.sidebar") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(showsSidebar, forKey: "kore.mac.sidebar")
            if showsSidebar, !oldValue { sidebarWidth = Self.keptSidebarWidth }
            sidebarPeek.hide()
            if showsSidebar != oldValue { ActionSignpost.begin(showsSidebar ? "sidebarOpen" : "sidebarClose") }
        }
    }

    /// Settings > Appearance > Tabs in sidebar (Tauri's `sidebarTabs`): the
    /// open tabs live in the sidebar, open or closed, and the page has their line.
    static let sidebarTabsKey = "kore.mac.sidebarTabs"
    var sidebarTabs = UserDefaults.standard.bool(forKey: MacSession.sidebarTabsKey) {
        didSet { UserDefaults.standard.set(sidebarTabs, forKey: Self.sidebarTabsKey) }
    }
    var tabsInSidebar: Bool { sidebarTabs }

    /// The closed sidebar over the page, for as long as the pointer is on it.
    @ObservationIgnored private(set) lazy var sidebarPeek: SidebarPeek = {
        let peek = SidebarPeek()
        peek.isBarred = { [weak self] in self.map { $0.showsSidebar || $0.keysAreCovered } ?? true }
        peek.width = { [weak self] in self?.sidebarWidth ?? 0 }
        return peek
    }()

    /// The vault the next launch opens. A test build remembers its own.
    static let vaultKey = AppBuild.current.own("kore.mac.vaultPath")
    /// The name of the vault open last time while its folder is missing (`LastVault`).
    private(set) var lostVault: String?

    init() {
        // Claude Code joins the models before the chat reads its saved choice.
        HostEngines.all = [ClaudeCodeEngine.host, CodexEngine.host, CursorEngine.host]
        Task { await AIStore.shared.findHosts() }
        // Deletions go to Kore Cloud as Tauri sends them: only a mass deletion
        // (100 notes, or 20 that are a quarter of the vault) waits for a yes
        // (Mario 2026-12-15, "allineala a Tauri").
        chat = ChatController()
        defer { watchKoreApp(); MacSession.current = self }
        clock.onTurn = { [weak self] in self?.dayEnded($0) }
        // A new version's first launch shows its card at the sidebar's foot
        // (UpdateCard) until What's new is opened on it.
        if let update = WhatsNew.announce() { UnreadUpdate.shared.mark(since: update.since) }
        switch LastVault(arguments: ProcessInfo.processInfo.arguments, remembered: UserDefaults.standard.string(forKey: Self.vaultKey)) {
        case .open(let root): open(root, remember: false)
        case .lost(let name): lostVault = name
        case .none: break
        }
    }

    /// The app's one session, for the system's ways in (Spotlight, Services,
    /// Quick Entry, App Intents) that arrive outside the SwiftUI tree.
    @MainActor static weak var current: MacSession?

    // MARK: Tabs kept across launches

    /// What the vault's tabs are saved under; nil while they are being set up.
    @ObservationIgnored private var tabsKey: String?

    private struct KeptTabs: Codable {
        let tabs: [MacTab]
        let active: Int
    }

    static func tabsKey(_ vault: String) -> String { "kore.mac.tabs." + vault }

    /// A run that must start clean (UI tests pass -ApplePersistenceIgnoreState,
    /// previews) neither reads nor writes the kept tabs.
    private static var keepsTabs: Bool {
        !isPreviewRun && !ProcessInfo.processInfo.arguments.contains("-ApplePersistenceIgnoreState")
    }

    private static func keptTabs(for vault: String) -> KeptTabs? {
        guard keepsTabs, let data = UserDefaults.standard.data(forKey: tabsKey(vault)),
              let kept = try? JSONDecoder().decode(KeptTabs.self, from: data) else { return nil }
        let tabs = kept.tabs.filter(\.isWhole)
        guard !tabs.isEmpty else { return nil }
        return KeptTabs(tabs: tabs, active: min(max(0, kept.active), tabs.count - 1))
    }

    // A single navigation can change both the pane tree and active tab.
    // Persist only the final state, once the new page has drawn.
    @ObservationIgnored private var tabsDirty = false

    private func saveTabs() {
        guard !tabsDirty, tabsKey != nil, Self.keepsTabs else { return }
        tabsDirty = true
        ActionSignpost.afterCommit { [weak self] in self?.flushTabs() }
    }

    func flushTabs() {
        guard tabsDirty, let key = tabsKey else { return }
        tabsDirty = false
        guard let data = try? JSONEncoder().encode(KeptTabs(tabs: tabs, active: active)) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    var vaultName: String { store?.vault.root.lastPathComponent ?? "Kore" }

    // MARK: Vault

    /// Files opened before a vault was, for the moment one is.
    @ObservationIgnored var waitingFiles: [URL] = []

    /// Other apps' writes into the open vault (App/VaultWatcher.swift).
    @ObservationIgnored private var watcher: VaultWatcher?

    func open(_ root: URL, remember: Bool = true) {
        flushTabs()
        let vaultID = root.standardizedFileURL.path
        let store = VaultStore(vault: Vault(root: root), id: vaultID)
        self.store = store
        lostVault = nil
        opensFromGitHub = false
        // The vault's tabs and splits as the last launch left them (Tauri
        // keeps them: "tabs stay forever"); a first open starts on Today.
        tabsKey = nil
        let kept = Self.keptTabs(for: vaultID)
        tabs = kept?.tabs ?? [MacTab(route: .today)]
        // Another vault's tabs never come back here.
        closedTabs = []
        chatNote = nil
        justClosed = nil
        active = kept?.active ?? 0
        tabsKey = Self.tabsKey(vaultID)
        openWaitingFiles()
        if remember { UserDefaults.standard.set(root.path, forKey: Self.vaultKey) }
        // A test's vault never becomes the one `kore mcp` serves.
        if !Self.isPreviewRun, !Self.isHarnessRun { RecentVaults.opened(root) }
        if !Self.isPreviewRun { Vault.shared?.set(root.path, forKey: VaultLibrary.pathKey) }
        cloud?.suspend()
        let cloud = Self.isPreviewRun ? nil : KoreCloudSync(store: store)
        self.cloud = cloud
        store.onLocalChange = { [weak cloud] paths in
            cloud?.localChanged(paths)
            GitBackup.shared.noteSaved()
            AgentIndex.shared.changed()
            Routines.shared.events.localChange()
        }
        store.onTakenAway = { [weak self] in self?.takenAway($0) }
        // A note Kore Cloud writes came from another device: automations
        // watching its type may run, as for any other app's write.
        Routines.shared.events.fromCloud = { [weak cloud] in cloud?.applying ?? false }
        watcher?.stop()
        let watcher = VaultWatcher(store: store)
        self.watcher = watcher
        if !Self.isPreviewRun { agents.attach(self, root: root) }
        Task {
            // Sync starts on the list the vault closed with, as the iPhone's
            // launch does: a pull never waits for the check of every file.
            await store.showStored()
            let checked = Task { await store.load() }
            if !store.loaded { await checked.value }
            // Another vault opened meanwhile: this one is neither watched,
            // synced nor backed up any more.
            guard self.store === store else { return }
            resumeCloud()
            await checked.value
            guard self.store === store else { return }
            linkLookup.prepare(store)
            watcher.start()
            // Granola, the shared runner (Readwise runs on Kore Cloud); the
            // Kore app writes it itself while it is open.
            ConnectorSync.shared.holds = { [weak self] in self?.koreAppRunning ?? false }
            Routines.shared.holds = { [weak self] in self?.koreAppRunning ?? false }
            Routines.shared.announce = { [weak self] text, failed in self?.notify(text, failed: failed) }
            GitBackup.shared.holds = { [weak self] in self?.koreAppRunning ?? false }
            CaptureImport.shared.holds = { [weak self] in self?.koreAppRunning ?? false }
            AgentIndex.shared.holds = { [weak self] in self?.koreAppRunning ?? false }
            if !Self.isPreviewRun {
                ConnectorSync.shared.attach(store)
                Routines.shared.attach(store)
                GitBackup.shared.attach(store)
                // A vault opened for one launch (`-KoreVaultPath`, the flow
                // tests) drains its inbox but never takes the browser's captures.
                CaptureImport.shared.attach(store, takesBrowserCaptures: !Self.isHarnessRun)
                AgentIndex.shared.attach(store)
                Task { await AgentModel.shared.update() }
                if !Self.isHarnessRun { AgentLinks.refresh(vault: store.vault.root) }
                RemoteAccess.shared.attach(store.vault.root)
                MacSemantic.update(store)
                AssetOCR.watch(store.vault.root)
                // The Kore app kept this vault's chats in its index: brought over once.
                TauriChats.importOnce(root: store.vault.root, into: chat.history)
            }
        }
    }

    // MARK: Kore Cloud

    /// Synthetic runs must not connect the test vault to personal accounts.
    static let isPreviewRun = ProcessInfo.processInfo.arguments.contains {
        $0 == "-KoreSnapshot" || $0 == "-KoreBench"
    }

    /// A run a test or a script started on a vault of its own: it leaves what
    /// this Mac's agents use as it is.
    static let isHarnessRun = ProcessInfo.processInfo.arguments.contains("-KoreVaultPath")

    static let koreAppID = "app.kore.desktop"

    /// Syncs when this Mac is paired and the Kore app is not open; called on
    /// launch and when Kore opens or quits.
    func resumeCloud() {
        koreAppRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: Self.koreAppID).isEmpty
        // Pages the extension saved while the Kore app held the inbox.
        CaptureImport.shared.run()
        guard !Self.isPreviewRun, let cloud, cloud.connected else { return }
        if koreAppRunning { cloud.suspend() } else { cloud.resume() }
        // An older Worker is brought up first, while the Kore app runs too:
        // its own Worker stops at its last release. The layout goes after it
        // (before 0.9.6 it has nowhere to go); while the Kore app runs it
        // publishes the layout itself.
        if let store {
            let vault = store.vault, client = cloud.client, publish = !koreAppRunning
            Task { @MainActor in
                await KoreCloudSetup.refreshWorkerIfOlder(vault: vault)
                if publish { LayoutPublisher.shared.publish(vault, to: client) }
            }
        }
    }

    private var watchers: [NSObjectProtocol] = []

    /// Follows the Kore app opening and quitting, and this app coming forward.
    func watchKoreApp() {
        guard watchers.isEmpty else { return }
        watchers.append(KoreCloudSetup.refreshOnActivation(vault: { [weak self] in Self.isPreviewRun ? nil : self?.store?.vault }))
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            watchers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == MacSession.koreAppID else { return }
                MainActor.assumeIsolated { self?.resumeCloud() }
            })
        }
    }

    func chooseVault() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Open vault"
        panel.message = "Pick the folder of Markdown notes to open. Obsidian vaults open as they are."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard acceptsICloud(url) else { return chooseVault() }
        open(url)
    }

    /// Kore Cloud and iCloud Drive never carry the same vault (Mario,
    /// 2026-12-13): false when the person would rather pick another folder.
    func acceptsICloud(_ folder: URL) -> Bool {
        guard KoreCloudSync.isOn, KoreCloudSync.isICloud(folder.standardizedFileURL.path) else { return true }
        let alert = NSAlert()
        alert.messageText = "This folder is in iCloud Drive"
        alert.informativeText = "Kore Cloud syncs a folder on this Mac only, never one in iCloud Drive. You can open it, but it won't sync with Kore Cloud."
        alert.addButton(withTitle: "Choose another folder")
        alert.addButton(withTitle: "Open without sync")
        return alert.runModal() != .alertFirstButtonReturn
    }

    /// Settings > Vault > Search: the list read from the files again and
    /// squared with the disk, then Spotlight told what moved. Notes are
    /// never changed.
    func rebuildIndex() async {
        guard let store else { return }
        await store.load()
        await watcher?.reconcile()
        MacSemantic.update(store)
    }

    func closeVault() {
        agents.detach()
        watcher?.stop()
        watcher = nil
        cloud?.suspend()
        cloud = nil
        store = nil
        UserDefaults.standard.removeObject(forKey: Self.vaultKey)
    }

    // MARK: Navigation

    @ObservationIgnored let graphWalk = GraphWalk()
    @ObservationIgnored let vaultMaps = VaultMaps()

    func go(_ next: MacRoute) {
        guard next != route else { return }
        if next == .chat { openChat(on: route) }
        visit(next)
    }

    private func visit(_ next: MacRoute) {
        guard next != route else { return }
        ActionSignpost.begin(next.signpost)
        // The day the caret was in belongs to the daily page being left.
        if next.isDaily { streamPath = nil }
        shownViews[tabs[active].focus]?[next] = nil
        tabs[active].visit(next)
        if case .note(let path) = next { store?.recordOpen(path) }
    }

    /// A type's page, on one of its views.
    func go(_ next: MacRoute, on view: String) {
        go(next)
        showView(view, on: next, in: nil)
    }

    /// The view each pane shows of a type, until the type is opened again.
    private var shownViews: [MacPane.ID: [MacRoute: String]] = [:]

    func shownView(on page: MacRoute, in pane: MacPane.ID?) -> String? { shownViews[pane ?? tabs[active].focus]?[page] }

    func showView(_ view: String, on page: MacRoute, in pane: MacPane.ID?) {
        shownViews[pane ?? tabs[active].focus, default: [:]][page] = view
    }

    var canGoBack: Bool { !tabs[active].back.isEmpty }
    var canGoForward: Bool { !tabs[active].forward.isEmpty }

    func goBack(_ steps: Int = 1) {
        guard steps > 0, let previous = tabs[active].back.dropLast(steps - 1).last else { return }
        ActionSignpost.begin(previous.signpost)
        tabs[active].goBack(steps)
    }

    func goForward(_ steps: Int = 1) {
        guard steps > 0, let next = tabs[active].forward.dropLast(steps - 1).last else { return }
        ActionSignpost.begin(next.signpost)
        tabs[active].goForward(steps)
    }

    /// Opens the focused note's (or day's) similar notes in the split beside it.
    func showSimilar() {
        if let path = notePath(of: route) { openToTheRight(.similar(path)) }
    }

    /// ••• > Version history (⌥⌘H): the note's versions over its page, in
    /// the pane showing it; again closes them.
    func toggleHistory() {
        historyPath = historyPath == nil ? notePath(of: route) : nil
    }

    /// The notes on screen beside the chat in the active split tab, in the
    /// order the tab tiles them. Empty when the chat is not in a split.
    var splitNotePaths: [String] {
        guard tabs.indices.contains(active) else { return [] }
        var seen = Set<String>()
        return tabs[active].besideChat.compactMap(notePath(of:)).filter { seen.insert($0).inserted }
    }

    /// The note Chat was opened on, nil from a page that is no note. It stays
    /// the chat's until Chat is opened again; a chat put in another pane, over
    /// or beside a page, was not opened on what that pane showed.
    private(set) var chatNote: String?

    /// Chat opens on `page`: its note rides along, also one taken off before.
    private func openChat(on page: MacRoute?) {
        chatNote = page.flatMap(writtenPath(on:))
        if let chatNote { chat.leftOut.remove(chatNote) }
    }

    /// The notes open around the chat on screen, which reads them as context:
    /// the one it was opened on, then those in its split.
    var chatNotePaths: [String] {
        guard tabs.indices.contains(active), tabs[active].pane(showing: .chat) != nil else { return [] }
        let split = splitNotePaths
        guard let chatNote, !split.contains(chatNote) else { return split }
        return [chatNote] + split
    }

    /// The note a page is: the note itself, or the day's note (written or not).
    func notePath(of route: MacRoute) -> String? {
        switch route {
        case .note(let path): path
        case .today: store?.daily.path(for: clock.today)
        case .day(let day): store?.daily.path(for: day)
        default: nil
        }
    }

    /// A note's versions, opened on one Git commit.
    func showHistory(of path: String, at commit: String?) {
        go(.note(path))
        historyCommit = commit
        historyPath = path
    }

    // MARK: Panes

    /// A pane takes the focus (a click or a key in it): the sidebar, back
    /// and forward and ⌘W follow it.
    func focusPane(_ pane: MacPane.ID) { tabs[active].focus(pane) }

    /// Whether the focused pane has one beside it on `side`.
    func hasPane(toward side: PaneTree.Side) -> Bool { tabs[active].neighbour(toward: side) != nil }

    /// ⌥⌘ and an arrow: the pane on that side takes the focus and the keys.
    func focusPane(toward side: PaneTree.Side) {
        guard let next = tabs[active].focusNeighbour(toward: side) else { return }
        Self.find(PaneArea.self, in: NSApp.mainWindow?.contentView)?.giveKeys(to: next)
    }

    enum FindStep { case open, next, previous }

    /// Edit > Find: in the note that has the keys, else the one Find's bar is
    /// on, else the focused pane's. Next and Previous with the bar closed
    /// open it on the words looked for last.
    func find(_ step: FindStep) {
        guard !isCovered else { return }
        let window = NSApp.mainWindow
        // A note's own window has no panes: all of it is the page.
        let page: NSView? = Self.find(PaneArea.self, in: window?.contentView)?.focusedBox ?? window?.contentView
        let held = (window?.firstResponder as? NSView)?.enclosingScrollView?.documentView as? MacNoteTextView
        let searched = noteFind?.session?.textView.flatMap { text in page.map(text.isDescendant(of:)) == true ? text : nil }
        guard let editor = (held ?? searched ?? Self.find(MacNoteTextView.self, in: page))?.session else { return NSSound.beep() }
        if noteFind?.session !== editor {
            noteFind?.close(returnKeys: false)
            noteFind = NoteFind(editor)
        }
        switch step {
        case .open: noteFind?.focusRequest += 1
        case .next: noteFind?.step(forward: true)
        case .previous: noteFind?.step(forward: false)
        }
    }

    /// `next` in one pane of the tab in front, which takes the focus.
    /// Goes to `next` in the pane that asked for it while it showed `page`:
    /// nothing when the person has moved on meanwhile.
    func go(_ next: MacRoute, in pane: MacPane.ID?, from page: MacRoute) {
        guard let pane else { return route == page ? go(next) : () }
        guard tabs[active].panes.contains(where: { $0.id == pane && $0.route == page }) else { return }
        go(next, in: pane)
    }

    /// The page `pane` shows now; without one, the page in use.
    func route(in pane: MacPane.ID?) -> MacRoute {
        guard let pane else { return route }
        return tabs.lazy.compactMap { $0.pane(pane) }.first?.route ?? route
    }

    func go(_ next: MacRoute, in pane: MacPane.ID?) {
        guard let pane else { return go(next) }
        focusPane(pane)
        if next == .chat, next != route { openChat(on: nil) }
        visit(next)
    }

    /// ⌥⌘\ and ⌥⌘⇧\, and the pane menu: a new pane beside the focused one,
    /// on the launcher unless a page is given.
    func split(_ side: PaneTree.Side, route: MacRoute = .launcher, from pane: MacPane.ID? = nil) {
        let target = pane ?? tabs[active].focus
        guard fits(side, beside: target) else {
            if route == .launcher { NSSound.beep() } else { newTab(route) }
            return
        }
        ActionSignpost.begin("paneSplit")
        if route == .chat { openChat(on: nil) }
        tabs[active].split(target, side: side, route: route)
        if case .note(let path) = route { store?.recordOpen(path) }
    }

    /// Whether the window is wide enough for one more pane there.
    func fits(_ side: PaneTree.Side, beside pane: MacPane.ID) -> Bool {
        guard let area = Self.find(PaneArea.self, in: NSApp.mainWindow?.contentView) else { return true }
        return PaneArea.fits(tabs[active].tree, splitting: pane, side: side, in: area.bounds)
    }

    /// A click on a row that opens a page: with ⌘ held it opens to the right.
    func open(_ route: MacRoute) {
        if NSEvent.modifierFlags.contains(.command) { openToTheRight(route) } else { go(route) }
    }

    /// ⌘-click and "Open to the Right": the pane already showing the page
    /// takes the focus; else the pane on the right shows it; else a new pane
    /// opens there (Tauri's openInPane).
    func openToTheRight(_ route: MacRoute) {
        let tab = tabs[active]
        if let holder = tab.pane(showing: route) {
            if tab.isSplit { focusPane(holder) } else { split(.right, route: route) }
            return
        }
        if let beside = tab.tree.neighbour(of: tab.focus, toward: .right) {
            go(route, in: beside)
        } else {
            split(.right, route: route)
        }
    }

    func closePane(_ pane: MacPane.ID) { tabs[active].remove(pane) }

    func toggleZoom(_ pane: MacPane.ID? = nil) { tabs[active].toggleZoom(pane ?? tabs[active].focus) }

    /// The page the focus went to shows, not under another pane zoomed over it.
    func uncoverFocus() { tabs[active].uncoverFocus() }

    func swapPane(_ pane: MacPane.ID) { tabs[active].swap(pane) }

    func movePane(_ pane: MacPane.ID, to target: MacPane.ID, side: PaneTree.Side) {
        tabs[active].move(pane, to: target, side: side)
    }

    /// A tab dragged from the strip or the sidebar onto the tab in front
    /// (Tauri's dropPage): its middle shows the page in that pane; an edge
    /// opens it beside, and the tab joins the split. `target` is a pane, or
    /// the split's root for its whole edge. A split never goes inside a pane.
    func drop(tab: MacTab.ID, on target: UUID, zone: PaneZone) {
        guard let from = tabs.firstIndex(where: { $0.id == tab }), !tabs[from].isSplit else { return }
        let page = tabs[from].panes[0]
        let front = tabs[active]
        switch zone {
        case .middle:
            guard from != active, front.pane(target) != nil else { return }
            go(page.route, in: target)
        case .side(let side):
            if from == active {
                // The page on screen gets an empty pane beside it.
                split(side, from: target)
            } else if let holder = front.pane(showing: page.route) {
                // One page shows in one place: its pane takes the focus instead.
                focusPane(holder)
            } else {
                ActionSignpost.begin("paneSplit")
                tabs[active].adopt(page, at: target, side: side)
                let shown = tabs[active].id
                tabs.remove(at: from)
                active = tabs.firstIndex { $0.id == shown } ?? 0
            }
        }
    }

    /// A pane leaves its split for a tab of its own, right after the split.
    func movePaneToTab(_ pane: MacPane.ID) {
        guard let moved = tabs[active].pane(pane), tabs[active].remove(pane) else { return }
        tabs.insert(MacTab(pane: moved), at: active + 1)
        active += 1
        gatherPinned()
    }

    func resizeSplit(_ split: UUID, to sizes: [CGFloat]) { tabs[active].resize(split, to: sizes) }
    func equalizePanes() { tabs[active].equalize() }

    // MARK: Tabs

    /// ⌥⌘T: a new tab on Today, after the one in front.
    func newTab(_ route: MacRoute = .today) {
        ActionSignpost.begin("tabNew")
        if route == .chat, self.route != .chat { openChat(on: self.route) }
        tabs.insert(MacTab(route: route), at: active + 1)
        active += 1
        gatherPinned()
    }

    /// Every tab on `old` is on `next`, going back and forward too.
    func replace(_ old: MacRoute, with next: MacRoute) {
        show(openTabs.turned { $0 == old ? next : $0 })
    }

    /// ⌃Tab / ⌃⇧Tab: the next or previous tab, wrapping round.
    func stepTab(_ by: Int) {
        guard !tabs.isEmpty else { return }
        select(tabs[(active + by + tabs.count) % tabs.count].id)
    }

    func select(_ tab: MacTab.ID) {
        if let i = tabs.firstIndex(where: { $0.id == tab }), i != active { ActionSignpost.begin("tabSwitch"); active = i }
    }

    /// ⌥⌘1–⌥⌘8: the tab in that place; ⌥⌘9: the last one, as in Safari.
    func selectTab(number: Int) {
        guard !tabs.isEmpty else { return }
        let i = number == 9 ? tabs.count - 1 : number - 1
        if tabs.indices.contains(i) { select(tabs[i].id) }
    }

    /// The number ⌥⌘ jumps to the tab at `index` with, nil past the eighth
    /// unless it is the last (⌘9).
    func tabNumber(at index: Int) -> Int? {
        if index < 8 { return index + 1 }
        return index == tabs.count - 1 ? 9 : nil
    }

    // MARK: Pages of what moved or was deleted (PageDepartures)

    /// What left its path while the app is open, in order: its built pages
    /// are thrown away (`KeptPages`), and a note's own window follows it or
    /// closes.
    private(set) var departures: [Departure] = []

    var openTabs: OpenTabs { OpenTabs(tabs: tabs, active: active) }

    /// Every pane, Back, Forward and Reopen follow what moved and leave what
    /// was deleted: a page never stays on a path with nothing there.
    func apply(_ left: [Departure]) {
        guard !left.isEmpty else { return }
        EditorSession.apply(left) { store?.daily.date(of: $0) != nil }
        let next = { (route: MacRoute) in route.after(left) }
        show(openTabs.turned(next))
        let closed = { (closed: ClosedTab) in closed.tab.turned(next).map { ClosedTab(tab: $0, index: closed.index) } }
        closedTabs = closedTabs.compactMap(closed)
        justClosed = justClosed.flatMap(closed)
        historyPath = historyPath.flatMap { next(.note($0))?.path }
        chatNote = chatNote.flatMap { next(.note($0))?.path }
        if next(.note(livePath)) == nil {
            livePath = ""
            liveText = ""
        }
        departures += left
    }

    /// Undo: the tabs as they stood `before`, unless they changed since they
    /// were left as `after`. False when they had.
    func comeBack(to before: OpenTabs, from after: OpenTabs) -> Bool {
        guard openTabs == after else { return false }
        show(before)
        return true
    }

    private func show(_ open: OpenTabs) {
        guard open != openTabs else { return }
        tabs = open.tabs
        active = open.active
    }

    // MARK: Reopening closed tabs

    /// A tab that was closed, where it stood: ⇧⌘T puts it back.
    struct ClosedTab: Identifiable, Equatable {
        let tab: MacTab
        let index: Int
        var id: MacTab.ID { tab.id }
    }

    /// The last tabs closed, newest last; ten are kept (Rex: a close can be undone).
    private(set) var closedTabs: [ClosedTab] = []
    /// The one just closed, named in the "Reopen" pill for a few seconds.
    private(set) var justClosed: ClosedTab?

    private func remember(_ tab: MacTab, at index: Int) {
        let closed = ClosedTab(tab: tab, index: index)
        closedTabs.append(closed)
        if closedTabs.count > 10 { closedTabs.removeFirst(closedTabs.count - 10) }
        justClosed = closed
    }

    /// A short notice at the foot of the page (Tauri's toast): "Chat
    /// copied", "Could not save…". A newer one replaces it; it leaves alone.
    /// One that can be taken back offers Undo, and stays longer.
    struct Notice: Equatable, Identifiable {
        let id = UUID()
        let text: String
        var failed = false
        var offer: Offer?

        /// What can follow, in the pill's button.
        struct Offer {
            let title: String
            var key: String?
            let run: @MainActor () -> Void

            static func undo(_ run: @escaping @MainActor () -> Void) -> Offer { .init(title: "Undo", key: "⌘Z", run: run) }
            static func again(_ run: @escaping @MainActor () -> Void) -> Offer { .init(title: "Try again", run: run) }
        }

        static func == (a: Notice, b: Notice) -> Bool { a.id == b.id }
    }

    private(set) var notice: Notice?

    /// The AI app asking to use the notes, while its dialog is open.
    var approving: ApprovalLink?

    /// `seconds`: how long it stays; by default 8 with something to press, 5 for a failure, 2.5 for a result.
    @discardableResult
    func notify(_ text: String, failed: Bool = false, seconds: Double? = nil, undo: (@MainActor () -> Void)? = nil) -> Notice.ID {
        notify(text, failed: failed, seconds: seconds, offer: undo.map(Notice.Offer.undo))
    }

    /// The same with a choice of its own. Apart from the one above: with two
    /// closures there, a trailing one would mean the last, not Undo.
    @discardableResult
    func notify(_ text: String, failed: Bool = false, seconds: Double? = nil, offer: Notice.Offer?) -> Notice.ID {
        if failed { print("[kore-mac] notice \(text)") }
        let notice = Notice(text: text, failed: failed, offer: offer)
        self.notice = notice
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds ?? (offer != nil ? 8 : failed ? 5 : 2.5)))
            self?.forgetNotice(notice.id)
        }
        return notice.id
    }

    /// What the notice told of is past; a newer notice stays.
    func forgetNotice(_ id: Notice.ID) {
        if notice?.id == id { notice = nil }
    }

    /// The notice's button: it goes, and what it offers is done.
    func takeOffer() {
        let offer = notice?.offer
        notice = nil
        offer?.run()
    }

    /// The pill's time is up, or it was dismissed.
    func forgetJustClosed(_ id: MacTab.ID) {
        if justClosed?.id == id { justClosed = nil }
    }

    /// ⇧⌘T: the last tab closed comes back to its place, with its pages and
    /// history; the note keeps where it was read, as every note does.
    func reopenClosedTab() {
        guard let closed = closedTabs.popLast() else { return }
        ActionSignpost.begin("tabReopen")
        justClosed = nil
        // The lone Today tab a last close left behind gives way to it.
        if tabs.count == 1, tabs[0].isUntouchedToday {
            tabs[0] = closed.tab
            active = 0
            return
        }
        let at = min(closed.index, tabs.count)
        tabs.insert(closed.tab, at: at)
        active = at
        gatherPinned()
    }

    /// ⌘W: the last tab never closes, it goes back to Today.
    func close(_ tab: MacTab.ID) {
        guard let i = tabs.firstIndex(where: { $0.id == tab }) else { return }
        // Closing the lone, untouched Today changes nothing: nothing to reopen.
        if tabs.count == 1, tabs[0].isUntouchedToday { return }
        remember(tabs[i], at: i)
        guard tabs.count > 1 else { tabs[0] = MacTab(route: .today); return }
        tabs.remove(at: i)
        if active >= tabs.count || i < active { active = max(0, active - 1) }
    }

    /// ⌘W: the focused pane of a split, else the tab.
    func closeActiveTab() {
        if tabs[active].isSplit { closePane(tabs[active].focus) } else { close(tabs[active].id) }
    }

    /// A tab dragged onto another in the sidebar's Tabs shelf takes its place;
    /// the tab in front stays in front.
    func moveTab(_ tab: MacTab.ID, to target: MacTab.ID) {
        guard tab != target, let from = tabs.firstIndex(where: { $0.id == tab }),
              let to = tabs.firstIndex(where: { $0.id == target }) else { return }
        let front = tabs[active].id
        tabs.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        active = tabs.firstIndex(where: { $0.id == front }) ?? 0
        gatherPinned()
    }

    /// Pins the tab, or lets it go; pinned tabs lead the strip.
    func togglePin(_ tab: MacTab.ID) {
        guard let i = tabs.firstIndex(where: { $0.id == tab }) else { return }
        tabs[i].isPinned.toggle()
        gatherPinned()
    }

    /// Pinned tabs first, each group in its own order; the tab in front stays in front.
    private func gatherPinned() {
        let ordered = tabs.filter(\.isPinned) + tabs.filter { !$0.isPinned }
        guard ordered.map(\.id) != tabs.map(\.id) else { return }
        let front = tabs[active].id
        tabs = ordered
        active = tabs.firstIndex { $0.id == front } ?? 0
    }

    /// The tabs "Close other tabs", "Close to the right" and "Close all" take: never a pinned one.
    func closable(besides tab: MacTab.ID) -> [MacTab] { tabs.filter { $0.id != tab && !$0.isPinned } }
    func closable(rightOf tab: MacTab.ID) -> [MacTab] {
        guard let i = tabs.firstIndex(where: { $0.id == tab }) else { return [] }
        return tabs[(i + 1)...].filter { !$0.isPinned }
    }
    var closable: [MacTab] { tabs.filter { !$0.isPinned } }

    /// Closes several tabs at once. `next` comes to the front when the one in
    /// front goes; with no tab left the window goes back to Today.
    func close(_ closing: [MacTab], then next: MacTab.ID? = nil) {
        let gone = Set(closing.map(\.id))
        guard !gone.isEmpty else { return }
        let front = gone.contains(tabs[active].id) ? next : tabs[active].id
        // Each comes back with ⇧⌘T, in its old place, left to right.
        for (i, closed) in tabs.enumerated().reversed() where gone.contains(closed.id) { remember(closed, at: i) }
        let kept = tabs.filter { !gone.contains($0.id) }
        tabs = kept.isEmpty ? [MacTab(route: .today)] : kept
        active = tabs.firstIndex { $0.id == front } ?? 0
    }

    /// The label a tab shows: Tauri's titles (Daily notes, All notes, the
    /// note's title, the folder's name).
    func title(of route: MacRoute) -> String {
        switch route {
        case .today: "Daily notes"
        case .day(let day): day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        case .allNotes: "All notes"
        case .tasks: "Tasks"
        case .graph: "Graph"
        case .graphPart(let part): "Graph · " + vaultMaps.title(of: part, in: store)
        case .localGraph(let path): "Graph · " + (store?.note(at: path)?.displayTitle
            ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension)
        case .similar(let path): "Similar · " + (store?.note(at: path)?.displayTitle
            ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension)
        case .chat: chat.current.title
        case .note(let path): store?.note(at: path)?.displayTitle
            ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        case .folder(let folder): (folder as NSString).lastPathComponent
        case .type(let key): store?.type(key)?.name ?? "#\(key)"
        case .tag(let tag): "#\(tag)"
        case .canvases: "Canvases"
        case .livePages: "Live pages"
        case .canvas(let path): CanvasDocument.displayName(path)
        case .memory: "Memory"
        case .insights: "Insights"
        case .activity: "Activity"
        case .trash: "Recently deleted"
        case .base(let path, _): path.isEmpty ? "Bases" : BaseFile.displayName(path)
        case .file(let path): store?.pages.entry(path)?.name ?? (path as NSString).lastPathComponent
        case .outside(let path): (path as NSString).lastPathComponent
        case .library(_, let path): Library.title(path)
        case .browser: MacBrowser.shared.title.isEmpty ? "Browser" : MacBrowser.shared.title
        case .launcher: "New pane"
        }
    }

    /// Opens a `[[link]]` target: a note by title, path or alias; a date
    /// opens that day; a name with no note makes one (Kore's create-on-click).
    /// A `[[link]]`'s target without its label (`name`, `#fragment` kept) and
    /// without its fragment too (`bare`, the note or file it names).
    static func linkName(_ target: String) -> (name: String, bare: String) {
        let name = target.split(separator: "|", maxSplits: 1).first.map(String.init) ?? target
        return (name, name.split(separator: "#", maxSplits: 1).first.map(String.init) ?? name)
    }

    /// The page the link is in stays: what it names opens in another tab, or
    /// beside it (`LinkPlace`). A link that opens later than its click says
    /// where the click meant (`place`).
    func openLink(_ target: String, in clicked: LinkPlace? = nil) {
        guard let store else { return }
        let place = clicked ?? LinkPlace.clicked
        let (name, bare) = Self.linkName(target)
        // `[[#Heading]]`: a line of the note in front.
        if bare.isEmpty {
            if case .note(let path) = route, let fragment = BlockIds.fragment(of: name) { land(on: .fragment(fragment), in: path) }
            return
        }
        if let day = Self.dayFormatter.date(from: bare) { follow(.on(day), in: place); return }
        if openFile(bare, in: place) { return }
        if let match = linkedNote(bare) {
            follow(.note(match.path), in: place)
            if let fragment = BlockIds.fragment(of: name) { land(on: .fragment(fragment), in: match.path) }
            return
        }
        if (bare as NSString).pathExtension.lowercased() == "pdf" {
            // A vault's file names are read in the background: until they are, a miss means nothing.
            let from = route
            AttachmentNames.shared.whenRead(store.vault.root) { [weak self] in
                guard let self, self.store === store, self.route == from, !self.openFile(bare, in: place) else { return }
                self.notify("PDF not found", failed: true)
            }
            return
        }
        if let made = store.createLinkedNote(bare) { follow(.note(made.path), in: place) }
    }

    /// Opens a note at a place of its text; ⌘-click opens it to the right.
    func show(_ path: String, at offset: Int?) {
        open(store?.daily.date(of: path).map(MacRoute.on) ?? .note(path))
        if let offset { land(on: .offset(offset), in: path) }
    }

    /// A place in the note a link or a quote opens: an editor already showing
    /// that note goes there now, one still loading takes it when it has
    /// (`takeLanding`).
    private func land(on spot: NoteSpot, in path: String) {
        landing = (path, spot)
        NotificationCenter.default.post(name: .koreRevealOffset, object: path, userInfo: ["spot": spot])
    }

    /// A live page in the pane `page` shows the note at `path`, at `offset`
    /// in its text, beside itself; the note's pane, when it stands there. To
    /// `follow` is to change the note in the pane it showed one in before
    /// (`shown`): the page keeps the keys, and Back is not filled with every
    /// note passed over.
    func showNote(_ path: String, at offset: Int, beside page: MacPane.ID, in shown: MacPane.ID?, follow: Bool) -> MacPane.ID? {
        if follow {
            guard let shown, case .note(let open)? = tabs[active].pane(shown)?.route else { return nil }
            if open != path { tabs[active].replace(.note(path), in: shown) }
        } else {
            focusPane(page)
            openToTheRight(.note(path))
            store?.recordOpen(path)
        }
        land(on: .offset(offset), in: path)
        let tab = tabs[active]
        return tab.pane(page) == nil ? nil : tab.pane(showing: .note(path))
    }

    /// The place left for the note at `path`, taken once.
    func takeLanding(for path: String) -> NoteSpot? {
        guard let pending = landing, pending.path == path else { return nil }
        landing = nil
        return pending.spot
    }

    @ObservationIgnored private let linkLookup = NoteLinkLookup()

    /// The note a `[[link]]` names (title, path, file name or alias), if any.
    func linkedNote(_ target: String) -> NoteSummary? {
        guard let store else { return nil }
        return linkLookup.note(Self.linkName(target).bare.lowercased(), in: store)
    }

    /// A link to a file that is not a note: a canvas opens as a board, a PDF,
    /// web page or picture as a page of its own, anything else in its own app.
    /// False when the target is no such file.
    func openFile(_ target: String, in place: LinkPlace = .here) -> Bool {
        guard let store else { return false }
        // `[[Projects.base#Board]]` names a base's view.
        let parts = target.split(separator: "#", maxSplits: 1).map(String.init)
        let file = parts.first ?? target
        let ext = (file as NSString).pathExtension.lowercased()
        guard !ext.isEmpty, ext != "md", let url = store.vault.attachmentURL(file) else { return false }
        let root = store.vault.root.standardizedFileURL.path
        let path = String(url.standardizedFileURL.path.dropFirst(root.count + 1))
        if let page = Self.page(of: path, view: parts.count > 1 ? parts[1] : nil) { follow(page, in: place) } else { NSWorkspace.shared.open(url) }
        return true
    }

    /// The page that shows the vault's file at `path`; nil when Kore has none.
    static func page(of path: String, view: String? = nil) -> MacRoute? {
        let ext = (path as NSString).pathExtension.lowercased()
        if ext == "md" { return .note(path) }
        return switch VaultFile.Kind(extension: ext) {
        case .canvas: .canvas(path)
        case .base: .base(path, view)
        case .pdf, .web, .image: .file(path)
        default: nil
        }
    }

    /// A row of a notes list: a note opens as a note, a day as its day, a file as its page.
    func openPath(_ path: String) {
        if !openFile(path) { open(notePage(at: path)) }
    }

    /// The page of the note at `path`: a daily note's is its day.
    func notePage(at path: String) -> MacRoute {
        store?.dailyDate(of: path).map(MacRoute.on) ?? .note(path)
    }

    /// ⌥⌘← and ⌥⌘→ on a day page.
    func stepDay(_ days: Int) {
        let current: Date
        switch route {
        case .today: current = clock.today
        case .day(let d): current = d
        default: return
        }
        let next = Calendar.current.date(byAdding: .day, value: days, to: current) ?? current
        go(.on(next))
    }

    /// On the continuous daily page, the day the caret was last in: the page
    /// is one route whichever day is being written.
    @ObservationIgnored var streamPath: String?

    /// The note a page's actions are about: on the continuous daily page the
    /// day being written, anywhere else the page's own.
    func writtenPath(on route: MacRoute) -> String? {
        let writing = route.isDaily && DailyLayoutPref.current == .stream ? streamPath : nil
        return writing ?? notePath(of: route)
    }

    /// The file or folder a page is kept in.
    func fileURL(of route: MacRoute) -> URL? {
        guard let root = store?.vault.root else { return nil }
        switch route {
        case .note(let path), .canvas(let path), .file(let path), .base(let path, _): return root.appendingPathComponent(path)
        case .outside(let path): return URL(fileURLWithPath: path)
        case .folder(let folder): return root.appendingPathComponent(folder, isDirectory: true)
        default: return nil
        }
    }

    /// Help > Show Logs: the folder a person takes a file from for a bug report.
    func showLogs() {
        if !AppLog.shared.reveal() { notify("Couldn’t open the log folder", failed: true) }
    }

    /// "Summarize note with AI": the ask lands in the chat's composer, ready to
    /// send, naming the note in front. A private note's never does; its text is
    /// read now, not from the index, which can lag a `private: true` just typed.
    func summarizeNote() {
        guard let path = writtenPath(on: route) else { return }
        guard let text = currentText(of: path) else { notify("There is nothing to summarize yet", failed: true); return }
        guard !NoteText.isPrivate(text) else { notify("This note is private: AI never reads it", failed: true); return }
        chatDraft = "Summarize [[\(linkName(of: path))]]"
        go(.chat)
    }

    /// A note's text as it is now: the editor's while it is open, else the
    /// file's; nil when there is no file to read.
    func currentText(of path: String) -> String? {
        livePath == path && !liveText.isEmpty ? liveText : (try? store?.vault.read(path))
    }

    /// What `[[…]]` calls a note: its title, a daily's its date.
    private func linkName(of path: String) -> String {
        store?.note(at: path)?.title ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    func newNote() {
        guard let store, let note = store.newNote() else { return }
        go(.note(note.path))
    }

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    // MARK: URLs (korenativemac://open?path=…, //today, //all, //tasks, and Kore's
    // own grammar: //daily/<date>, //search?q=, //note/<target>, //append, //checkbox, //task?text=; Kore Cloud's sign-in page opens korenative://approve?url=&id=)

    func handle(_ url: URL) {
        if url.isFileURL { return openFromDisk(url) }
        if KoreLink.owns(url) { return open(KoreLink.parse(url)) }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch url.host {
        case "today": go(.today)
        case "all": go(.allNotes)
        case "tasks": go(.tasks)
        case "graph": go(.graph)
        case "chat": go(.chat)
        case "canvases": go(.canvases)
        case "live-pages": go(.livePages)
        case "bases": go(.base("", nil))
        case "memory": go(.memory)
        case "insights": go(.insights)
        case "activity": go(.activity)
        // Kore Cloud's sign-in page asks to let an AI app in.
        case "approve": if let link = ApprovalLink(url) { approving = link }
        case "open":
            if let path = items.first(where: { $0.name == "path" })?.value { go(.note(path)) }
        default: break
        }
    }

    private func open(_ link: KoreLink?) {
        switch link {
        case .daily(let day): go(.day(day))
        case .search(let query):
            openPalette(on: query)
        case .note(let target):
            if let note = linkedNote(target) { go(.note(note.path)) }
        case .capture(let line):
            // The line lands at the end of today's daily, as a typed edit would.
            guard let store else { return }
            let path = store.daily.path(for: .now)
            guard (try? store.vault.append(line, to: path)) != nil else { return }
            store.noteChangedOnDisk(path)
            NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
        case nil: break
        }
    }
}
