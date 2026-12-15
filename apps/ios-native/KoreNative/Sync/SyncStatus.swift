import Foundation

/// What a sync cycle is doing right now, in the notes' own words
/// (apps/desktop/src/mobile/sync-status.ts `STEP_DETAIL`).
enum SyncStep: Sendable {
    case downloading, uploading

    var detail: String {
        switch self {
        case .downloading: "Downloading changes"
        case .uploading: "Uploading your changes"
        }
    }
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

    /// `Synced` is the resting state: the floating pill hides, Settings still says it.
    var quiet: Bool { kind == .synced }

    /// `nil` before this iPhone has a Kore Cloud to speak of or has synced once.
    init?(_ status: KoreCloudSync.Status, step: SyncStep?, connected: Bool) {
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
    init?(_ status: GitHubSync.Status, step: SyncStep?, connected: Bool, lastSyncedAt: Date?) {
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
