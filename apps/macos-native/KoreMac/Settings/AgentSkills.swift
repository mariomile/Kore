import CryptoKit
import Foundation

/// Kore's agent skills under `~/.agents/skills/` (Tauri's `skill.rs`), so
/// Claude Code and other coding agents find this vault and read it through
/// the `kore` CLI. The files the Kore app writes, byte for byte: one per
/// vault (`kore-graph-<slug>`, the vault and CLI paths baked in) and the
/// shared format skills; `kore-pages` only here. A managed marker carrying the sha256 of the
/// rendered text makes updates safe: a file Kore did not write, or one the
/// user edited, is never overwritten or deleted.
enum AgentSkills {
    enum InstallState: Equatable { case missing, current, stale, conflict }

    struct Skill: Equatable {
        let name: String
        let target: URL
        let content: String
        let hash: String
        var state: InstallState = .missing
    }

    /// The on-disk marker the Kore app writes. It keeps its pre-rename
    /// spelling because the files already on disk carry it.
    static let markerPrefix = "<!-- reflect-managed: sha256="
    static let markerSuffix = " -->"
    static let shared = ["kore-markdown", "kore-collections", "kore-agent-memory", "kore-canvas", "kore-pages"]

    static var skillsRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".agents/skills", isDirectory: true)
    }

    /// The set for one vault with its state on disk, the vault's skill first.
    /// Empty when the templates or the `kore` CLI are missing.
    static func skills(vault: URL, cli: String, root: URL = skillsRoot, templates: URL? = Bundle.main.url(forResource: "skills", withExtension: nil)) -> [Skill] {
        guard let templates, let graph = try? String(contentsOf: templates.appendingPathComponent("graph/SKILL.md"), encoding: .utf8) else { return [] }
        let vaultName = vault.lastPathComponent
        let name = "kore-graph-\(slug(vaultName))"
        let rendered = graph
            .replacingOccurrences(of: "{{SKILL_NAME}}", with: name)
            .replacingOccurrences(of: "{{GRAPH_NAME}}", with: vaultName)
            .replacingOccurrences(of: "{{GRAPH_ROOT}}", with: vault.path)
            .replacingOccurrences(of: "{{CLI_PATH}}", with: cli)
        var list = [skill(name, rendered, root)]
        for shared in shared {
            if let text = try? String(contentsOf: templates.appendingPathComponent("\(shared)/SKILL.md"), encoding: .utf8) {
                list.append(skill(shared, text, root))
            }
        }
        return list.map { var s = $0; s.state = state(of: s); return s }
    }

    /// Writes every missing or stale skill; current and foreign files stay.
    static func install(_ skills: [Skill]) throws {
        for skill in skills where skill.state == .missing || skill.state == .stale {
            try FileManager.default.createDirectory(at: skill.target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(skill.content.utf8).write(to: skill.target, options: .atomic)
        }
    }

    /// Removes the files Kore wrote, and their folder when nothing else is in it.
    static func uninstall(_ skills: [Skill]) throws {
        for skill in skills where skill.state == .current || skill.state == .stale {
            try FileManager.default.removeItem(at: skill.target)
            // rmdir only takes an empty folder: anything the user put beside the skill stays.
            _ = rmdir(skill.target.deletingLastPathComponent().path)
        }
    }

    /// Kebab-case ASCII slug of a vault name; "graph" when nothing survives.
    static func slug(_ name: String) -> String {
        var out = ""
        var gap = false
        for ch in name {
            if ch.isASCII, ch.isLetter || ch.isNumber {
                if gap, !out.isEmpty { out.append("-") }
                gap = false
                out.append(Character(ch.lowercased()))
            } else {
                gap = true
            }
        }
        return out.isEmpty ? "graph" : out
    }

    static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The marker goes right after the frontmatter, or first when there is none.
    static func marked(_ source: String, hash: String) -> String {
        let marker = markerPrefix + hash + markerSuffix
        if source.hasPrefix("---\n") {
            let rest = source.dropFirst(4)
            if let close = rest.range(of: "\n---\n") {
                return String(source[..<close.upperBound]) + marker + "\n" + String(source[close.upperBound...])
            }
        }
        return marker + "\n" + source
    }

    private static func skill(_ name: String, _ rendered: String, _ root: URL) -> Skill {
        let hash = sha256(rendered)
        return Skill(name: name, target: root.appendingPathComponent("\(name)/SKILL.md"), content: marked(rendered, hash: hash), hash: hash)
    }

    static func state(of skill: Skill) -> InstallState {
        guard let installed = try? String(contentsOf: skill.target, encoding: .utf8) else { return .missing }
        if installed == skill.content { return .current }
        guard let hash = managedHash(installed), let body = withoutMarker(installed), sha256(body) == hash else { return .conflict }
        return hash == skill.hash ? .conflict : .stale
    }

    private static func managedHash(_ text: String) -> String? {
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix(markerPrefix), trimmed.hasSuffix(markerSuffix) {
                return String(trimmed.dropFirst(markerPrefix.count).dropLast(markerSuffix.count))
            }
        }
        return nil
    }

    private static func withoutMarker(_ text: String) -> String? {
        guard let start = text.range(of: markerPrefix) else { return nil }
        let lineStart = text[..<start.lowerBound].lastIndex(of: "\n").map { text.index(after: $0) } ?? text.startIndex
        let lineEnd = text[start.lowerBound...].firstIndex(of: "\n").map { text.index(after: $0) } ?? text.endIndex
        return String(text[..<lineStart]) + String(text[lineEnd...])
    }
}
