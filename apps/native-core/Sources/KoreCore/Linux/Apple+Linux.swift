import Foundation
import os

// Kore's own Apple-only pieces, as the rest of the core sees them.

/// Nothing outside this process hears of a change.
enum VaultChangeSignal {
    static func post(_ path: String) {}
}

/// Nothing measures here: the speed of Linux says nothing of a phone's.
final class Perf {
    static let shared = Perf()

    func begin(_ name: String) {}
    func end(_ name: String, bytes: Int? = nil) {}
    func record(_ name: String, ms: Double, bytes: Int? = nil) {}
}

extension ProcessInfo {
    static func msSinceStart() -> Double { 0 }
}

/// Nobody to remind.
enum TaskReminders {
    static func reschedule(_ tasks: [TaskItem]) async {}
}

/// No search of the system's own to keep in line.
enum NoteSearchIndex {
    static func refresh(with notes: [NoteSummary], root: URL) async {}
    static func update(_ note: NoteSummary) async {}
    static func remove(_ path: String) async {}
}

/// Secrets last as long as the process.
enum Keychain {
    private static let secrets = OSAllocatedUnfairLock(initialState: [String: String]())

    static func string(_ account: String) -> String? { secrets.withLock { $0[account] } }

    static func setString(_ value: String?, _ account: String, whileLocked: Bool = false) {
        secrets.withLock { $0[account] = value.flatMap { $0.isEmpty ? nil : $0 } }
    }

    /// Nothing locks here.
    static func allowWhileLocked(_ account: String) -> Bool { true }
}
