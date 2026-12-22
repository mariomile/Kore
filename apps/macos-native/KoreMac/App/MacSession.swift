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
    /// One note's neighbourhood on the map (••• > Local graph).
    case localGraph(String)
    case chat
    case note(String)
    case folder(String)
    case type(String)
    case tag(String)
    case canvases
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
        case .graph: "open.graph"
        case .localGraph: "open.localGraph"
        case .chat: "open.chat"
        case .note: "open.note"
        case .folder: "open.folder"
        case .type: "open.type"
        case .tag: "open.tag"
        case .canvases: "open.canvases"
        case .canvas: "open.canvas"
        case .memory: "open.memory"
        case .insights: "open.insights"
        case .activity: "open.activity"
        case .trash: "open.trash"
        case .base: "open.base"
        case .file: "open.file"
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

    /// The chat (shared with the iPhone's model), kept across pages.
    let chat: ChatController
    var showsQuickOpen = false
    /// What ⌘K opens with typed in (a `search?q=` link), taken once.
    var quickOpenSeed: String?
    /// The What's new sheet, from About Kore or the Help menu.
    var showsWhatsNew = false
    /// This launch is a new version's first: the sidebar shows its update card.
    var justUpdated = false
    /// Help > Keyboard Shortcuts, and the palette's command.
    var showsShortcuts = false
    /// The type editor sheet (Tauri's TagConfigDialog), nil when closed.
    var editingType: EditingType?
    /// The tag being renamed across the vault, nil when that dialog is closed.
    var renamingTag: RenamingTag?
    /// Replace in vault, open with its starting text.
    var replacing: VaultReplaceRequest?
    /// The open Kore dialog, drawn over the whole window (KoreDialog.swift).
    var dialog: KoreDialogItem?
    /// Words a new chat opens with in its composer, unsent (Suggest with AI); the composer takes them.
    var chatDraft: String?
    /// A dialog or Settings lies over the pages: they take no pointer.
    var isCovered: Bool { dialog != nil || showsSettings }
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

    /// Settings (the card over the window) on one page.
    func openSettings(_ page: SettingsSheet.Page) {
        UserDefaults.standard.set(page.rawValue, forKey: SettingsSheet.pageKey)
        showsSettings = true
    }
    /// Daily zoomed out to its month.
    var showsMonth = false {
        didSet { if showsMonth != oldValue { ActionSignpost.begin(showsMonth ? "monthOpen" : "monthClose") } }
    }
    /// The open page's text as typed, read on demand (the ••• menu). No view
    /// observes it: a view that did would redraw on every key.
    @ObservationIgnored var liveText = ""
    /// The text's frontmatter block (`---` to `---`, as written): what the
    /// properties panel reads. It changes only when a property does, so
    /// typing in the body redraws nothing above the text.
    var liveHead = ""
    /// Nothing written in the open page yet (a week's note says so in words).
    /// Observed apart from the text: it changes with the first word only.
    var liveBlank = true
    var livePath = ""
    /// The open note's editor, so property edits and restores go through it.
    @ObservationIgnored weak var liveHandle: EditorHandle?

    /// A keystroke in `path`: only the text changes. The path is set when it
    /// differs, so views that read it alone do not redraw on every key.
    func setLive(_ path: String, _ text: String, _ handle: EditorHandle? = nil) {
        if livePath != path { livePath = path }
        liveText = text
        let head = MacSession.head(of: text)
        if liveHead != head { liveHead = head }
        let blank = MacWeekHeader.isBlank(text)
        if liveBlank != blank { liveBlank = blank }
        if let handle { liveHandle = handle }
    }
    /// The frontmatter block of `text` with its fences, "" when it has none.
    static func head(of text: String) -> String {
        guard text.hasPrefix("---"), let split = NoteFrontmatter.split(text) else { return "" }
        return String(text[..<split.body])
    }
    /// Where a note just opened should land, until its editor has it.
    @ObservationIgnored private var landing: (path: String, place: NoteLanding)?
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

    /// The sidebar's width, dragged at its edge (Tauri's sidebar-resize-handle:
    /// 200 to 800; double-click resets).
    var sidebarWidth = UserDefaults.standard.object(forKey: "kore.mac.sidebarWidth") as? CGFloat ?? MacTokens.sidebarWidth {
        didSet { UserDefaults.standard.set(sidebarWidth, forKey: "kore.mac.sidebarWidth") }
    }

    var showsSidebar = UserDefaults.standard.object(forKey: "kore.mac.sidebar") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(showsSidebar, forKey: "kore.mac.sidebar")
            if showsSidebar != oldValue { ActionSignpost.begin(showsSidebar ? "sidebarOpen" : "sidebarClose") }
        }
    }

    /// Settings > Appearance > Tabs in sidebar (Tauri's `sidebarTabs`): the
    /// open tabs move into the sidebar, leaving the current title in the strip.
    static let sidebarTabsKey = "kore.mac.sidebarTabs"
    var sidebarTabs = UserDefaults.standard.bool(forKey: MacSession.sidebarTabsKey) {
        didSet { UserDefaults.standard.set(sidebarTabs, forKey: Self.sidebarTabsKey) }
    }
    var tabsInSidebar: Bool { showsSidebar && sidebarTabs }

    static let vaultKey = "kore.mac.vaultPath"

    init() {
        // Claude Code joins the models before the chat reads its saved choice.
        HostEngines.all = [ClaudeCodeEngine.host, CodexEngine.host]
        // Deletions go to Kore Cloud as Tauri sends them: only a mass deletion
        // (100 notes, or 20 that are a quarter of the vault) waits for a yes
        // (Mario 2026-12-15, "allineala a Tauri").
        chat = ChatController()
        defer { watchKoreApp(); MacSession.current = self }
        // A new version's first launch shows its card at the sidebar's foot
        // (UpdateCard) until What's new is opened on it.
        justUpdated = WhatsNew.announce() != nil
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-KoreVaultPath"), i + 1 < args.count {
            open(URL(fileURLWithPath: args[i + 1], isDirectory: true), remember: false)
        } else if let path = UserDefaults.standard.string(forKey: Self.vaultKey),
                  FileManager.default.fileExists(atPath: path) {
            open(URL(fileURLWithPath: path, isDirectory: true), remember: false)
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

    private func saveTabs() {
        guard Self.keepsTabs, let key = tabsKey,
              let data = try? JSONEncoder().encode(KeptTabs(tabs: tabs, active: active)) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    var vaultName: String { store?.vault.root.lastPathComponent ?? "Kore" }

    // MARK: Vault

    /// Other apps' writes into the open vault (App/VaultWatcher.swift).
    @ObservationIgnored private var watcher: VaultWatcher?

    func open(_ root: URL, remember: Bool = true) {
        let vaultID = root.standardizedFileURL.path
        let store = VaultStore(vault: Vault(root: root), id: vaultID)
        self.store = store
        // The vault's tabs and splits as the last launch left them (Tauri
        // keeps them: "tabs stay forever"); a first open starts on Today.
        tabsKey = nil
        let kept = Self.keptTabs(for: vaultID)
        tabs = kept?.tabs ?? [MacTab(route: .today)]
        // Another vault's tabs never come back here.
        closedTabs = []
        justClosed = nil
        active = kept?.active ?? 0
        tabsKey = Self.tabsKey(vaultID)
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
        }
        watcher?.stop()
        let watcher = VaultWatcher(store: store)
        self.watcher = watcher
        Task {
            // Sync starts on the list the vault closed with, as the iPhone's
            // launch does: a pull never waits for the check of every file.
            await store.showStored()
            let checked = Task { await store.load() }
            if !store.loaded { await checked.value }
            resumeCloud()
            await checked.value
            watcher.start()
            await watcher.reconcile()
            // Granola and Readwise, the shared runner; the Kore app writes
            // them itself while it is open.
            ConnectorSync.shared.holds = { [weak self] in self?.koreAppRunning ?? false }
            Routines.shared.holds = { [weak self] in self?.koreAppRunning ?? false }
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
                if !Self.isHarnessRun { AgentLinks.refresh(vault: store.vault.root) }
                RemoteAccess.shared.attach(store.vault.root)
                MacSemantic.update(store)
                AssetOCR.watch(store.vault.root)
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
    /// launch, when the app comes forward, and when Kore opens or quits.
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

    /// Follows the Kore app opening and quitting.
    func watchKoreApp() {
        guard watchers.isEmpty else { return }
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
        // Kore Cloud and iCloud Drive never carry the same vault (Mario, 2026-12-13).
        if KoreCloudSync.isOn, KoreCloudSync.isICloud(url.standardizedFileURL.path) {
            let alert = NSAlert()
            alert.messageText = "This folder is in iCloud Drive"
            alert.informativeText = "Kore Cloud syncs a folder on this Mac only, never one in iCloud Drive. You can open it, but it won't sync with Kore Cloud."
            alert.addButton(withTitle: "Choose another folder")
            alert.addButton(withTitle: "Open without sync")
            if alert.runModal() == .alertFirstButtonReturn { return chooseVault() }
        }
        open(url)
    }

    /// Settings > Vault > Search: the list read from the files again and
    /// squared with the disk, then Spotlight told what moved. Notes are
    /// never changed.
    func rebuildIndex() async {
        guard let store else { return }
        await store.load()
        await watcher?.reconcile(force: true)
        MacSemantic.update(store)
    }

    func closeVault() {
        watcher?.stop()
        watcher = nil
        cloud?.suspend()
        cloud = nil
        store = nil
        UserDefaults.standard.removeObject(forKey: Self.vaultKey)
    }

    // MARK: Navigation

    func go(_ next: MacRoute) {
        guard next != route else { return }
        ActionSignpost.begin(next.signpost)
        tabs[active].visit(next)
        if case .note(let path) = next { store?.recordOpen(path) }
    }

    var canGoBack: Bool { !tabs[active].back.isEmpty }
    var canGoForward: Bool { !tabs[active].forward.isEmpty }

    func goBack() {
        guard let previous = tabs[active].back.last else { return }
        ActionSignpost.begin(previous.signpost)
        tabs[active].goBack()
    }

    func goForward() {
        guard let next = tabs[active].forward.last else { return }
        ActionSignpost.begin(next.signpost)
        tabs[active].goForward()
    }

    /// ••• > Version history (⌥⌘H): the note's versions over its page, in
    /// the pane showing it; again closes them.
    func toggleHistory() {
        historyPath = historyPath == nil ? notePath(of: route) : nil
    }

    /// The notes on screen beside the chat in the active split tab, in the
    /// order the tab tiles them: the chat reads them as context (Mario
    /// 2026-12-20). Empty when the chat is not in a split.
    var splitNotePaths: [String] {
        guard tabs.indices.contains(active) else { return [] }
        var seen = Set<String>()
        return tabs[active].besideChat.compactMap(notePath(of:)).filter { seen.insert($0).inserted }
    }

    /// The note a page is: the note itself, or the day's note (written or not).
    func notePath(of route: MacRoute) -> String? {
        switch route {
        case .note(let path): path
        case .today: store?.daily.path(for: Date())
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

    /// `next` in one pane of the tab in front, which takes the focus.
    func go(_ next: MacRoute, in pane: MacPane.ID) {
        focusPane(pane)
        go(next)
    }

    /// ⌥⌘\ and ⌥⌘⇧\, and the pane menu: a new pane beside the focused one,
    /// on the launcher unless a page is given.
    func split(_ side: PaneTree.Side, route: MacRoute = .launcher, from pane: MacPane.ID? = nil) {
        let target = pane ?? tabs[active].focus
        if let area = Self.find(PaneArea.self, in: NSApp.mainWindow?.contentView),
           !PaneArea.fits(tabs[active].tree, splitting: target, side: side, in: area.bounds) {
            if route == .launcher { NSSound.beep() } else { newTab(route) }
            return
        }
        ActionSignpost.begin("paneSplit")
        tabs[active].split(target, side: side, route: route)
        if case .note(let path) = route { store?.recordOpen(path) }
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
    }

    func resizeSplit(_ split: UUID, to sizes: [CGFloat]) { tabs[active].resize(split, to: sizes) }
    func equalizePanes() { tabs[active].equalize() }

    // MARK: Tabs

    /// ⌥⌘T: a new tab on Today, after the one in front.
    func newTab(_ route: MacRoute = .today) {
        ActionSignpost.begin("tabNew")
        tabs.insert(MacTab(route: route), at: active + 1)
        active += 1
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
    struct Notice: Equatable, Identifiable {
        let id = UUID()
        let text: String
        var failed = false
    }

    private(set) var notice: Notice?

    func notify(_ text: String, failed: Bool = false) {
        let notice = Notice(text: text, failed: failed)
        self.notice = notice
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(failed ? 5 : 2.5))
            if self?.notice?.id == notice.id { self?.notice = nil }
        }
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
    }

    /// Keeps one tab and closes the rest.
    func closeOthers(_ tab: MacTab.ID) {
        guard let kept = tabs.first(where: { $0.id == tab }) else { return }
        // Each comes back with ⇧⌘T, in its old place, left to right.
        for (i, closed) in tabs.enumerated().reversed() where closed.id != tab { remember(closed, at: i) }
        tabs = [kept]
        active = 0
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
        case .localGraph(let path): "Graph · " + (store?.note(at: path)?.displayTitle
            ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension)
        case .chat: chat.current.title
        case .note(let path): store?.note(at: path)?.displayTitle
            ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        case .folder(let folder): (folder as NSString).lastPathComponent
        case .type(let key): store?.type(key)?.name ?? key
        case .tag(let tag): "#\(tag)"
        case .canvases: "Canvases"
        case .canvas(let path): CanvasDocument.displayName(path)
        case .memory: "Memory"
        case .insights: "Insights"
        case .activity: "Activity"
        case .trash: "Recently deleted"
        case .base(let path, _): path.isEmpty ? "Bases" : BaseFile.displayName(path)
        case .file(let path): store?.pages.entry(path)?.name ?? (path as NSString).lastPathComponent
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

    func openLink(_ target: String) {
        guard let store else { return }
        let (name, bare) = Self.linkName(target)
        // `[[#Heading]]`: a line of the note in front.
        if bare.isEmpty {
            if case .note(let path) = route, let fragment = BlockIds.fragment(of: name) { land(on: .fragment(fragment), in: path) }
            return
        }
        if let day = Self.dayFormatter.date(from: bare) { go(.day(day)); return }
        if openFile(bare) { return }
        if let match = linkedNote(bare) {
            go(.note(match.path))
            if let fragment = BlockIds.fragment(of: name) { land(on: .fragment(fragment), in: match.path) }
            return
        }
        if let made = store.createLinkedNote(bare) { go(.note(made.path)) }
    }

    /// Where to land in the note at `path`: an editor already showing it
    /// goes there now, one still loading takes it when it has (`takeLanding`).
    private func land(on place: NoteLanding, in path: String) {
        landing = (path, place)
        NotificationCenter.default.post(name: .koreRevealOffset, object: path, userInfo: ["landing": place])
    }

    /// The place left for the note at `path`, taken once.
    func takeLanding(for path: String) -> NoteLanding? {
        guard let pending = landing, pending.path == path else { return nil }
        landing = nil
        return pending.place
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

    /// The note a `[[link]]` names (title, path, file name or alias), if any.
    func linkedNote(_ target: String) -> NoteSummary? {
        guard let store else { return nil }
        let folded = Self.linkName(target).bare.lowercased()
        return store.notes.first { note in
            note.path.lowercased() == folded || note.path.lowercased() == folded + ".md"
                || note.title.lowercased() == folded
                || ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased() == folded
                || note.aliases.contains { $0.lowercased() == folded }
        }
    }

    /// A link to a file that is not a note: a canvas opens as a board, a PDF,
    /// web page or picture as a page of its own, anything else in its own app.
    /// False when the target is no such file.
    func openFile(_ target: String) -> Bool {
        guard let store else { return false }
        // `[[Projects.base#Board]]` names a base's view.
        let parts = target.split(separator: "#", maxSplits: 1).map(String.init)
        let file = parts.first ?? target
        let ext = (file as NSString).pathExtension.lowercased()
        guard !ext.isEmpty, ext != "md", let url = store.vault.attachmentURL(file) else { return false }
        let root = store.vault.root.standardizedFileURL.path
        let path = String(url.standardizedFileURL.path.dropFirst(root.count + 1))
        switch VaultFile.Kind(extension: ext) {
        case .canvas: go(.canvas(path))
        case .base: go(.base(path, parts.count > 1 ? parts[1] : nil))
        case .pdf, .web, .image: go(.file(path))
        default: NSWorkspace.shared.open(url)
        }
        return true
    }

    /// A row of a notes list: a note opens as a note, a file as its page.
    func openPath(_ path: String) {
        if !openFile(path) { open(.note(path)) }
    }

    /// ⌥⌘← and ⌥⌘→ on a day page.
    func stepDay(_ days: Int) {
        let current: Date
        switch route {
        case .today: current = Date()
        case .day(let d): current = d
        default: return
        }
        let next = Calendar.current.date(byAdding: .day, value: days, to: current) ?? current
        go(Calendar.current.isDateInToday(next) ? .today : .day(next))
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
    // own grammar: //daily/<date>, //search?q=, //note/<target>, //append, //checkbox, //task?text=)

    func handle(_ url: URL) {
        if KoreLink.owns(url) { return open(KoreLink.parse(url)) }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch url.host {
        case "today": go(.today)
        case "all": go(.allNotes)
        case "tasks": go(.tasks)
        case "graph": go(.graph)
        case "chat": go(.chat)
        case "canvases": go(.canvases)
        case "bases": go(.base("", nil))
        case "memory": go(.memory)
        case "insights": go(.insights)
        case "activity": go(.activity)
        case "open":
            if let path = items.first(where: { $0.name == "path" })?.value { go(.note(path)) }
        default: break
        }
    }

    private func open(_ link: KoreLink?) {
        switch link {
        case .daily(let day): go(.day(day))
        case .search(let query):
            quickOpenSeed = query
            showsQuickOpen = true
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

/// One pane: the page it shows and the pages behind and ahead of it.
struct MacPane: Identifiable, Equatable, Codable {
    /// Kept with the tab across launches: the tab's tree names panes by it.
    let id: UUID
    private(set) var route: MacRoute
    private(set) var back: [MacRoute] = []
    private(set) var forward: [MacRoute] = []

    init(route: MacRoute) { id = UUID(); self.route = route }

    mutating func visit(_ next: MacRoute) {
        // A new pane's launcher is a way in, not a page to come back to.
        if route != .launcher {
            back.append(route)
            if back.count > 100 { back.removeFirst() }
        }
        forward = []
        route = next
    }

    /// Another page in place of this one, which Back does not return to.
    mutating func replace(_ next: MacRoute) { route = next }

    mutating func goBack() {
        guard let previous = back.popLast() else { return }
        forward.append(route)
        route = previous
    }

    mutating func goForward() {
        guard let next = forward.popLast() else { return }
        back.append(route)
        route = next
    }
}

/// One tab: a page, or a split of panes tiled as `tree` says (Tauri's split
/// tab, Mario 2026-12-17: "lo split è una tab"). Everything that reads or
/// moves "the tab's page" acts on the focused pane, so a tab of one pane is
/// what a tab always was.
struct MacTab: Identifiable, Equatable, Codable {
    let id = UUID()
    /// A tab comes back from the last launch with a new id; its panes keep theirs.
    private enum CodingKeys: String, CodingKey { case panes, tree, focus, zoomed }
    /// Its tree tiles exactly its panes, and it has the pane it focuses.
    var isWhole: Bool { Set(tree.leaves) == Set(panes.map(\.id)) && panes.count == tree.leaves.count && pane(focus) != nil }
    private(set) var panes: [MacPane]
    private(set) var tree: PaneTree
    private(set) var focus: MacPane.ID
    /// The pane zoomed to fill the tab (⌥⌘↩), nil when all show.
    private(set) var zoomed: MacPane.ID?

    init(route: MacRoute) { self.init(pane: MacPane(route: route)) }

    init(pane: MacPane) {
        panes = [pane]
        tree = .pane(pane.id)
        focus = pane.id
    }

    private var focused: Int { panes.firstIndex { $0.id == focus } ?? 0 }
    var route: MacRoute { panes[focused].route }
    var back: [MacRoute] { panes[focused].back }
    var forward: [MacRoute] { panes[focused].forward }
    var isSplit: Bool { panes.count > 1 }
    /// A tab of one pane on Today with no history: what a last close leaves.
    var isUntouchedToday: Bool { !isSplit && route == .today && back.isEmpty && forward.isEmpty }
    /// The panes on screen: all of them, or the zoomed one.
    var shown: [MacPane.ID] { zoomed.map { [$0] } ?? tree.leaves }

    func pane(_ id: MacPane.ID) -> MacPane? { panes.first { $0.id == id } }
    /// The pages on screen beside a chat pane, in the order the tree tiles
    /// them; none when the tab holds no chat or only one pane.
    var besideChat: [MacRoute] {
        guard isSplit, pane(showing: .chat) != nil else { return [] }
        return shown.compactMap { pane($0)?.route }.filter { $0 != .chat }
    }
    /// The pane already showing `route`, if one does.
    func pane(showing route: MacRoute) -> MacPane.ID? { panes.first { $0.route == route }?.id }

    mutating func visit(_ next: MacRoute) { panes[focused].visit(next) }
    mutating func replace(_ next: MacRoute, in pane: MacPane.ID) {
        if let at = panes.firstIndex(where: { $0.id == pane }) { panes[at].replace(next) }
    }
    mutating func goBack() { panes[focused].goBack() }
    mutating func goForward() { panes[focused].goForward() }

    mutating func focus(_ pane: MacPane.ID) {
        if pane != focus, panes.contains(where: { $0.id == pane }) { focus = pane }
    }

    /// Opens `route` in a new pane on `side` of `target` and focuses it.
    @discardableResult
    mutating func split(_ target: MacPane.ID, side: PaneTree.Side, route: MacRoute) -> MacPane.ID {
        let pane = MacPane(route: route)
        adopt(pane, at: target, side: side)
        return pane.id
    }

    /// `pane`, with its history, joins on `side` of `target` (a pane or the
    /// tree's root) and takes the focus.
    mutating func adopt(_ pane: MacPane, at target: UUID, side: PaneTree.Side) {
        panes.append(pane)
        tree = tree.splitting(target, side: side, with: pane.id)
        zoomed = nil
        focus = pane.id
    }

    /// Takes a pane out; the focus goes to the pane beside it. False for the
    /// last pane, which a tab never loses.
    @discardableResult
    mutating func remove(_ pane: MacPane.ID) -> Bool {
        guard isSplit, let rest = tree.removing(pane) else { return false }
        let heir = [PaneTree.Side.left, .right, .top, .bottom].compactMap { tree.neighbour(of: pane, toward: $0) }.first
        tree = rest
        panes.removeAll { $0.id == pane }
        if zoomed == pane { zoomed = nil }
        if focus == pane { focus = heir ?? tree.leaves[0] }
        return true
    }

    mutating func resize(_ split: UUID, to sizes: [CGFloat]) { tree = tree.resizing(split, to: sizes) }
    mutating func equalize() { tree = tree.equalized }

    /// Trades places with the pane beside (right, else left, below, above).
    mutating func swap(_ pane: MacPane.ID) {
        guard zoomed == nil, let other = [PaneTree.Side.right, .left, .bottom, .top]
            .compactMap({ tree.neighbour(of: pane, toward: $0) }).first else { return }
        tree = tree.swapping(pane, other)
    }

    /// A pane picked up by its grip lands on `side` of `target`.
    mutating func move(_ pane: MacPane.ID, to target: MacPane.ID, side: PaneTree.Side) {
        guard pane != target, zoomed == nil, let rest = tree.removing(pane) else { return }
        tree = rest.splitting(target, side: side, with: pane)
        focus = pane
    }

    mutating func toggleZoom(_ pane: MacPane.ID) {
        guard isSplit else { return }
        zoomed = zoomed == pane ? nil : pane
        focus = pane
    }
}
