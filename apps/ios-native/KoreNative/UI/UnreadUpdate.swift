import Foundation
import Observation

/// An update whose notes aren't read yet, kept until What's new is opened. On
/// the iPhone its toast goes after a few seconds, and a dot on the Settings
/// button and the first row of Settings stay; on the Mac the sidebar's card does.
@MainActor @Observable
final class UnreadUpdate {
    static let shared = UnreadUpdate()
    static let key = "kore.whatsNew.unreadSince"

    /// The version before the update, so its notes open on what is new.
    private(set) var since: String?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        since = defaults.string(forKey: Self.key)
    }

    /// An update was announced: keep it until its notes are opened. A second
    /// update before that keeps the older version, so nothing is skipped.
    func mark(since version: String) {
        guard since == nil else { return }
        since = version
        defaults.set(version, forKey: Self.key)
    }

    /// What's new was opened, from anywhere.
    func read() {
        guard since != nil else { return }
        since = nil
        defaults.removeObject(forKey: Self.key)
    }
}
