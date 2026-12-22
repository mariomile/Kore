import AppKit

/// `kore://` links (agents, `kore mcp`, the CLI) open in Native, which
/// replaces the Tauri app: the first launch makes it the scheme's default
/// handler, once, so a later choice the user makes in another app stands.
enum KoreLinks {
    private static let claimedKey = "kore.mac.koreLinksClaimed"

    static func claimOnce() {
        guard !MacSession.isPreviewRun, !UserDefaults.standard.bool(forKey: claimedKey) else { return }
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "kore") { error in
            if error == nil { UserDefaults.standard.set(true, forKey: claimedKey) }
        }
    }
}
