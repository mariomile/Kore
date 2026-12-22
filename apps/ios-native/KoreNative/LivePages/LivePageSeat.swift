import CoreGraphics
import Foundation
import Observation

/// A live page's place in the app: opens its host while it is seen, shows its
/// last picture until the live one stands, and lets the host go some time
/// after it is out of sight. The same on the Mac and the iPhone; each app
/// only draws what is here.
@MainActor @Observable final class LivePageSeat {
    let path: String
    private(set) var html: String
    private(set) var manifest: LivePageManifest
    private(set) var host: LivePageHost?
    /// The page as it last stood, until the host shows it live.
    private(set) var picture: CGImage?
    /// The person let it read what its mark names, on this device.
    private(set) var isAllowed: Bool
    var failure: LivePageFailure? { host?.failure }

    @ObservationIgnored var show: (_ path: String, _ at: Int, _ follow: Bool) -> Bool = { _, _, _ in false }
    @ObservationIgnored private let memory: LivePageMemory
    @ObservationIgnored private let vault: Vault
    @ObservationIgnored private var theme: LivePageFrame.Theme
    @ObservationIgnored private var width = 0
    @ObservationIgnored private var isSeen = false
    @ObservationIgnored private var beat: Task<Void, Never>?

    /// Out of sight this long, a page keeps only its picture: coming back
    /// sooner finds it as it was left, scroll and all.
    private static let kept = Duration.seconds(30)

    init(path: String, html: String, manifest: LivePageManifest, vault: Vault, vaultID: String, theme: LivePageFrame.Theme) {
        self.path = path
        self.html = html
        self.manifest = manifest
        self.vault = vault
        self.theme = theme
        memory = LivePageMemory(page: path, in: LivePageMemory.base(vault: vaultID))
        isAllowed = memory.allows(manifest.reads)
    }

    deinit { beat?.cancel() }

    /// It came in sight, `width` points wide, or went out of it.
    func seen(_ isSeen: Bool, width: Int) {
        if width > 0 { self.width = width }
        guard isSeen != self.isSeen else { return }
        self.isSeen = isSeen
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
        if let host { host.look() } else { open() }
    }

    private func open() {
        guard isAllowed, host == nil, let index = vault.index else { return }
        let host = LivePageHost(html: html, manifest: manifest, root: vault.root, index: index, memory: memory, theme: theme)
        host.show = { [weak self] in self?.show($0, $1, $2) ?? false }
        self.host = host
        let width = width
        Task { [weak self] in
            let last = await host.lastPicture(width: width)
            // The one standing (of the version before this) is better than none.
            if let self, let last, self.host === host, host.phase == .opening { picture = last }
        }
    }

    func allow() {
        memory.allow(manifest.reads)
        isAllowed = true
        open()
    }

    /// Its file changed: the new page opens in place of the old.
    func change(html: String, manifest: LivePageManifest) {
        guard html != self.html else { return }
        (self.html, self.manifest) = (html, manifest)
        isAllowed = memory.allows(manifest.reads)
        host = nil
        if isSeen { open() }
    }

    func follow(_ theme: LivePageFrame.Theme) {
        self.theme = theme
        host?.follow(theme)
    }

    func notesChanged() { if isSeen { host?.notesChanged() } }
}
