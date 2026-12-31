import Foundation

/// Which build of Kore this is, and under which names it keeps what is its
/// own outside the vault: its keys, its pairing with Kore Cloud, its sync
/// record.
///
/// On a Mac a test build runs beside the Kore the person uses, often with the
/// same bundle id, so with the same settings, login keychain and Application
/// Support. Under the same names it would sync whatever vault it opens with
/// the person's own Kore Cloud, and could update the Worker there. So it
/// has names of its own: it starts with no key, no pairing and no vault, and
/// one made or opened in it by hand stays in it. The unit tests run inside
/// such a build, so they never open the person's vault either. The rest of
/// the settings are still one set for both. The iPhone keeps two apps apart
/// by itself.
struct AppBuild {
    static let current = AppBuild(updateKey: Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String)

    /// Sparkle's public key. Only the release workflow writes it into the app
    /// (macos-native-dmg.yml): having it is what makes a Mac build a released one.
    let updateKey: String?

    var isReleased: Bool {
        #if os(macOS)
        updateKey?.isEmpty == false
        #else
        true
        #endif
    }

    /// `name` in a released Kore, a name apart from it in a test build.
    func own(_ name: String) -> String {
        isReleased ? name : name + ".test-build"
    }
}
