import CoreGraphics
import Foundation
import Observation

/// A live page's place in the app: opens its host while it is seen, shows its
/// last picture until the live one stands, and lets the host go some time
/// after it is out of sight. The same on the Mac and the iPhone; each app
/// only draws what is here.
@MainActor @Observable final class LivePageSeat {
    let path: String
    private var html: String
    private(set) var manifest: LivePageManifest
    private(set) var host: LivePageHost?
    /// The page as it last stood, until the host shows it live.
    private(set) var picture: CGImage?
    /// The person let it read what its mark names, on this device.
    private(set) var isAllowed: Bool
    /// The person lets it change what its mark names; nil: they have to be asked.
    private(set) var mayAct: Bool?
    /// It never began, hung or used too much memory: Kore let it go, until `resume`.
    private(set) var isStopped = false
    var failure: LivePageFailure? { host?.failure }

    @ObservationIgnored var show: (_ path: String, _ at: Int, _ follow: Bool) -> Bool = { _, _, _ in false }
    /// The changes made from this page.
    @ObservationIgnored let acts: LivePageActs
    @ObservationIgnored private let memory: LivePageMemory
    @ObservationIgnored private let root: URL
    @ObservationIgnored private let index: () -> VaultIndex?
    @ObservationIgnored private var theme: LivePageFrame.Theme
    @ObservationIgnored private var width = 0
    @ObservationIgnored private(set) var isSeen = false
    @ObservationIgnored private var beat: Task<Void, Never>?
    /// Looks in a row at a page that has not begun: its web process may never
    /// have come.
    @ObservationIgnored private var unbegun = 0

    /// Out of sight this long, a page keeps only its picture: coming back
    /// sooner finds it as it was left, scroll and all.
    private static let kept = Duration.seconds(30)
    /// A page that has not begun after so many looks, half a minute, is let
    /// go: a blank one tells nobody what to do. Never opened again before
    /// that by itself: on a busy device it would only start from nothing.
    private static let looksToBegin = 15

    init(path: String, html: String, manifest: LivePageManifest, root: URL, index: @autoclosure @escaping () -> VaultIndex?,
         memory: LivePageMemory, acts: LivePageActs, theme: LivePageFrame.Theme) {
        self.path = path
        self.html = html
        self.manifest = manifest
        (self.root, self.index) = (root, index)
        self.memory = memory
        self.acts = acts
        self.theme = theme
        isAllowed = memory.allows(manifest.reads)
        mayAct = memory.lets(manifest.changes, in: manifest.reads)
        acts.changed = { [weak self] in self?.host?.acted($0) }
    }

    deinit { beat?.cancel() }

    /// It came in sight, `width` points wide, or went out of it.
    func seen(_ isSeen: Bool, width: Int) {
        if width > 0 { self.width = width }
        guard isSeen != self.isSeen else { return }
        self.isSeen = isSeen
        unbegun = 0
        // Out of sight it was not told of what changed.
        if isSeen { host?.notesChanged() }
        beat?.cancel()
        beat = Task { [weak self] in
            if isSeen {
                while !Task.isCancelled {
                    self?.look()
                    try? await Task.sleep(for: .seconds(2))
                }
            } else {
                try? await Task.sleep(for: Self.kept)
                if !Task.isCancelled { self?.host = nil }
            }
        }
    }

    /// Every couple of seconds while it is seen.
    func look() {
        if let host { host.beat() } else { open() }
        guard let host else { return }
        unbegun = host.hasBegun || host.isCovered ? 0 : unbegun + 1
        if unbegun == Self.looksToBegin { (self.host, isStopped) = (nil, true) }
    }

    private func open() {
        guard isAllowed, !isStopped, host == nil, let index = index() else { return }
        let host = LivePageHost(html: html, manifest: manifest, root: root, index: index, memory: memory, theme: theme)
        host.show = { [weak self] in self?.show($0, $1, $2) ?? false }
        host.stopped = { [weak self] in
            self?.isStopped = true
            self?.host = nil
        }
        self.host = host
        acts.pageOpened()
        letAct()
        // Never the one shown last time: a note in it may be private by now.
        picture = nil
        let width = width
        Task { [weak self] in
            let last = await host.lastPicture(width: width)
            if let self, self.host === host, host.phase == .opening { picture = last }
        }
    }

    /// The person answered `pause`: it may read, or it runs again.
    func resume() {
        if !isAllowed {
            memory.allow(manifest.reads)
            isAllowed = true
        }
        (isStopped, unbegun) = (false, 0)
        open()
    }

    /// The person answered whether it may change notes, here or in its menu.
    func answered() {
        mayAct = memory.lets(manifest.changes, in: manifest.reads)
        letAct()
    }

    private func letAct() { host?.act = mayAct == true ? acts.run : nil }

    /// Its file changed: the new page opens in place of the old.
    func change(html: String, manifest: LivePageManifest) {
        guard html != self.html else { return }
        (self.html, self.manifest) = (html, manifest)
        isAllowed = memory.allows(manifest.reads)
        mayAct = memory.lets(manifest.changes, in: manifest.reads)
        (host, isStopped) = (nil, false)
        if isSeen { open() }
    }

    func follow(_ theme: LivePageFrame.Theme) {
        self.theme = theme
        host?.follow(theme)
    }

    func notesChanged() { if isSeen { host?.notesChanged() } }

    // MARK: Sharing

    /// Whether the page can be sent as it stands.
    var sharing: LivePageSharing {
        guard pause == nil, failure == nil, let host else { return .no }
        return host.phase == .shown && !host.isReading ? .ready(isTooLong: host.isLong) : .reading
    }

    /// The page as it stands now, in a file of its own that is gone within
    /// the hour. When a note was made private since the page opened, even
    /// while the file was made, the page opens again without it first.
    func file(_ format: LivePageFormat, light: LivePageFrame.Theme, dark: LivePageFrame.Theme) async throws -> URL {
        for _ in 0..<3 {
            guard let host else { break }
            let snapshot = try await host.snapshot(title: manifest.name, line: LivePageFormat.line(at: Date()), light: light, dark: dark)
            WebPagePicture.step("snapshot") // [DEBUG-share]
            let data = try await snapshot.file(format)
            WebPagePicture.step("file")
            if await !host.mayHoldPrivate() {
                let name = format.fileName(of: manifest.name)
                return try await Task.detached(priority: .userInitiated) { try SentFile.write(data, named: name) }.value
            }
            guard self.host === host else { break }
            self.host = nil
            open()
        }
        throw LivePageSnapshot.Failure.notStill
    }
}

/// What stands in a page's place while it does not run, and its buttons.
struct LivePagePause: Equatable {
    let icon: String
    let title: String
    let text: String
    let action: String
    /// To see it as any other web file, which knows nothing of the vault.
    var decline: String? = nil
}

/// What Kore asks over a page that wants to change notes.
struct LivePageQuestion: Equatable {
    let title: String
    let text: String
    let yes = "Allow"
    let no = "Keep it read-only"
}

extension LivePageSeat {
    #if os(macOS)
    private static let device = "Mac"
    #else
    private static let device = "iPhone"
    #endif

    /// The question over a page that stands and wants to change notes; nil
    /// when it has none. Its buttons say yes and no.
    var question: LivePageQuestion? {
        guard mayAct == nil, host?.phase == .shown else { return nil }
        return LivePageQuestion(title: "Let “\(manifest.name)” change your notes?",
                                text: "When you \(LivePageActs.press), it can \(manifest.changesInWords) in the notes it reads. It can’t do anything without your \(LivePageActs.press).")
    }

    /// Nil while the page runs. Its button calls `resume`.
    var pause: LivePagePause? {
        if !isAllowed {
            return LivePagePause(icon: "Lock", title: "Let “\(manifest.name)” read your notes?",
                                 text: "It wants to read \(manifest.readsInWords). \(manifest.changes.isEmpty ? "It can’t change them" : "It asks before it changes any"), and nothing it reads can leave this \(Self.device).", action: "Allow", decline: "Not now")
        }
        guard isStopped else { return nil }
        return LivePagePause(icon: "AlertTriangle", title: "Kore stopped “\(manifest.name)”",
                             text: "It didn’t start, stopped answering or used too much memory. Your notes are untouched.", action: "Reload")
    }
}
