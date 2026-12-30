import ActivityKit

/// The Live Activity of an agent writing in the vault from outside Kore.
/// Kore Cloud starts and ends it (apps/cloud/src/agent-activity.ts), also
/// with the app closed, and its pushes go through Apple: they say who writes
/// and since when, nothing of the vault. The note and its words are added on
/// this iPhone, once the note is here (AgentIsland).
struct AgentActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// The agent's name, as Kore Cloud signs its writes.
        var agent: String
        /// Unix seconds.
        var startedAt: Int
        var lastAt: Int
        // Only ever set on this iPhone.
        var path: String?
        var title: String?
        /// The last words it wrote.
        var words: String?
    }

    /// How long (s) after its last write an agent counts as done: past it the
    /// activity says so, even when Kore Cloud's last push never came.
    static let quiet = 180
}
