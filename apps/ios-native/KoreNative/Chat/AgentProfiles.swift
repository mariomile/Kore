import Foundation

/// Personalities, the desktop's agent profiles (packages/core/src/ai/
/// agent-profiles.ts): `agents/<slug>/soul.md` is who the agent is (the
/// user's file, sent first), `agents/<slug>/memory.md` what it keeps for
/// itself. `agents/user.md`, `agents/memory/facts.md` and the tail of
/// `agents/memory/log.md` are shared by every agent. All plain notes, so a
/// `private: true` file never reaches a model.
struct AgentProfile: Identifiable, Hashable, Sendable {
    let slug: String
    /// The soul's H1, or the slug.
    let name: String
    let aliases: [String]
    /// A pinned provider kind (`claude-cli`, `codex-cli`, …) and model.
    let provider: String?
    let model: String?

    var id: String { slug }
    var folder: String { "\(AgentProfiles.dir)/\(slug)" }
    var providerName: String? { provider.map(AgentProfiles.name(ofProvider:)) }
    var soulPath: String { AgentProfiles.soulPath(slug) }
    var memoryPath: String { AgentProfiles.memoryPath(slug) }
}

/// A personality in the trash: what puts it back, active again if it was.
struct TrashedPersonality: Sendable {
    let folder: String
    let trashed: String
    fileprivate let active: String?
}

extension VaultStore {
    /// Moves a personality to the trash whole, soul, memory and all: the plain
    /// assistant answers when it was the active one.
    func trashPersonality(_ profile: AgentProfile) async throws -> TrashedPersonality {
        let chosen = AgentProfiles.activeSlug
        let isActive = AgentProfiles.active(vault)?.slug == profile.slug
        let trashed = try await trashFolder(profile.folder)
        if isActive { AgentProfiles.activeSlug = nil }
        return TrashedPersonality(folder: profile.folder, trashed: trashed, active: isActive ? chosen : nil)
    }

    /// False when it can't go back: another has its folder now.
    func restorePersonality(_ gone: TrashedPersonality) async -> Bool {
        guard await restoreFolder(gone.trashed, to: gone.folder) else { return false }
        // One picked meanwhile stays.
        if AgentProfiles.activeSlug == nil { AgentProfiles.activeSlug = gone.active }
        return true
    }
}

enum AgentProfiles {
    static let dir = "agents"
    static let userMemoryPath = "agents/user.md"
    static let sharedFactsPath = "agents/memory/facts.md"
    static let sharedLogPath = "agents/memory/log.md"
    static let defaultSlug = "assistant"
    /// Same key as the desktop's `activeAgentProfile` setting, kept per device.
    static let activeKey = "chat.agentProfile"

    static let soulMax = 6000, userMax = 1500, memoryMax = 1500, factsMax = 1500, logMax = 1000

    static func soulPath(_ slug: String) -> String { "\(dir)/\(slug)/soul.md" }
    static func memoryPath(_ slug: String) -> String { "\(dir)/\(slug)/memory.md" }

    /// Whether `path` is one of the files above, which agents find by name.
    static func isOwnFile(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        guard parts.count == 3, parts[0] == dir else { return path == userMemoryPath }
        return parts[1] == "memory" || parts[2] == "soul.md" || parts[2] == "memory.md"
    }

    static var activeSlug: String? {
        get { UserDefaults.standard.string(forKey: activeKey).flatMap { $0.isEmpty ? nil : $0 } }
        set { UserDefaults.standard.set(newValue, forKey: activeKey) }
    }

    /// A provider kind as a person knows it, also on the iPhone, which has
    /// none of the Mac's engines.
    static func name(ofProvider kind: String) -> String {
        HostEngines.find(kind)?.name ?? ["claude-cli": "Claude Code", "codex-cli": "Codex", "cursor-cli": "Cursor"][kind]
            ?? AIProviderID(rawValue: kind).map { AICatalog.info($0).label } ?? kind
    }

    /// Every `agents/<slug>/soul.md`, A to Z by slug. A private soul hides its profile.
    static func list(in vault: Vault) -> [AgentProfile] {
        let folder = vault.root.appendingPathComponent(dir, isDirectory: true)
        let slugs = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { FileManager.default.fileExists(atPath: folder.appendingPathComponent("\($0)/soul.md").path) }
            .sorted()
        return slugs.compactMap { slug in
            guard let text = try? vault.read(soulPath(slug)), !NoteText.isPrivate(text) else { return nil }
            return profile(slug, soul: text)
        }
    }

    static func profile(_ slug: String, soul text: String) -> AgentProfile {
        let values = Dictionary(NoteText.frontmatterValues(text).map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
        let body = NoteText.splitFrontmatter(text).1
        let first = body.split(separator: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let title = first.flatMap { $0.hasPrefix("# ") ? String($0.dropFirst(2)).trimmingCharacters(in: .whitespaces) : nil }
        func string(_ key: String) -> String? {
            guard case .string(let value)? = values[key] else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? nil : trimmed
        }
        var aliases: [String] = []
        if case .list(let items)? = values["aliases"] { aliases = items }
        return AgentProfile(slug: slug, name: title ?? slug, aliases: aliases, provider: string("provider"), model: string("model"))
    }

    /// The profile a stored slug points at, also after a rename (the old
    /// name kept in `aliases:`).
    static func resolve(_ slug: String?, in profiles: [AgentProfile]) -> AgentProfile? {
        guard let slug, !slug.isEmpty else { return nil }
        if let exact = profiles.first(where: { $0.slug == slug }) { return exact }
        return profiles.first { ([$0.slug, $0.name] + $0.aliases).contains { Vault.slug($0) == slug } }
    }

    static var active: (Vault) -> AgentProfile? = { vault in resolve(activeSlug, in: list(in: vault)) }

    /// A new profile: a seeded soul and memory under a title-derived slug
    /// (`-2` on a clash). Returns it.
    static func create(named raw: String, provider: String? = nil, model: String? = nil, in vault: Vault) throws -> AgentProfile {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = Vault.slug(name)
        let soul = soulSeed(name: name.isEmpty ? "Agent" : name, provider: provider, model: model)
        for ordinal in 1...100 {
            let slug = ordinal == 1 ? base : "\(base)-\(ordinal)"
            let url = vault.url(for: soulPath(slug))
            guard !FileManager.default.fileExists(atPath: url.path) else { continue }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try soul.write(to: url, atomically: true, encoding: .utf8)
            Vault.wrote(url)
            let memory = vault.url(for: memoryPath(slug))
            if !FileManager.default.fileExists(atPath: memory.path) {
                try? memorySeed(name: name).write(to: memory, atomically: true, encoding: .utf8)
                Vault.wrote(memory)
            }
            return profile(slug, soul: soul)
        }
        throw CocoaError(.fileWriteFileExists)
    }

    /// The soul's text with another pinned provider (nil for the chat's own).
    /// A model named beside the old one meant nothing to the new.
    static func pinning(_ provider: String?, in soul: String) -> String {
        NoteText.settingFrontmatter(NoteText.settingFrontmatter(soul, key: "model", value: nil), key: "provider", value: provider)
    }

    // MARK: Prompt

    /// The wake-up lines for the active agent, in the desktop's order: soul,
    /// the user, shared facts, the journal's tail, its own memory, then
    /// where to keep what it learns. The vault's rules follow the soul. A
    /// vault with a memory kit keeps its own memory, so nothing more rides then.
    static func promptLines(vault: Vault, profile: AgentProfile?, canEdit: Bool, memoryKit: Bool) -> [String] {
        var lines: [String] = []
        let memory = memoryPath(profile?.slug ?? defaultSlug)
        let signature = profile?.slug ?? defaultSlug
        if let profile, let soul = load(profile.soulPath, max: soulMax, in: vault) {
            lines += ["", "Your soul: who you are, set by the user in \(profile.soulPath). Embody it consistently; it wins over the style rules above:", soul]
            lines.append("Your name, as Kore shows it everywhere, is this file's H1 heading. To rename yourself, change only that H1 and keep the old name in the frontmatter `aliases:`; never move or rename the \(dir)/\(profile.slug)/ folder.")
        }
        if let rules = AgentRules.prompt(in: vault) {
            lines += ["", "The user's rules for every agent in this vault. Follow them; what the user asks in this chat wins:", rules]
        }
        guard !memoryKit else { return lines }
        if let user = load(userMemoryPath, max: userMax, in: vault) {
            lines += ["", "About the user (from \(userMemoryPath), durable facts and preferences agents have learned):", user]
        }
        if let facts = load(sharedFactsPath, max: factsMax, in: vault) {
            lines += ["", "Shared memory: facts and decisions every agent in this vault relies on (\(sharedFactsPath)):", facts]
        }
        if let log = load(sharedLogPath, max: logMax, tail: true, in: vault) {
            lines += ["", "Recent agent activity, the tail of the shared journal (\(sharedLogPath)), newest last:", log]
        }
        if let own = load(memory, max: memoryMax, in: vault) {
            lines += ["", "Your own working memory from earlier sessions (\(memory)):", own]
        }
        if canEdit {
            lines += ["", "Memory upkeep: route each durable learning to the right file (create it when missing):",
                      "- Facts about the user → \(userMemoryPath).",
                      "- Facts and decisions every agent should know → \(sharedFactsPath), one bullet each: \"- [certain|likely|speculative] <fact> — \(signature), <YYYY-MM-DD>\". Update a stale bullet in place.",
                      "- Your own lessons and working state → \(memory).",
                      "- After a session that changed notes: append \"## <YYYY-MM-DD> — \(signature)\" and two or three bullets to \(sharedLogPath).",
                      "Keep every memory file short and curated, and never store secrets or the content of private notes."]
        } else {
            lines += ["", "Memory upkeep: you cannot edit notes in this mode. When you learn something durable, suggest the exact line and the file it belongs in; never claim to have saved it."]
        }
        return lines
    }

    /// One agent file's body for the prompt, or nil (missing, empty, private).
    /// Over budget, a journal sends its newest entries and anything else its
    /// headings with their first line, plus a pointer to the whole file.
    static func load(_ path: String, max: Int, tail: Bool = false, in vault: Vault) -> String? {
        guard let text = try? vault.read(path), !NoteText.isPrivate(text) else { return nil }
        return fitted(String(NoteText.splitFrontmatter(text).1), of: path, max: max, tail: tail)
    }

    /// `text`, from the note at `path`, within `max` characters; nil when blank.
    static func fitted(_ text: String, of path: String, max: Int, tail: Bool = false) -> String? {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }
        guard body.count > max else { return body }
        if tail {
            var kept: [String] = []
            var size = 0
            let entries: [String] = body.components(separatedBy: "\n## ")
            for entry in entries.reversed() {
                size += entry.count + 4
                if size > max, !kept.isEmpty { break }
                kept.insert(entry, at: 0)
            }
            return "## " + kept.joined(separator: "\n## ") + "\n[newest entries only: read \(path) for the rest]"
        }
        var skeleton: [String] = []
        var wantFirst = false
        for line in body.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.hasPrefix("#") { skeleton.append(String(line)); wantFirst = true }
            else if wantFirst { skeleton.append(String(line.prefix(160))); wantFirst = false }
        }
        return String(skeleton.joined(separator: "\n").prefix(max)) + "\n[summary of a longer file: read \(path) when you need the rest]"
    }

    // MARK: Seeds (agent-profile-seeds.ts)

    static func soulSeed(name: String, provider: String?, model: String?) -> String {
        var head = ""
        if provider != nil || model != nil {
            head = "---\n" + (provider.map { "provider: \($0)\n" } ?? "") + (model.map { "model: \($0)\n" } ?? "") + "---\n\n"
        }
        return head + """
        # \(name)

        ## Identity

        You are \(name), an agent living in this vault. Rewrite this file to shape who you are: it is injected first into every session.

        ## Voice

        - Concise and warm. Short paragraphs over walls of text.
        - Say what you did, not what you might do.

        ## Boundaries

        - Ask before acting outside the vault or on anything irreversible.
        - Never touch private notes; never store secrets in memory files.

        """
    }

    static func memorySeed(name: String) -> String {
        "# \(name) — Memory\n\nWorking notes this agent keeps for itself. It curates this file; feel free to edit or prune.\n"
    }
}
