import Foundation

/// The vault's rules for agents, in `AGENTS.md` at its root: the note that
/// Settings > Connect Agents opens, connected agents get from `vault_guide`,
/// and Kore's own chat follows. A vault with the cyber-brain kit keeps the
/// kit's part in the same file, between two markers; what stands outside them
/// is the user's.
enum AgentRules {
    /// Where the rules are to be read: the note, and the heading to land on.
    struct Place: Equatable {
        let path: String
        var heading: String?
    }

    enum OpenError: LocalizedError {
        case arriving
        var errorDescription: String? { "Your notes are still arriving. Try again in a moment." }
    }

    static let path = CyberBrainConfig.contractPath
    static let claudePath = "CLAUDE.md"
    static let ownHeading = "My rules"
    private static let kitBegin = "<!-- cyber-brain:begin", kitEnd = "<!-- cyber-brain:end -->"
    private static let pointer = "@\(path)"
    private static let promptMax = 6000

    // MARK: Opening them

    /// The note with the rules. A vault that has none gets a starter, with the
    /// one-line `CLAUDE.md` Claude Code reads in its place; rules already
    /// written stay as they are. `arriving`: the first sync is not done, so a
    /// missing file may be on its way and none is made.
    static func open(in vault: Vault, arriving: Bool = false) throws -> Place {
        guard let found = file(in: vault) else {
            if arriving { throw OpenError.arriving }
            try vault.change(path) { isBlank($0) ? starter : nil }
            try vault.change(claudePath) { $0 == nil ? claudeStarter : nil }
            return Place(path: path)
        }
        guard kitPart(of: found.text) != nil else { return Place(path: found.path) }
        try vault.change(found.path) { onDisk in
            guard let text = onDisk, NoteHeading.named(ownHeading, in: withoutKit(text)) == nil else { return nil }
            return text + (text.hasSuffix("\n") ? "\n" : "\n\n") + ownStarter
        }
        return Place(path: found.path, heading: ownHeading)
    }

    /// What the Rules row says under its name.
    static func summary(isPrivate: Bool) -> String {
        isPrivate ? "Private: the apps you connect don’t get them." : "Where notes go and what to leave alone."
    }

    /// Whether the user marked the rules private: no connected agent gets them.
    static func isPrivate(in vault: Vault) -> Bool {
        file(in: vault).map { NoteText.isPrivate($0.text) } ?? false
    }

    /// The rules as Kore's own chat is told them, nil without any or when they
    /// are private. Of a kit vault only the user's part: the chat has the
    /// kit's tools, and its brief says how to use them.
    static func prompt(in vault: Vault) -> String? {
        guard let found = file(in: vault), !NoteText.isPrivate(found.text) else { return nil }
        return AgentProfiles.fitted(withoutKit(String(NoteText.splitFrontmatter(found.text).1)), of: found.path, max: promptMax)
    }

    // MARK: About you

    /// The user's profile, made the first time it is opened. A kit vault has
    /// its own, which its agents read instead of `agents/user.md`.
    static func openProfile(in vault: Vault) throws -> String {
        let profile = profilePath(in: vault)
        try vault.change(profile) { $0 == nil ? profileStarter : nil }
        return profile
    }

    private static func profilePath(in vault: Vault) -> String {
        identityFolder(in: vault).map { $0 + "USER.md" } ?? AgentProfiles.userMemoryPath
    }

    // MARK: Names

    /// Whether agents look the note at `path` up by its file name, so a new
    /// title must leave that as it is.
    static func keepsName(_ path: String, in vault: Vault) -> Bool {
        if [Self.path, claudePath].contains(path) || AgentProfiles.isOwnFile(path) { return true }
        return identityFolder(in: vault).map { path.hasPrefix($0) } ?? false
    }

    // MARK: Parts

    /// The first file with rules, in the order `vault_guide` looks. A
    /// `CLAUDE.md` that only points at `AGENTS.md` has none of its own.
    private static func file(in vault: Vault) -> (path: String, text: String)? {
        for path in [path, claudePath] {
            guard let text = try? vault.read(path), !isBlank(text) else { continue }
            if path == claudePath, text.components(separatedBy: "\n").contains(where: { $0.trimmingCharacters(in: .whitespaces) == pointer }) { continue }
            return (path, text)
        }
        return nil
    }

    private static func isBlank(_ text: String?) -> Bool {
        (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The kit's own notes about the user, with its slash; nil without a kit.
    private static func identityFolder(in vault: Vault) -> String? {
        (try? vault.read(path)).flatMap(CyberBrainConfig.parse).map { "\($0.systemPath)/identity/" }
    }

    /// The part the kit writes, its markers included.
    private static func kitPart(of text: String) -> Range<String.Index>? {
        guard let begin = text.range(of: kitBegin), let end = text.range(of: kitEnd, range: begin.upperBound..<text.endIndex) else { return nil }
        return begin.lowerBound..<end.upperBound
    }

    private static func withoutKit(_ text: String) -> String {
        kitPart(of: text).map { text.replacingCharacters(in: $0, with: "") } ?? text
    }

    // MARK: Starters

    private static let starter = """
        # Agent rules

        These rules are for every AI that works in this vault. Edit them freely: Kore never rewrites them.

        ## Finding

        - Search the vault before you answer about me or my work.
        - Don’t invent facts, numbers or project status.

        ## Writing

        - Update an existing note before you create a new one.
        - Link related notes and reuse the tags that exist.
        - Never delete or rewrite my words. Add to them, or ask first.
        - Never write passwords or keys in a note.
        - Leave notes marked `private: true` alone.

        ## Where things go

        - What you learn about me: `\(AgentProfiles.userMemoryPath)`
        - A fact or a decision: the note on that topic

        """

    private static let claudeStarter = "# CLAUDE.md\n\nFollow the vault’s rules for agents:\n\n\(pointer)\n"

    private static let ownStarter = "## \(ownHeading)\n\nWrite yours here. cyber-brain manages the part above and replaces it when it updates.\n"

    private static let profileStarter = "# About you\n\nWhat your agents know about you — name, role, preferences, how you like to work. Agents keep this current; edit it any time.\n"
}
