import Foundation

/// An agent putting a note in front of the user (`open_note`): the note
/// opens and the passages it names are lit.
struct AgentShowRequest: Equatable, Sendable {
    let id: Int
    let agent: String
    let path: String
    let passages: [String]
    let atMs: Int64
}
