import AppKit
import Foundation

/// The plumbing that lets the Chrome extension save pages while Kore is
/// closed (Tauri's capture.rs): a pointer file telling `kore-capture-host`
/// which vault to spool into, and the native-messaging manifest every
/// installed Chromium browser reads to start that host. Both are rewritten
/// on every vault open, which also heals an app that moved.
enum CaptureHost {
    /// The name browsers route on; the extension sends to it.
    static let hostName = "app.kore.capture"
    /// The name before the Kore rename: its manifest goes when this one is written.
    static let legacyHostName = "app.reflect.capture"
    static let binaryName = "kore-capture-host"
    /// The unpacked build's id (pinned by `key` in apps/extension/wxt.config.ts),
    /// then the Chrome Web Store listing.
    static let extensionOrigins = [
        "chrome-extension://dlbliojklpickgimjdmjjdnbjdiomjik/",
        "chrome-extension://ccabifmooehighoonjeiololjfofkhkd/",
    ]
    /// Browsers under `~/Library/Application Support` that can hold a
    /// `NativeMessagingHosts/` folder; Arc keeps it under `User Data`.
    static let browserFolders = [
        "Google/Chrome", "Google/Chrome Beta", "Google/Chrome Dev", "Google/Chrome Canary", "Chromium",
        "Microsoft Edge", "BraveSoftware/Brave-Browser", "Vivaldi", "com.operasoftware.Opera", "Arc/User Data",
    ]

    /// `~/Library/Application Support`, where the host reads its pointer
    /// (`kore/capture-pointer.json`, the Kore app's own config folder).
    static var applicationSupport: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    }

    /// The host this app carries, next to its own binary as Tauri stages it.
    static var bundledBinary: URL? {
        Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent(binaryName)
    }

    /// Points the host at `vaultRoot` and registers it with every installed
    /// browser. Without a bundled host the pointer is still written (Kore's
    /// own host keeps working) and the manifests are left as they are.
    static func register(vaultRoot: URL, support: URL? = applicationSupport, host: URL? = bundledBinary) throws {
        guard let support else { return }
        try FileManager.default.createDirectory(at: vaultRoot.appendingPathComponent(CaptureInbox.folder), withIntermediateDirectories: true)
        try write(pointer(vaultRoot), to: support.appendingPathComponent("kore/capture-pointer.json"))
        guard let host, FileManager.default.isExecutableFile(atPath: host.path) else {
            NSLog("Kore: %@ is not in the app; the browsers keep their capture host", binaryName)
            return
        }
        try registerManifests(in: support, host: host)
    }

    /// Versioned, so a later shape reads as a host error, never a wrong vault.
    static func pointer(_ vaultRoot: URL) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["version": 1, "graphRoot": vaultRoot.path], options: [.sortedKeys])) ?? Data()
    }

    static func manifest(host: URL) -> Data {
        let json: [String: Any] = [
            "name": hostName, "description": "Kore link capture", "path": host.path,
            "type": "stdio", "allowed_origins": extensionOrigins,
        ]
        return (try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }

    /// A manifest for each browser that is installed, none for the others.
    /// Returns how many were written.
    @discardableResult
    static func registerManifests(in support: URL, host: URL) throws -> Int {
        let fm = FileManager.default
        var written = 0
        for folder in browserFolders {
            var isFolder: ObjCBool = false
            let browser = support.appendingPathComponent(folder)
            guard fm.fileExists(atPath: browser.path, isDirectory: &isFolder), isFolder.boolValue else { continue }
            let hosts = browser.appendingPathComponent("NativeMessagingHosts")
            try write(manifest(host: host), to: hosts.appendingPathComponent(hostName + ".json"))
            try? fm.removeItem(at: hosts.appendingPathComponent(legacyHostName + ".json"))
            written += 1
        }
        return written
    }

    private static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}

/// Runs the capture inbox for the open vault, then enriches what it saved:
/// once on open (pages saved while Kore was closed), when the host spools
/// one, and when Kore comes to the front. One pass at a time; a request
/// during a pass runs once after it.
@MainActor
final class CaptureImport {
    static let shared = CaptureImport()

    private weak var store: VaultStore?
    private var running = false
    private var again = false
    private var observers: [NSObjectProtocol] = []
    private var registered = false
    /// True while the Kore app is open: it drains the same inbox itself.
    var holds: () -> Bool = { false }

    /// `takesBrowserCaptures`: point the capture host at this vault (Tauri
    /// does on every open); false leaves it where the remembered vault set it.
    func attach(_ store: VaultStore, takesBrowserCaptures: Bool) {
        self.store = store
        registered = !takesBrowserCaptures
        if observers.isEmpty {
            let center = NotificationCenter.default
            observers = [
                center.addObserver(forName: .koreCaptureSpooled, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { CaptureImport.shared.run() }
                },
                center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { CaptureImport.shared.run() }
                },
            ]
        }
        run()
    }

    func run() {
        guard let store, !holds() else { return }
        if !registered {
            // While the Kore app is open the host is its own; once it quits, this app's.
            do { try CaptureHost.register(vaultRoot: store.vault.root) } catch { NSLog("Kore: capture host not registered: %@", "\(error)") }
            registered = true
        }
        guard !running else { again = true; return }
        running = true
        let vault = store.vault
        let sources = CaptureEnrichment.live()
        Task {
            let outcome = await Task.detached(priority: .utility) { CaptureInbox.drain(vault) }.value
            if let stopped = outcome.stopped { NSLog("Kore: capture inbox stopped: %@", stopped) }
            // Then what the drain saved before its page was read: title, description, AI.
            let enriched = await Task.detached(priority: .utility) { await CaptureEnrichment.run(vault, sources: sources) }.value
            running = false
            for path in Set(outcome.changed).union(enriched.changed) where VaultPath.isNote(path) {
                NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
            }
            if again { again = false; run() }
        }
    }
}

extension Notification.Name {
    /// The vault watcher saw a new spool in `.kore/inbox`.
    static let koreCaptureSpooled = Notification.Name("koreCaptureSpooled")
}
