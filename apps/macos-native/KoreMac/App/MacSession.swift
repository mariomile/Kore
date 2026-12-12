import AppKit
import Observation
import SwiftUI

/// Where the window is: Tauri's routes (apps/desktop/src/routing/route.ts),
/// the subset this build draws.
enum MacRoute: Hashable {
    case today
    case day(Date)
    case allNotes
    case tasks
    case note(String)
    case folder(String)
    case type(String)
    case tag(String)

    /// Today is a day like any other once it is not today any more.
    var isDaily: Bool {
        switch self {
        case .today, .day: true
        default: false
        }
    }

    /// A page the details column describes: a note or a day. Lists have
    /// nothing to add there, so they keep the full width (Tauri's
    /// page-aware right sidebar, #917).
    var hasDetails: Bool {
        switch self {
        case .today, .day, .note: true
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
    private(set) var route: MacRoute = .today
    private var back: [MacRoute] = []
    private var forward: [MacRoute] = []

    var showsInspector = UserDefaults.standard.object(forKey: "kore.mac.inspector") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showsInspector, forKey: "kore.mac.inspector") }
    }
    var showsQuickOpen = false
    /// The open page's text as typed, for the inspector (outline, words).
    var liveText = ""
    var livePath = ""
    var sidebarVisibility: NavigationSplitViewVisibility = .all

    static let vaultKey = "kore.mac.vaultPath"

    init() {
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-KoreVaultPath"), i + 1 < args.count {
            open(URL(fileURLWithPath: args[i + 1], isDirectory: true), remember: false)
        } else if let path = UserDefaults.standard.string(forKey: Self.vaultKey),
                  FileManager.default.fileExists(atPath: path) {
            open(URL(fileURLWithPath: path, isDirectory: true), remember: false)
        }
    }

    var vaultName: String { store?.vault.root.lastPathComponent ?? "Kore" }

    // MARK: Vault

    func open(_ root: URL, remember: Bool = true) {
        let store = VaultStore(vault: Vault(root: root), id: root.standardizedFileURL.path)
        self.store = store
        route = .today
        back = []; forward = []
        if remember { UserDefaults.standard.set(root.path, forKey: Self.vaultKey) }
        Vault.shared?.set(root.path, forKey: VaultLibrary.pathKey)
        Task { await store.load() }
    }

    func chooseVault() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Open vault"
        panel.message = "Pick the folder of Markdown notes to open. Obsidian vaults open as they are."
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func closeVault() {
        store = nil
        UserDefaults.standard.removeObject(forKey: Self.vaultKey)
    }

    // MARK: Navigation

    func go(_ next: MacRoute) {
        guard next != route else { return }
        back.append(route)
        if back.count > 100 { back.removeFirst() }
        forward = []
        route = next
        if case .note(let path) = next { store?.recordOpen(path) }
    }

    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }

    func goBack() {
        guard let previous = back.popLast() else { return }
        forward.append(route)
        route = previous
    }

    func goForward() {
        guard let next = forward.popLast() else { return }
        back.append(route)
        route = next
    }

    /// Opens a `[[link]]` target: a note by title, path or alias; a date
    /// opens that day; a name with no note makes one (Kore's create-on-click).
    func openLink(_ target: String) {
        guard let store else { return }
        let name = target.split(separator: "|", maxSplits: 1).first.map(String.init) ?? target
        let bare = name.split(separator: "#", maxSplits: 1).first.map(String.init) ?? name
        if let day = Self.dayFormatter.date(from: bare) { go(.day(day)); return }
        let folded = bare.lowercased()
        let match = store.notes.first { note in
            note.path.lowercased() == folded || note.path.lowercased() == folded + ".md"
                || note.title.lowercased() == folded
                || ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased() == folded
                || note.aliases.contains { $0.lowercased() == folded }
        }
        if let match { go(.note(match.path)); return }
        if let made = store.createLinkedNote(bare) { go(.note(made.path)) }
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

    // MARK: URLs (korenativemac://open?path=…, //today, //all, //tasks)

    func handle(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch url.host {
        case "today": go(.today)
        case "all": go(.allNotes)
        case "tasks": go(.tasks)
        case "open":
            if let path = items.first(where: { $0.name == "path" })?.value { go(.note(path)) }
        default: break
        }
    }
}
