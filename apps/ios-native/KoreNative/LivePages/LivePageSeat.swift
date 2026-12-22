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
    /// It hung or used too much memory: Kore let it go, until `resume`.
    private(set) var isStopped = false
    var failure: LivePageFailure? { host?.failure }

    @ObservationIgnored var show: (_ path: String, _ at: Int, _ follow: Bool) -> Bool = { _, _, _ in false }
    @ObservationIgnored private let memory: LivePageMemory
    @ObservationIgnored private let root: URL
    @ObservationIgnored private let index: () -> VaultIndex?
    @ObservationIgnored private var theme: LivePageFrame.Theme
    @ObservationIgnored private var width = 0
    @ObservationIgnored private(set) var isSeen = false
    @ObservationIgnored private var beat: Task<Void, Never>?

    /// Out of sight this long, a page keeps only its picture: coming back
    /// sooner finds it as it was left, scroll and all.
    private static let kept = Duration.seconds(30)

    init(path: String, html: String, manifest: LivePageManifest, root: URL, index: @autoclosure @escaping () -> VaultIndex?,
         memory: LivePageMemory, theme: LivePageFrame.Theme) {
        self.path = path
        self.html = html
        self.manifest = manifest
        (self.root, self.index) = (root, index)
        self.memory = memory
        self.theme = theme
        isAllowed = memory.allows(manifest.reads)
    }

    deinit { beat?.cancel() }

    /// It came in sight, `width` points wide, or went out of it.
    func seen(_ isSeen: Bool, width: Int) {
        if width > 0 { self.width = width }
        guard isSeen != self.isSeen else { return }
        self.isSeen = isSeen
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

    private func look() {
        if let host { host.beat() } else { open() }
    }

    private func open() {
        guard isAllowed, !isStopped, host == nil, let index = index() else { return }
        let host = LivePageHost(html: html, reads: manifest.reads, root: root, index: index, memory: memory, theme: theme)
        host.show = { [weak self] in self?.show($0, $1, $2) ?? false }
        host.stopped = { [weak self] in
            self?.isStopped = true
            self?.host = nil
        }
        self.host = host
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
        isStopped = false
        open()
    }

    /// Its file changed: the new page opens in place of the old.
    func change(html: String, manifest: LivePageManifest) {
        guard html != self.html else { return }
        (self.html, self.manifest) = (html, manifest)
        isAllowed = memory.allows(manifest.reads)
        (host, isStopped) = (nil, false)
        if isSeen { open() }
    }

    func follow(_ theme: LivePageFrame.Theme) {
        self.theme = theme
        host?.follow(theme)
    }

    func notesChanged() { if isSeen { host?.notesChanged() } }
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

extension LivePageSeat {
    #if os(macOS)
    private static let device = "Mac"
    #else
    private static let device = "iPhone"
    #endif

    /// Nil while the page runs. Its button calls `resume`.
    var pause: LivePagePause? {
        if !isAllowed {
            return LivePagePause(icon: "Lock", title: "Let “\(manifest.name)” read your notes?",
                                 text: "It wants to read \(manifest.readsInWords). It can’t change them, and nothing it reads can leave this \(Self.device).", action: "Allow", decline: "Not now")
        }
        guard isStopped else { return nil }
        return LivePagePause(icon: "AlertTriangle", title: "Kore stopped “\(manifest.name)”",
                             text: "It stopped answering or used too much memory. Your notes are untouched.", action: "Reload")
    }
}
