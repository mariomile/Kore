import Foundation

// The writes of a cyber-brain vault's memory, for a phone that cannot run the
// kit's `brain.mjs` (no Node on iOS). A Swift port of the kit's write
// commands (crates/kit-script/kit/scripts/brain.mjs and core.mjs), in the
// style Kore Cloud ports them to TypeScript without Node
// (apps/cloud/src/cyber-brain-tools.ts, cyber-brain-episode.ts). Every line
// is laid out exactly as the kit lays it out, so a fact, a loop or a decision
// reads the same whoever wrote it, and each write leaves a run record in
// `<system>/runs/YYYY-MM.md` with the exact lines written.
//
// Not ported: the git commit the kit makes after a write (iOS has no git), and
// date words like "Friday" (dates are YYYY-MM-DD; the model resolves the rest).
// Foundation only, over a plain folder URL, so tests drive it on a temp folder.
// Files change only through `Vault`: a note that can't be read is never one to start over.

struct MemoryWriter {
    let root: URL
    let config: CyberBrainConfig
    /// `direct` writes a fact into its note; `inbox` queues it in transit.
    let writers: String
    /// The agent's slug, as the kit's files use it.
    let agent: String
    var now: Date = Date()

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
        init(_ message: String) { self.message = message }
    }

    /// What one write did: a one-line summary for the model and the chip, the
    /// kit's `path | before | after` lines, and the vault files touched.
    struct Written {
        var summary: String
        var writes: [String] = []
        var notes: [String] = []
        var paths: [String] = []
    }

    static let agentName = "kore-native"

    /// The writer for a vault whose `AGENTS.md` declares `cyber_brain:`, else nil.
    static func load(root: URL, agent: String = agentName) -> MemoryWriter? {
        guard let source = try? String(contentsOf: root.appendingPathComponent(CyberBrainConfig.contractPath), encoding: .utf8),
              let config = CyberBrainConfig.parse(source) else { return nil }
        let data = MiniYAML.parse(MiniYAML.split(source).yaml)
        let writers = data["writers"]?.string?.trimmingCharacters(in: .whitespaces).lowercased() ?? "direct"
        return MemoryWriter(root: root, config: config, writers: writers == "inbox" ? "inbox" : "direct", agent: slug(agent, fallback: "kore-native"))
    }

    // MARK: Text formats (core.mjs)

    static let secretPatterns: [(String, String)] = [
        (#"\bsk-[A-Za-z0-9_-]{20,}"#, "API key (sk-)"),
        (#"\bgh[pousr]_[A-Za-z0-9]{30,}"#, "GitHub token"),
        (#"\bgithub_pat_[A-Za-z0-9_]{30,}"#, "GitHub token"),
        (#"\bAKIA[0-9A-Z]{16}\b"#, "AWS access key"),
        (#"-----BEGIN [A-Z ]*PRIVATE KEY-----"#, "private key"),
        (#"\bxox[baprs]-[A-Za-z0-9-]{10,}"#, "Slack token"),
    ]

    static let factKeys = ["source", "since", "until", "was", "confidence"]

    static func oneLine(_ s: String?) -> String { MemoryText.collapseOneLine(s ?? "") }

    /// A file-name slug like the kit's `slugify` (accents dropped, at most 48 characters).
    static func slugify(_ s: String, max: Int = 48) -> String {
        let folded = oneLine(s).decomposedStringWithCompatibilityMapping.unicodeScalars
            .filter { !(0x300...0x36F).contains($0.value) }.map(String.init).joined().lowercased()
        let dashed = folded.replacingOccurrences(of: #"[^a-z0-9]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let cut = String(dashed.prefix(max)).replacingOccurrences(of: #"-+$"#, with: "", options: .regularExpression)
        return cut.isEmpty ? "item" : cut
    }

    static func slug(_ name: String, fallback: String) -> String {
        let s = slugify(name, max: 40)
        return s == "item" ? fallback : s
    }

    /// `- <fact> [source: ...; since: ...; until: ...; was: ...; confidence: ...]`
    static func formatFact(_ text: String, _ meta: [String: String]) -> String {
        let parts = factKeys.compactMap { key in meta[key].flatMap { $0.isEmpty ? nil : "\(key): \(oneLine($0))" } }
        return "- \(oneLine(text)) [\(parts.joined(separator: "; "))]"
    }

    struct Fact { var text: String; var meta: [String: String]; var order: [String]; var error: String? }

    static func parseFact(_ line: String) -> Fact? {
        guard let m = MemoryText.first(#"^(\s*[-*]\s+)(.*?)\s*\[(source:[^\]]*)\]\s*$"#, in: line), let text = m[2], let metaRaw = m[3] else { return nil }
        var meta: [String: String] = [:], order: [String] = []
        for part in metaRaw.components(separatedBy: "; ") {
            guard let kv = MemoryText.first(#"^([a-z_]+):\s*(.*)$"#, in: part.trimmingCharacters(in: .whitespaces)), let k = kv[1], let v = kv[2] else {
                return Fact(text: text, meta: meta, order: order, error: "bad key segment")
            }
            meta[k] = v.trimmingCharacters(in: .whitespaces)
            order.append(k)
        }
        return Fact(text: text, meta: meta, order: order, error: nil)
    }

    /// Closes a bracketed fact line: adds `until:` and keeps everything else.
    static func closeFactLine(_ line: String, until: String) -> String? {
        guard var fact = parseFact(line), fact.error == nil else { return nil }
        fact.meta["until"] = until
        return formatFact(fact.text, fact.meta)
    }

    static func formatTransit(kind: String, text: String, target: String?, source: String, since: String, was: String? = nil) -> String {
        let t = oneLine(target)
        return "- [\(kind)] \(oneLine(text)) -> \(t.isEmpty ? "?" : t) [source: \(oneLine(source)); since: \(since)\(was.map { $0.isEmpty ? "" : "; was: \(oneLine($0))" } ?? "")]"
    }

    static func formatExclusion(_ topic: String, reason: String?, since: String) -> String {
        var parts: [String] = []
        if let reason, !reason.isEmpty { parts.append("reason: \(oneLine(reason))") }
        parts.append("since: \(since)")
        return "- \(oneLine(topic)) [\(parts.joined(separator: "; "))]"
    }

    // MARK: Clock

    private var today: String { Self.dayFormatter.string(from: now) }
    private var iso: String { Self.isoFormatter.string(from: now) }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private static let isoFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        return f
    }()

    private func date(_ value: String?, _ label: String) throws -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        guard MemoryText.first(#"^\d{4}-\d{2}-\d{2}$"#, in: value) != nil else { throw Failure("\(label) \"\(value)\" is not a date; use YYYY-MM-DD") }
        return value
    }

    // MARK: Files

    private var system: String { config.systemPath }

    private var vault: Vault { Vault(root: root) }

    private func safe(_ path: String) throws -> String {
        guard CyberBrainConfig.isSafeFolder(path) else { throw Failure("Refused: \(path) is outside the vault.") }
        return path
    }

    /// The text at `path`, nil when there is no such note. What is written
    /// depends on it: when it can't be read, nothing is.
    private func needed(_ path: String) throws -> String? {
        do { return try Vault.existingText(vault.url(for: path)) } catch {
            throw Failure("Refused: \(path) can't be read, so nothing is stored or forgotten.")
        }
    }

    /// Changes the note at `path`, or `seed` when there is none, in one write,
    /// never one the run log can't take: a retry would make it twice.
    /// `edit` returns its lines of the run record, after the one of a new file.
    @discardableResult
    private func change(_ path: String, seed: String, logsNew: Bool = false, _ edit: (inout String) throws -> [String]) throws -> [String] {
        var writes: [String] = []
        _ = try needed(runPath)
        try vault.change(safe(path)) { onDisk in
            var text = onDisk ?? seed
            writes = logsNew && onDisk == nil ? ["\(path) | (new file) | \(seed.split(separator: "\n").last ?? "")"] : []
            writes += try edit(&text)
            return text == onDisk ? nil : text
        }
        return writes
    }

    /// Writes a new note at `base`, or at its next free number; returns its path.
    private func create(_ base: String, _ text: String) throws -> String {
        _ = try safe(base + ".md")
        _ = try needed(runPath)
        return try vault.writeNew(text) { "\(base)\($0 > 1 ? "-\($0)" : "").md" }
    }

    /// The text with its trailing whitespace replaced by one newline (the kit's `replace(/\s*$/, "\n")`).
    static func endingInNewline(_ text: String) -> String {
        var end = text.endIndex
        while end > text.startIndex, text[text.index(before: end)].isWhitespace { end = text.index(before: end) }
        return String(text[..<end]) + "\n"
    }

    private static func append(_ lines: String, to text: inout String) { text = endingInNewline(text) + lines + "\n" }

    /// What a missing note starts from.
    private func newNote(_ path: String, description: String) -> String {
        let title = MemoryText.stem(path)
        return "---\ndescription: \(Self.oneLine(description.isEmpty ? title : description))\n---\n# \(title)\n"
    }

    /// Replaces the first line holding `needle` (case-insensitive) with what
    /// `make` gives for it, if anything; returns the old line, or nil.
    private static func replaceLine(in text: inout String, needle: String, make: (String) -> String?) -> (old: String, next: String?)? {
        var lines = text.components(separatedBy: "\n")
        let n = needle.lowercased()
        guard let i = lines.firstIndex(where: { $0.lowercased().contains(n) && $0.trimmingCharacters(in: .whitespaces) != "---" && !$0.hasPrefix("description:") }) else { return nil }
        let old = lines[i], next = make(old)
        if let next {
            lines[i] = next
            text = lines.joined(separator: "\n")
        }
        return (old, next)
    }

    /// Puts `line` in the place of the one holding `replaces`, or at the end.
    private static func put(_ line: String, replacing replaces: String?, in text: inout String, at path: String) -> String {
        if let old = replaces.flatMap({ replaceLine(in: &text, needle: $0, make: { _ in line }) })?.old {
            return "\(path) | \(old.trimmingCharacters(in: .whitespaces)) | \(line)"
        }
        append(line, to: &text)
        return "\(path) | (none) | \(line)"
    }

    // MARK: Guard (secrets and exclusions)

    func guardPayload(_ payload: String) throws {
        for (pattern, what) in Self.secretPatterns where payload.range(of: pattern, options: .regularExpression) != nil {
            throw Failure("Refused: looks like a secret (\(what)). Secrets are never stored in memory.")
        }
        let hay = Self.oneLine(payload).lowercased()
        if !hay.isEmpty {
            for ex in try exclusions() {
                let needle = Self.oneLine(ex.topic).lowercased()
                if needle.count >= 2, hay.contains(needle) {
                    throw Failure("Refused: matches exclusion \"\(ex.topic)\" in \(system)/memory/exclusions.md.")
                }
            }
        }
    }

    private var exclusionsPath: String { "\(system)/memory/exclusions.md" }

    /// Unreadable, they refuse: what is to be stored may be one of them.
    private func exclusions() throws -> [MemoryExclusion] { try needed(exclusionsPath).map(Self.exclusions) ?? [] }

    private static func exclusions(in source: String) -> [MemoryExclusion] { MemoryParse.exclusions(MiniYAML.split(source).body) }

    private static func isPrivate(_ text: String) -> Bool {
        if NoteText.isPrivate(text) { return true }
        let data = MiniYAML.parse(MiniYAML.split(text).yaml)
        return data["sensitivity"]?.string?.lowercased() == "private"
    }

    // MARK: Run record

    private var runPath: String { "\(system)/runs/\(iso.prefix(7)).md" }

    /// Appends the run record: the exact lines written, so the Memory view can show and undo them.
    private func logRun(skill: String, summary: String, writes: [String], extra: [(String, String)] = []) throws -> String {
        let month = String(iso.prefix(7))
        let path = runPath
        var lines = ["", "## \(iso) \(agent) \(skill)", "- agent: \(agent)", "- skill: \(skill)", "- by: user", "- outcome: ok",
                     "- summary: \(String(Self.oneLine(summary).prefix(180)))"]
        for (k, v) in extra { lines.append("- \(k): \(Self.oneLine(v))") }
        for w in writes { lines.append("- write: \(w)") }
        try change(path, seed: "---\ndescription: Run log for \(month), one record per agent run with the exact lines written. Open to review or undo a write.\nsensitivity: personal\n---\n# Runs \(month)\n") {
            Self.append(lines.joined(separator: "\n"), to: &$0)
            return []
        }
        return path
    }

    private func finish(skill: String, summary: String, _ result: Written, extra: [(String, String)] = []) throws -> Written {
        var out = result
        out.summary = summary
        let run = try logRun(skill: skill, summary: summary, writes: result.writes, extra: extra)
        out.paths = Array(Set(result.writes.map { String($0.components(separatedBy: " | ")[0]) } + [run])).sorted()
        return out
    }

    // MARK: remember

    enum Memory: String { case fact, block, observation, lesson }

    private static let identity = ["NOW": "identity/NOW.md", "SOUL": "identity/SOUL.md", "USER": "identity/USER.md"]

    private var transitPath: String { "\(system)/memory/inbox/\(agent)/\(today).md" }
    private var newTransit: String { "# Transit \(today)\n" }

    private func writeTransit(_ entry: String) throws -> [String] {
        let path = transitPath
        return try change(path, seed: newTransit) { [Self.put(entry, replacing: nil, in: &$0, at: path)] }
    }

    private func identityPath(_ target: String?) -> String? {
        let key = (target ?? "NOW").replacingOccurrences(of: #"^.*/|\.md$"#, with: "", options: .regularExpression).uppercased()
        return Self.identity[key].map { "\(system)/\($0)" }
    }

    func remember(_ memory: Memory, text: String, source: String?, target: String?, replaces: String?, since: String?) throws -> Written {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Failure("`text` is required") }
        if (source ?? "").trimmingCharacters(in: .whitespaces).isEmpty, memory != .lesson { throw Failure("`source` is required: where this came from") }
        try guardPayload("\(text) \(source ?? "") \(replaces ?? "") \(target ?? "")")
        let since = try date(since, "since") ?? today
        var written = Written(summary: "")
        var writes: [String] = []
        let queue = writers == "inbox"
        let target = target?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        var queued = false

        switch memory {
        case .fact:
            if queue || target == nil {
                writes = try writeTransit(Self.formatTransit(kind: "fact", text: text, target: target, source: source ?? "", since: since, was: replaces))
                queued = true
            } else if let target {
                writes = try writeFactDirect(text: text, target: target, source: source ?? "", since: since, replaces: replaces)
            }
        case .block:
            guard let path = identityPath(target) else { throw Failure("a block targets NOW, SOUL or USER") }
            if queue {
                writes = try writeTransit(Self.formatTransit(kind: "block", text: text, target: path, source: source ?? "", since: since, was: replaces))
                queued = true
            } else {
                writes = try change(path, seed: newNote(path, description: ""), logsNew: true) { [Self.put(Self.oneLine(text), replacing: replaces, in: &$0, at: path)] }
            }
        case .observation:
            let path = "\(system)/identity/observations.md"
            let line = Self.formatFact(text, ["source": source ?? "", "since": since])
            writes = try change(path, seed: newNote(path, description: "What agents have observed about the user."), logsNew: true) { [Self.put(line, replacing: nil, in: &$0, at: path)] }
        case .lesson:
            let path = "\(system)/memory/agents/\(agent).md"
            let seed = newNote(path, description: "Lessons of \(agent); replaced, not appended. Read at boot by \(agent). Limit 8000 characters.")
            let line = "- \(Self.oneLine(text)) [source: \(Self.oneLine(source ?? "own work")); since: \(since)]"
            writes = try change(path, seed: seed, logsNew: true) { [Self.put(line, replacing: replaces, in: &$0, at: path)] }
        }
        written.writes = writes
        let where_ = writes.last.map { String($0.components(separatedBy: " | ")[0]) } ?? ""
        return try finish(skill: "remember", summary: "\(queued ? "queued" : "stored") \(memory.rawValue): \(String(Self.oneLine(text).prefix(90))) -> \(where_)", written)
    }

    private func writeFactDirect(text: String, target: String, source: String, since: String, replaces: String?) throws -> [String] {
        let path = target.hasSuffix(".md") ? target : target + ".md"
        return try change(path, seed: newNote(path, description: ""), logsNew: true) { note in
            // A cloud model never edits a private note.
            if Self.isPrivate(note) { throw Failure("Refused: \(path) is private and the assistant cannot change it.") }
            var writes: [String] = [], was = replaces
            if let replaces, let (old, next) = Self.replaceLine(in: &note, needle: replaces, make: { Self.closeFactLine($0, until: since) }) {
                was = Self.parseFact(old)?.text ?? Self.oneLine(old.replacingOccurrences(of: #"^\s*[-*]\s+"#, with: "", options: .regularExpression))
                if let next { writes.append("\(path) | \(old.trimmingCharacters(in: .whitespaces)) | \(next.trimmingCharacters(in: .whitespaces))") }
            }
            let line = Self.formatFact(text, ["source": source, "since": since, "was": was ?? ""])
            return writes + [Self.put(line, replacing: nil, in: &note, at: path)]
        }
    }

    // MARK: forget

    /// `text` without the lines that say `needle`, and those lines. What is in
    /// its frontmatter and its title stays.
    private static func taking(_ needle: String, outOf text: String) -> (kept: String, removed: [String]) {
        var kept: [String] = [], removed: [String] = []
        var inFrontmatter = false
        for (i, line) in text.components(separatedBy: "\n").enumerated() {
            let words = line.trimmingCharacters(in: .whitespaces)
            let isFence = words == "---" && (i == 0 || inFrontmatter)
            if isFence { inFrontmatter.toggle() }
            let isKept = isFence || inFrontmatter || words.isEmpty || MemoryText.first(#"^#\s+"#, in: words) != nil
            if !isKept, line.lowercased().contains(needle) { removed.append(line) } else { kept.append(line) }
        }
        return (kept.joined(separator: "\n"), removed)
    }

    func forget(text: String, target: String?, reason: String?, noExclude: Bool) throws -> Written {
        let topic = Self.oneLine(text)
        guard topic.count >= 2 else { throw Failure("`text` is required (at least 2 characters)") }
        let needle = topic.lowercased()
        // Before any line goes: an exclusion that can't be recorded leaves nothing half done.
        if !noExclude { _ = try exclusions() }
        var writes: [String] = []
        var archived = 0
        var candidates: [String] = []
        let target = target?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        if let target {
            let rel = target.hasSuffix(".md") ? target : target + ".md"
            guard CyberBrainConfig.isSafeFolder(rel) else { throw Failure("`target` must be inside the vault") }
            guard Vault.present(vault.url(for: rel)) else { throw Failure("no file at \(rel)") }
            candidates = [rel]
        } else {
            let skip = ["archive", "runs", "skills"].map { "\(system)/\($0)/" }
            let fixed: Set<String> = [exclusionsPath, "AGENTS.md", "CLAUDE.md", "\(system)/SPEC.md", "\(system)/index.md"]
            // One that can't be read stays as it is, as a private one does.
            candidates = markdownFiles().filter { rel in
                !fixed.contains(rel) && !skip.contains { rel.hasPrefix($0) } && (try? vault.read(rel))?.lowercased().contains(needle) == true
            }
        }
        for rel in candidates {
            let archiveRel = "\(system)/archive/\(rel)"
            // Both turns at once: a move between the two takes them together too.
            try Vault.writing(vault.url(for: rel), vault.url(for: archiveRel)) {
                var removed: [String] = [], stored: [String] = []
                try vault.change(rel) { onDisk in
                    removed = []
                    guard let onDisk else { return nil }
                    if Self.isPrivate(onDisk) {
                        if target == nil { return nil }
                        throw Failure("Refused: \(rel) is private and cannot be modified by forget.")
                    }
                    let kept: String
                    (kept, removed) = Self.taking(needle, outOf: onDisk)
                    guard !removed.isEmpty else { return nil }
                    // In the archive before they leave the note, once each time they differ.
                    if removed != stored {
                        try change(archiveRel, seed: "---\ndescription: Archived excerpts forgotten from \(rel).\nsensitivity: personal\n---\n# Archived from \(rel)\n") {
                            Self.append("\n## Forgotten \(today) (\(agent))\n" + removed.joined(separator: "\n"), to: &$0)
                            return []
                        }
                        stored = removed
                    }
                    return kept
                }
                for line in removed {
                    writes.append("\(rel) | \(Self.oneLine(line)) | (archived)")
                    writes.append("\(archiveRel) | (none) | \(Self.oneLine(line))")
                }
                archived += removed.count
            }
        }
        var excluded = false
        if !noExclude {
            let path = exclusionsPath, line = Self.formatExclusion(topic, reason: reason, since: today)
            let recorded = try change(path, seed: "---\ndescription: Topics, people, or facts the user asked to forget or never store. Checked before remembering or importing so forgotten items are never re-added.\nsensitivity: personal\n---\n# Exclusions\n") { text in
                Self.exclusions(in: text).contains { $0.topic.lowercased() == needle } ? [] : [Self.put(line, replacing: nil, in: &text, at: path)]
            }
            writes += recorded
            excluded = !recorded.isEmpty
        }
        if writes.isEmpty { return Written(summary: "Nothing matched \"\(topic)\" and the exclusion is already recorded.") }
        var parts = ["archived \(archived) line\(archived == 1 ? "" : "s")"]
        if excluded { parts.append("recorded exclusion") }
        return try finish(skill: "forget", summary: "forgot \"\(String(topic.prefix(80)))\": \(parts.joined(separator: ", "))", Written(summary: "", writes: writes))
    }

    /// Every note of the vault, vault-relative, hidden folders left out.
    private func markdownFiles() -> [String] {
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
        let prefix = root.standardizedFileURL.path
        var found: [String] = []
        for case let file as URL in walker where file.pathExtension == "md" { found.append(String(file.standardizedFileURL.path.dropFirst(prefix.count + 1))) }
        return found.sorted()
    }

    // MARK: Loops

    private var loopsPath: String { "\(system)/memory/loops.md" }

    func openLoop(title: String, owner: String?, due: String?, resurface: String?, state: String?, context: String?, status: String?) throws -> Written {
        guard !Self.oneLine(title).isEmpty else { throw Failure("`title` is required") }
        let resurface = try date(resurface, "resurface"), due = try date(due, "due")
        try guardPayload("\(title) \(state ?? "") \(context ?? "")")
        let base = "loop-\(Self.slugify(title))"
        var id = base
        let writes = try change(loopsPath, seed: "---\ndescription: Open commitments and follow-ups, one block per loop.\nsensitivity: personal\n---\n# Loops\n", logsNew: true) { text in
            let existing = Set(MemoryParse.loops(text).map(\.id))
            var n = 2
            id = base
            while existing.contains(id) { id = "\(base)-\(n)"; n += 1 }
            let stateLine = Self.oneLine(state?.nilIfEmpty ?? (due.map { "due \($0)" } ?? "open")) + (due != nil && state?.nilIfEmpty != nil ? "; due \(due!)" : "")
            var block = ["## \(id)", "- title: \(Self.oneLine(title))", "- opened: \(today)"]
            if let r = resurface ?? due { block.append("- resurface: \(r)") }
            block.append("- status: \(status == "waiting-user" ? "waiting-user" : "open")")
            block.append("- owner: \(Self.oneLine(owner?.nilIfEmpty ?? "user"))")
            block.append("- state: \(stateLine)")
            if let c = context?.trimmingCharacters(in: .whitespacesAndNewlines), !c.isEmpty { block += ["", c] }
            Self.append("\n" + block.joined(separator: "\n"), to: &text)
            return ["\(loopsPath) | (none) | ## \(id)"]
        }
        var out = try finish(skill: "remember", summary: "opened \(id): \(String(Self.oneLine(title).prefix(100)))", Written(summary: "", writes: writes))
        out.summary += ". Its id is \(id)."
        return out
    }

    private func editLoop(_ id: String, _ edit: (inout [String]) throws -> [(String, String)]) throws -> [String] {
        try change(loopsPath, seed: "") { text in
            var lines = text.components(separatedBy: "\n")
            guard let start = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "## \(id)" }) else { throw Failure("no loop \(id)") }
            let end = lines.indices.first { $0 > start && lines[$0].hasPrefix("## ") } ?? lines.count
            var block = Array(lines[start..<end])
            let changes = try edit(&block)
            lines.replaceSubrange(start..<end, with: block)
            text = lines.joined(separator: "\n")
            return changes.map { "\(loopsPath) | \($0.0) | \($0.1)" }
        }
    }

    private static func setField(_ block: inout [String], _ key: String, _ value: String) -> (String, String)? {
        let line = "- \(key): \(oneLine(value))"
        if let i = block.firstIndex(where: { $0.hasPrefix("- \(key):") }) {
            let old = block[i]
            block[i] = line
            return old == line ? nil : (old, line)
        }
        var j = 0
        while j + 1 < block.count, block[j + 1].hasPrefix("- ") { j += 1 }
        block.insert(line, at: j + 1)
        return ("(none)", line)
    }

    func updateLoop(id: String, state: String?, status: String?, resurface: String?, owner: String?) throws -> Written {
        let resurface = try date(resurface, "resurface")
        if let status, !["open", "waiting-user", "closed"].contains(status) { throw Failure("status is open, waiting-user or closed") }
        try guardPayload(state ?? "")
        let writes = try editLoop(id) { block in
            var w: [(String, String)] = []
            // Keep exactly one state line.
            var seen = false
            for i in block.indices.reversed() where block[i].hasPrefix("- state:") {
                if seen { w.append((block[i], "(none)")); block.remove(at: i) }
                seen = true
            }
            if let state, !state.isEmpty, let c = Self.setField(&block, "state", state) { w.append(c) }
            if let status, let c = Self.setField(&block, "status", status) { w.append(c) }
            if let resurface, let c = Self.setField(&block, "resurface", resurface) { w.append(c) }
            if let owner, !owner.isEmpty, let c = Self.setField(&block, "owner", owner) { w.append(c) }
            return w
        }
        return try finish(skill: "remember", summary: "updated \(id)", Written(summary: "", writes: writes))
    }

    func closeLoop(id: String, outcome: String) throws -> Written {
        guard !Self.oneLine(outcome).isEmpty else { throw Failure("`outcome` is required") }
        try guardPayload(outcome)
        let writes = try editLoop(id) { block in
            var w: [(String, String)] = []
            if let c = Self.setField(&block, "status", "closed") { w.append(c) }
            if let c = Self.setField(&block, "state", "closed \(today): \(outcome)") { w.append(c) }
            while let last = block.last, last.trimmingCharacters(in: .whitespaces).isEmpty { block.removeLast() }
            let line = "Outcome \(today): \(Self.oneLine(outcome))"
            block += ["", line, ""]
            w.append(("(none)", line))
            return w
        }
        return try finish(skill: "remember", summary: "closed \(id): \(String(Self.oneLine(outcome).prefix(100)))", Written(summary: "", writes: writes))
    }

    // MARK: Decisions

    func recordDecision(title: String, description: String, decision: String, context: String?, options: String?, tradeoffs: String?) throws -> Written {
        for (name, value) in [("title", title), ("description", description), ("decision", decision)] where Self.oneLine(value).isEmpty { throw Failure("`\(name)` is required") }
        try guardPayload([title, description, decision, context ?? "", options ?? "", tradeoffs ?? ""].joined(separator: " "))
        let dir = "\(system)/memory/decisions"
        func trimmed(_ s: String?) -> String { (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let body = ["---", "description: \(Self.oneLine(description))", "status: accepted", "date: \(today)", "---",
                    "# \(Self.oneLine(title))", "", "## Context", "", trimmed(context), "",
                    "## Options", "", trimmed(options), "", "## Decision", "", trimmed(decision), "",
                    "## Trade-offs", "", trimmed(tradeoffs), ""].joined(separator: "\n")
        let path = try create("\(dir)/\(today)-\(Self.slugify(title))", body)
        return try finish(skill: "remember", summary: "decision: \(String(Self.oneLine(title).prefix(120))) -> \(path)", Written(summary: "", writes: ["\(path) | (new file) | # \(Self.oneLine(title))"]))
    }

    // MARK: Episode

    /// `"fact -> Note.md"` into its parts; `-> ?` or no arrow leaves the note to `dream`.
    static func parseLearnedFact(_ raw: String) -> (text: String, home: String?)? {
        let m = MemoryText.first(#"^(.*?)\s*->\s*(.+)$"#, in: raw)
        let text = oneLine(m?[1] ?? raw)
        let target = m.flatMap { $0[2] }.map(oneLine) ?? "?"
        guard !text.isEmpty else { return nil }
        return (text, target == "?" ? nil : (target.hasSuffix(".md") ? target : target + ".md"))
    }

    private func yamlQuote(_ s: String) -> String {
        "\"" + Self.oneLine(s).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Writes the session's episode like `brain.mjs episode` in an inbox brain
    /// (and as Kore Cloud does): one note, each fact queued in transit with the
    /// episode as its source, one run record listing every line.
    func logEpisode(title: String, summary: String, facts: [String], next: [String], touched: [String]) throws -> Written {
        let title = Self.oneLine(title), summary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !summary.isEmpty else { throw Failure("`title` and `summary` are required") }
        let nextItems = next.map(Self.oneLine).filter { !$0.isEmpty }
        let learned = facts.compactMap(Self.parseLearnedFact)
        try guardPayload("\(title) \(summary) \(nextItems.joined(separator: " "))")
        for fact in learned { try guardPayload("\(fact.text) \(fact.home ?? "")") }

        let ended = iso
        let started = ended
        var homes = Set(touched.map { $0.hasSuffix(".md") ? $0 : $0 + ".md" })
        for fact in learned { if let h = fact.home { homes.insert(h) } }
        let year = String(today.prefix(4)), month = String(today.dropFirst(5).prefix(2))
        let stamp = String(started.dropFirst(11).prefix(5)).replacingOccurrences(of: ":", with: "")
        let base = "\(config.episodesPath)/\(year)/\(month)/\(today)-\(stamp)-\(Self.slugify(title))"
        var note = ["---", "description: \(title). What \(agent) did in this session and what it learned.", "type: episode", "agent: \(agent)",
                    "date: \(String(ended.prefix(10)))", "started: \(started)", "ended: \(ended)", "duration_min: 0", "by: user"]
        if !homes.isEmpty { note += ["touched:"] + homes.sorted().map { "  - \(yamlQuote("[[\(MemoryText.stem($0))]]"))" } }
        note += ["---", "# \(title)", "", summary, ""]
        if !learned.isEmpty {
            note += ["## Learned", ""] + learned.map { "- \($0.text)\($0.home.map { " -> [[\(MemoryText.stem($0))]]" } ?? "") (waiting for dream)" } + [""]
        }
        if !nextItems.isEmpty { note += ["## Next", ""] + nextItems.map { "- \($0)" } + [""] }
        let path = try create(base, note.joined(separator: "\n"))
        var writes = ["\(path) | (new file) | # \(title)"]
        if !learned.isEmpty {
            let entries = learned.map { Self.formatTransit(kind: "fact", text: $0.text, target: $0.home, source: "[[\(MemoryText.stem(path))]]", since: today) }
            let transit = transitPath
            writes += try change(transit, seed: newTransit) { text in
                let existing = Set(text.components(separatedBy: "\n"))
                for entry in entries where !existing.contains(entry) { Self.append(entry, to: &text) }
                return entries.map { "\(transit) | (none) | \($0)" }
            }
        }
        let summaryLine = "episode: \(String(title.prefix(100))) (\(learned.count) fact\(learned.count == 1 ? "" : "s"), 0 runs) -> \(path)"
        var out = try finish(skill: "episode", summary: summaryLine, Written(summary: "", writes: writes), extra: [("episode", path)])
        out.summary = "Logged the session as \(path): \(learned.count) fact\(learned.count == 1 ? "" : "s") waiting for dream, \(nextItems.count) next step\(nextItems.count == 1 ? "" : "s")."
        return out
    }
}

private extension String {
    var nilIfEmpty: String? { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self }
}
