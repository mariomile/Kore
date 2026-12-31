import Foundation

/// What a sync cycle is doing right now, in the notes' own words
/// (apps/desktop/src/mobile/sync-status.ts `STEP_DETAIL`).
enum SyncStep: Sendable {
    case preparing, downloading, merging, uploading

    var words: String {
        switch self {
        case .preparing: "Getting ready"
        case .downloading: "Downloading changes"
        case .merging: "Applying changes from your other devices"
        case .uploading: "Uploading your changes"
        }
    }
}

/// The step under way and when it began, so a stuck cycle names what never
/// finished: "Downloading changes since 08:41."
struct SyncProgress: Equatable, Sendable {
    let step: SyncStep
    var since = Date()

    var detail: String { "\(step.words) since \(since.formatted(date: .omitted, time: .shortened))." }
}

/// The plain-language status the pill and Settings show
/// (sync-status.ts `mobileSyncStatus`): never git words, just what the
/// notes are doing.
struct SyncStatusLine: Equatable {
    enum Kind: String { case synced, syncing, review, error, offline
        init?(_ name: String) { self.init(rawValue: name) }
    }

    /// Harness only: a state shown without a sync behind it (`-KoreDemoSyncStatus`).
    init(demo kind: Kind) {
        self.init(kind, kind == .error ? "Needs attention" : kind == .review ? "Needs review" : kind == .offline ? "Offline" : "Syncing", nil)
    }

    let kind: Kind
    let label: String
    let detail: String?

    /// `Synced` is the resting state: the mark on the bar hides, Settings still says it.
    var quiet: Bool { kind == .synced }

    /// `nil` before this iPhone has a Kore Cloud to speak of or has synced once.
    init?(_ status: KoreCloudSync.Status, step: SyncProgress?, connected: Bool) {
        guard connected else { return nil }
        switch status {
        case .off:
            return nil
        case .syncing:
            self.init(.syncing, "Syncing", step?.detail)
        case .synced(let date):
            self.init(.synced, "Synced", "Updated \(date.formatted(.relative(presentation: .named)))")
        case .paused:
            self.init(.review, "Needs review", "Nothing has been deleted.")
        case .needsDeviceVault:
            // Tauri's words (`PHONE_VAULT_IN_ICLOUD`): nothing syncs until the notes move.
            self.init(.review, "Paused", "Kore Cloud keeps your notes on this iPhone, not in iCloud Drive. Move them here and Kore Cloud fills the vault again.")
        case .failed(let message):
            self.init(.error, "Needs attention", message)
        case .offline(let message):
            self.init(.offline, "Offline", message)
        }
    }

    /// GitHub's cycle in the same words (`mobileSyncStatus`).
    init?(_ status: GitHubSync.Status, step: SyncProgress?, connected: Bool, lastSyncedAt: Date?) {
        guard connected else { return nil }
        switch status {
        case .idle:
            guard let lastSyncedAt else { return nil }
            self.init(.synced, "Synced", "Updated \(lastSyncedAt.formatted(.relative(presentation: .named)))")
        case .syncing:
            self.init(.syncing, "Syncing", step?.detail)
        case .paused:
            self.init(.review, "Needs review", "Nothing has been deleted.")
        case .failed(_, let message):
            self.init(.error, "Needs attention", message)
        case .offline(let message):
            self.init(.offline, "Offline", message)
        }
    }

    /// The same line once `count` notes hold conflict markers: they outlive
    /// any one cycle and come before an error or no connection, but not before
    /// a running cycle, which may be bringing the fix.
    func reviewing(_ count: Int) -> SyncStatusLine {
        guard count > 0, kind != .syncing else { return self }
        return SyncStatusLine(.review, "Needs review", count == 1
            ? "A note was edited on two devices at once. Open it to choose what to keep."
            : "\(count.formatted()) notes were edited on two devices at once. Open them to choose what to keep.")
    }

    /// In sync, but with notes Kore Cloud refused: they wait here, not lost,
    /// and Kore sends them again. A pause, an error or offline says more.
    func waiting(_ count: Int) -> SyncStatusLine {
        guard count > 0, kind == .synced else { return self }
        return SyncStatusLine(.review, "Not uploaded", count == 1
            ? "Kore Cloud didn’t take a note. It stays on this device, and Kore sends it again."
            : "Kore Cloud didn’t take \(count.formatted()) notes. They stay on this device, and Kore sends them again.")
    }

    /// The line in the words of the row over the notes, `reviews` being how
    /// many of them hold two versions.
    func row(reviews: Int) -> String {
        switch kind {
        case .offline: "Offline, your changes wait here"
        case .error: "Sync stopped, see why"
        case .review where reviews == 1: "One note to review"
        case .review where reviews > 1: "\(reviews.formatted()) notes to review"
        case .synced, .syncing, .review: label
        }
    }

    private init(_ kind: Kind, _ label: String, _ detail: String?) {
        self.kind = kind
        self.label = label
        self.detail = detail
    }
}

/// Settings' Sync row, as the Sync page's hero chooses
/// (sync-overview.ts `choosePrimary`, `syncSummary`): the source that syncs
/// this vault, Kore Cloud before GitHub before iCloud Drive, or what needs
/// the user on it. "Off" only when nothing syncs.
enum SyncRow {
    enum Need: Equatable { case offline, paused, error }

    static func value(koreCloud: Bool, github: Bool, icloud: Bool, need: Need?) -> String {
        guard koreCloud || github || icloud else { return "Off" }
        switch need {
        case .offline: return "Offline"
        case .paused: return "Paused"
        case .error: return "Needs a look"
        case nil: return koreCloud ? "Kore Cloud" : github ? "GitHub" : "iCloud Drive"
        }
    }

    static func need(_ status: KoreCloudSync.Status) -> Need? {
        switch status {
        case .offline: .offline
        case .paused, .needsDeviceVault: .paused
        case .failed: .error
        case .off, .syncing, .synced: nil
        }
    }

    static func need(_ status: GitHubSync.Status) -> Need? {
        switch status {
        case .offline: .offline
        case .paused: .paused
        case .failed: .error
        case .idle, .syncing: nil
        }
    }
}

/// Kore Cloud's reason for refusing a write (sync.ts `rejectWrite`,
/// files.ts `rejectFileWrite`), in the words the Sync page shows.
enum CloudRefusal {
    static func words(_ reason: String) -> String {
        switch reason {
        case "private notes never enter Kore Cloud": return "Kore Cloud reads it as private, so it stays here."
        case CloudSyncEngine.notText: return "It isn’t plain text (UTF-8), so Kore Cloud can’t keep it."
        case "missingBlob": return "Its upload didn’t arrive. It goes again on the next sync."
        default:
            if reason.hasPrefix("larger than Kore Cloud stores") {
                let cap = reason.split(separator: "(").last.map { $0.dropLast() } ?? ""
                return "Bigger than Kore Cloud keeps (\(cap))."
            }
            if reason.hasPrefix("not a vault-relative") { return "Its name or folder is one Kore Cloud doesn’t sync." }
            return reason.prefix(1).uppercased() + reason.dropFirst()
        }
    }
}
