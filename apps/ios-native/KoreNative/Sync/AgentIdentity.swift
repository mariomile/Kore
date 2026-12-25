import Foundation

/// Who an agent's write is attributed to (crates/note-policy/src/
/// agent_identity.rs): the name and address its commits carry in the vault's
/// Git history.
struct AgentIdentity: Equatable, Sendable {
    /// One line, without the characters git keeps for the address; an agent
    /// with no usable name is "MCP", never the vault's owner.
    let name: String
    let email: String

    init(_ agent: String) {
        let words = agent.unicodeScalars
            .split { CharacterSet.controlCharacters.contains($0) || CharacterSet.whitespacesAndNewlines.contains($0) || $0 == "<" || $0 == ">" }
            .map { String($0) }
        name = words.isEmpty ? "MCP" : words.joined(separator: " ")
        let slug = name.lowercased().unicodeScalars
            .split { !($0.isASCII && $0.properties.isAlphabetic) && !("0"..."9").contains($0) }
            .map { String($0) }.joined(separator: "-")
        email = "\(slug.isEmpty ? "agent" : slug)@agents.kore"
    }
}
