import Foundation

/// The vault's rules for agents, in `AGENTS.md` at its root: the note that
/// Settings > Connect Agents opens, connected agents get from `vault_guide`,
/// and Kore's own chat follows. A vault with the cyber-brain kit keeps the
/// kit's part in the same file, between two markers; what stands outside them
/// is the user's.
enum AgentRules {
    /// The note to open, the heading to land on, and what was written to get there.
    struct Place: Equatable {
        let path: String
        var heading: String?
        var written: [String] = []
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
    /// written stay as they are. `arriving`: the first sync is not done, so
    /// what is missing may be on its way and nothing is written.
    static func open(in vault: Vault, arriving: Bool = false) throws -> Place {
        guard let found = try file(in: vault), !isBlank(found.text) else {
            var place = Place(path: path)
            try write(path, in: vault, arriving, noting: &place) { isBlank($0) ? starter : nil }
            try write(claudePath, in: vault, arriving, noting: &place) { $0 == nil ? claudeStarter : nil }
            return place
        }
        var place = Place(path: found.path)
        guard kitPart(of: found.text) != nil else { return place }
        place.heading = ownHeading
        try write(found.path, in: vault, arriving, noting: &place) { onDisk in
            guard let text = onDisk, NoteHeading.named(ownHeading, in: withoutKit(text)) == nil else { return nil }
            return text + (text.hasSuffix("\n") ? "\n" : "\n\n") + ownStarter
        }
        return place
    }

    /// The user's profile, made the first time it is opened. A kit vault has
    /// its own, which its agents read instead of `agents/user.md`.
    static func openProfile(in vault: Vault, arriving: Bool = false) throws -> Place {
        var place = Place(path: identityFolder(in: vault).map { $0 + "USER.md" } ?? AgentProfiles.userMemoryPath)
        try write(place.path, in: vault, arriving, noting: &place) { $0 == nil ? profileStarter : nil }
        return place
    }

    /// `Vault.change`, noted in `place`; refused while notes are `arriving`.
    private static func write(_ path: String, in vault: Vault, _ arriving: Bool, noting place: inout Place, _ next: (String?) -> String?) throws {
        var isWritten = false
        try vault.change(path) { onDisk in
            let text = next(onDisk)
            isWritten = text != nil
            if isWritten, arriving { throw OpenError.arriving }
            return text
        }
        if isWritten { place.written.append(path) }
    }

    // MARK: Reading them

    static let purpose = "Where notes go and what to leave alone."

    /// What the Rules row says under its name.
    static func summary(in vault: Vault) -> String {
        let isPrivate = (try? file(in: vault)).flatMap { $0 }.map { NoteText.isPrivate($0.text) } ?? false
        return isPrivate ? "Private: the apps you connect don’t get them." : purpose
    }

    /// The rules as Kore's own chat is told them, nil without any or when they
    /// are private. Of a kit vault only the user's part: the chat has the
    /// kit's tools, and its brief says how to use them.
    static func prompt(in vault: Vault) -> String? {
        guard let found = try? file(in: vault), !NoteText.isPrivate(found.text) else { return nil }
        return AgentProfiles.fitted(withoutKit(String(NoteText.splitFrontmatter(found.text).1)), of: found.path, max: promptMax)
    }

    /// Whether one of `privatePaths` holds the rules. An agent CLI loads them
    /// from the folder it runs in by itself, past any rule on what it may read.
    static func areHidden(by privatePaths: [String]) -> Bool {
        privatePaths.contains { [path.lowercased(), claudePath.lowercased()].contains($0.lowercased()) }
    }

    // MARK: Names

    /// Whether agents look the note at `path` up by its file name, so a new
    /// title must leave that as it is.
    static func keepsName(_ path: String, in vault: Vault) -> Bool {
        if [Self.path, claudePath].contains(path) || AgentProfiles.isOwnFile(path) { return true }
        return identityFolder(in: vault).map { path.hasPrefix($0) } ?? false
    }

    // MARK: Parts

    /// The first file there, in the order `vault_guide` looks. A `CLAUDE.md`
    /// that only points at a missing `AGENTS.md` has no rules of its own.
    /// Throws when it is there and can't be read.
    private static func file(in vault: Vault) throws -> (path: String, text: String)? {
        if let text = try Vault.existingText(vault.url(for: path)) { return (path, text) }
        guard let text = try Vault.existingText(vault.url(for: claudePath)), !isPointer(text) else { return nil }
        return (claudePath, text)
    }

    /// Whether nothing but headings and an "as follows:" line stand around `@AGENTS.md`.
    private static func isPointer(_ text: String) -> Bool {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.contains(pointer) && lines.allSatisfy { $0.isEmpty || $0 == pointer || $0.hasPrefix("#") || $0.hasSuffix(":") }
    }

    private static func isBlank(_ text: String?) -> Bool {
        (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The kit's own notes about the user, with its slash, also when its
    /// `AGENTS.md` is private; nil without a kit.
    private static func identityFolder(in vault: Vault) -> String? {
        (try? vault.read(path)).flatMap(CyberBrainConfig.declared).map { "\($0.systemPath)/identity/" }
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
