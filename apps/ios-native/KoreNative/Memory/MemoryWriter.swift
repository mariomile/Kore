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

    private func url(_ path: String) -> URL { root.appendingPathComponent(path) }

    private func read(_ path: String) -> String? { try? String(contentsOf: url(path), encoding: .utf8) }

    private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: url(path).path) }

    private func write(_ path: String, _ text: String) throws {
        guard CyberBrainConfig.isSafeFolder(path) else { throw Failure("Refused: \(path) is outside the vault.") }
        try FileManager.default.createDirectory(at: url(path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url(path), atomically: true, encoding: .utf8)
        Vault.wrote(url(path))
    }

    /// Writes a new note, never over one that got there first; false then.
    @discardableResult
    private func create(_ path: String, _ text: String) throws -> Bool {
        try Vault.writing(url(path)) {
            guard !exists(path) else { return false }
            try write(path, text)
            return true
        }
    }

    /// The text with its trailing whitespace replaced by one newline (the kit's `replace(/\s*$/, "\n")`).
    static func endingInNewline(_ text: String) -> String {
        var end = text.endIndex
        while end > text.startIndex, text[text.index(before: end)].isWhitespace { end = text.index(before: end) }
        return String(text[..<end]) + "\n"
    }

    private func appendLines(_ path: String, _ text: String) throws {
        try Vault.writing(url(path)) {
            try write(path, Self.endingInNewline(read(path) ?? "") + text + "\n")
        }
    }

    /// Creates a note with a description when it is missing; logs it as a new file.
    private func ensureNote(_ path: String, description: String, _ writes: inout [String]) throws {
        let title = MemoryText.stem(path)
        guard try create(path, "---\ndescription: \(Self.oneLine(description.isEmpty ? title : description))\n---\n# \(title)\n") else { return }
        writes.append("\(path) | (new file) | # \(title)")
    }

    /// Replaces the first line holding `needle` (case-insensitive); returns the old line, or nil.
    private func replaceLine(_ path: String, needle: String, make: (String) -> String?) throws -> (old: String, changed: Bool, next: String?)? {
        try Vault.writing(url(path)) {
            guard let text = read(path) else { return nil }
            var lines = text.components(separatedBy: "\n")
            let n = needle.lowercased()
            guard let i = lines.firstIndex(where: { $0.lowercased().contains(n) && $0.trimmingCharacters(in: .whitespaces) != "---" && !$0.hasPrefix("description:") }) else { return nil }
            let old = lines[i]
            guard let next = make(old) else { return (old, false, nil) }
            lines[i] = next
            try write(path, lines.joined(separator: "\n"))
            return (old, true, next)
        }
    }

    // MARK: Guard (secrets and exclusions)

    func guardPayload(_ payload: String) throws {
        for (pattern, what) in Self.secretPatterns where payload.range(of: pattern, options: .regularExpression) != nil {
            throw Failure("Refused: looks like a secret (\(what)). Secrets are never stored in memory.")
        }
        let hay = Self.oneLine(payload).lowercased()
        if !hay.isEmpty {
            for ex in exclusions() {
                let needle = Self.oneLine(ex.topic).lowercased()
                if needle.count >= 2, hay.contains(needle) {
                    throw Failure("Refused: matches exclusion \"\(ex.topic)\" in \(system)/memory/exclusions.md.")
                }
            }
        }
    }

    private var exclusionsPath: String { "\(system)/memory/exclusions.md" }

    private func exclusions() -> [MemoryExclusion] {
        guard let source = read(exclusionsPath) else { return [] }
        return MemoryParse.exclusions(MiniYAML.split(source).body)
    }

    private func isPrivateNote(_ path: String) -> Bool {
        guard let text = read(path) else { return false }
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
        try create(path, "---\ndescription: Run log for \(month), one record per agent run with the exact lines written. Open to review or undo a write.\nsensitivity: personal\n---\n# Runs \(month)\n")
        var lines = ["", "## \(iso) \(agent) \(skill)", "- agent: \(agent)", "- skill: \(skill)", "- by: user", "- outcome: ok",
                     "- summary: \(String(Self.oneLine(summary).prefix(180)))"]
        for (k, v) in extra { lines.append("- \(k): \(Self.oneLine(v))") }
        for w in writes { lines.append("- write: \(w)") }
        try appendLines(path, lines.joined(separator: "\n"))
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

    private func writeTransit(_ entry: String, _ writes: inout [String]) throws {
        let path = "\(system)/memory/inbox/\(agent)/\(today).md"
        try create(path, "# Transit \(today)\n")
        try appendLines(path, entry)
        writes.append("\(path) | (none) | \(entry)")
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
                try writeTransit(Self.formatTransit(kind: "fact", text: text, target: target, source: source ?? "", since: since, was: replaces), &writes)
                queued = true
            } else if let target {
                try writeFactDirect(text: text, target: target, source: source ?? "", since: since, replaces: replaces, &writes)
            }
        case .block:
            guard let path = identityPath(target) else { throw Failure("a block targets NOW, SOUL or USER") }
            if queue {
                try writeTransit(Self.formatTransit(kind: "block", text: text, target: path, source: source ?? "", since: since, was: replaces), &writes)
                queued = true
            } else {
                try ensureNote(path, description: MemoryText.stem(path), &writes)
                let r = try replaces.flatMap { try replaceLine(path, needle: $0, make: { _ in Self.oneLine(text) }) }
                if let r, r.changed { writes.append("\(path) | \(r.old.trimmingCharacters(in: .whitespaces)) | \(Self.oneLine(text))") }
                else { try appendLines(path, Self.oneLine(text)); writes.append("\(path) | (none) | \(Self.oneLine(text))") }
            }
        case .observation:
            let path = "\(system)/identity/observations.md"
            try ensureNote(path, description: "What agents have observed about the user.", &writes)
            let line = Self.formatFact(text, ["source": source ?? "", "since": since])
            try appendLines(path, line)
            writes.append("\(path) | (none) | \(line)")
        case .lesson:
            let path = "\(system)/memory/agents/\(agent).md"
            try ensureNote(path, description: "Lessons of \(agent); replaced, not appended. Read at boot by \(agent). Limit 8000 characters.", &writes)
            let line = "- \(Self.oneLine(text)) [source: \(Self.oneLine(source ?? "own work")); since: \(since)]"
            let r = try replaces.flatMap { try replaceLine(path, needle: $0, make: { _ in line }) }
            if let r, r.changed { writes.append("\(path) | \(r.old.trimmingCharacters(in: .whitespaces)) | \(line)") }
            else { try appendLines(path, line); writes.append("\(path) | (none) | \(line)") }
        }
        written.writes = writes
        let where_ = writes.last.map { String($0.components(separatedBy: " | ")[0]) } ?? ""
        return try finish(skill: "remember", summary: "\(queued ? "queued" : "stored") \(memory.rawValue): \(String(Self.oneLine(text).prefix(90))) -> \(where_)", written)
    }

    private func writeFactDirect(text: String, target: String, source: String, since: String, replaces: String?, _ writes: inout [String]) throws {
        var path = target
        if !path.hasSuffix(".md") { path += ".md" }
        guard CyberBrainConfig.isSafeFolder(path) else { throw Failure("Refused: \(path) is outside the vault.") }
        // A cloud model never edits a private note.
        if isPrivateNote(path) { throw Failure("Refused: \(path) is private and the assistant cannot change it.") }
        try ensureNote(path, description: MemoryText.stem(path), &writes)
        var was: String?
        if let replaces {
            let r = try replaceLine(path, needle: replaces, make: { old in Self.parseFact(old) != nil ? Self.closeFactLine(old, until: since) : nil })
            if let r {
                was = Self.parseFact(r.old)?.text ?? Self.oneLine(r.old.replacingOccurrences(of: #"^\s*[-*]\s+"#, with: "", options: .regularExpression))
                if r.changed { writes.append("\(path) | \(r.old.trimmingCharacters(in: .whitespaces)) | \(r.next?.trimmingCharacters(in: .whitespaces) ?? "")") }
            } else { was = replaces }
        }
        let line = Self.formatFact(text, ["source": source, "since": since, "was": was ?? ""])
        try appendLines(path, line)
        writes.append("\(path) | (none) | \(line)")
    }

    // MARK: forget

    func forget(text: String, target: String?, reason: String?, noExclude: Bool) throws -> Written {
        let topic = Self.oneLine(text)
        guard topic.count >= 2 else { throw Failure("`text` is required (at least 2 characters)") }
        let needle = topic.lowercased()
        var writes: [String] = []
        var archived = 0
        var candidates: [String] = []
        if let target = target?.trimmingCharacters(in: .whitespaces).nilIfEmpty {
            let rel = target.hasSuffix(".md") ? target : target + ".md"
            guard CyberBrainConfig.isSafeFolder(rel) else { throw Failure("`target` must be inside the vault") }
            guard exists(rel) else { throw Failure("no file at \(rel)") }
            if isPrivateNote(rel) { throw Failure("Refused: \(rel) is private and cannot be modified by forget.") }
            candidates = [rel]
        } else {
            let skip = ["archive", "runs", "skills"].map { "\(system)/\($0)/" }
            let fixed: Set<String> = [exclusionsPath, "AGENTS.md", "CLAUDE.md", "\(system)/SPEC.md", "\(system)/index.md"]
            candidates = markdownFiles().filter { rel in !fixed.contains(rel) && !skip.contains { rel.hasPrefix($0) } }
        }
        for rel in candidates {
            let archiveRel = "\(system)/archive/\(rel)"
            // Both turns at once: a move between the two takes them together too.
            try Vault.writing(url(rel), url(archiveRel)) {
                guard let source = read(rel), !isPrivateNote(rel) else { return }
                let lines = source.components(separatedBy: "\n")
                var kept: [String] = [], removed: [String] = []
                var inFrontmatter = lines.first?.trimmingCharacters(in: .whitespaces) == "---"
                for (i, line) in lines.enumerated() {
                    if i == 0, inFrontmatter { kept.append(line); continue }
                    if inFrontmatter { kept.append(line); if line.trimmingCharacters(in: .whitespaces) == "---" { inFrontmatter = false }; continue }
                    let t = line.trimmingCharacters(in: .whitespaces)
                    if !t.isEmpty, MemoryText.first(#"^#\s+"#, in: t) == nil, line.lowercased().contains(needle) { removed.append(line) } else { kept.append(line) }
                }
                guard !removed.isEmpty else { return }
                try create(archiveRel, "---\ndescription: Archived excerpts forgotten from \(rel).\nsensitivity: personal\n---\n# Archived from \(rel)\n")
                try appendLines(archiveRel, "\n## Forgotten \(today) (\(agent))\n" + removed.joined(separator: "\n"))
                try write(rel, kept.joined(separator: "\n"))
                for line in removed {
                    writes.append("\(rel) | \(Self.oneLine(line)) | (archived)")
                    writes.append("\(archiveRel) | (none) | \(Self.oneLine(line))")
                }
                archived += removed.count
            }
        }
        var excluded = false
        if !noExclude, !exclusions().contains(where: { $0.topic.lowercased() == needle }) {
            try create(exclusionsPath, "---\ndescription: Topics, people, or facts the user asked to forget or never store. Checked before remembering or importing so forgotten items are never re-added.\nsensitivity: personal\n---\n# Exclusions\n")
            let line = Self.formatExclusion(topic, reason: reason, since: today)
            try appendLines(exclusionsPath, line)
            writes.append("\(exclusionsPath) | (none) | \(line)")
            excluded = true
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
        var writes: [String] = []
        if try create(loopsPath, "---\ndescription: Open commitments and follow-ups, one block per loop.\nsensitivity: personal\n---\n# Loops\n") {
            writes.append("\(loopsPath) | (new file) | # Loops")
        }
        let existing = Set(MemoryParse.loops(read(loopsPath) ?? "").map(\.id))
        let base = "loop-\(Self.slugify(title))"
        var id = base, n = 2
        while existing.contains(id) { id = "\(base)-\(n)"; n += 1 }
        let stateLine = Self.oneLine(state?.nilIfEmpty ?? (due.map { "due \($0)" } ?? "open")) + (due != nil && state?.nilIfEmpty != nil ? "; due \(due!)" : "")
        var block = ["## \(id)", "- title: \(Self.oneLine(title))", "- opened: \(today)"]
        if let r = resurface ?? due { block.append("- resurface: \(r)") }
        block.append("- status: \(status == "waiting-user" ? "waiting-user" : "open")")
        block.append("- owner: \(Self.oneLine(owner?.nilIfEmpty ?? "user"))")
        block.append("- state: \(stateLine)")
        if let c = context?.trimmingCharacters(in: .whitespacesAndNewlines), !c.isEmpty { block += ["", c] }
        try appendLines(loopsPath, "\n" + block.joined(separator: "\n"))
        writes.append("\(loopsPath) | (none) | ## \(id)")
        var out = try finish(skill: "remember", summary: "opened \(id): \(String(Self.oneLine(title).prefix(100)))", Written(summary: "", writes: writes))
        out.summary += ". Its id is \(id)."
        return out
    }

    private func editLoop(_ id: String, _ edit: (inout [String]) throws -> [(String, String)]) throws -> [String] {
        try Vault.writing(url(loopsPath)) {
            guard let text = read(loopsPath) else { throw Failure("no loop \(id)") }
            var lines = text.components(separatedBy: "\n")
            guard let start = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "## \(id)" }) else { throw Failure("no loop \(id)") }
            let end = lines.indices.first { $0 > start && lines[$0].hasPrefix("## ") } ?? lines.count
            var block = Array(lines[start..<end])
            let changes = try edit(&block)
            lines.replaceSubrange(start..<end, with: block)
            try write(loopsPath, lines.joined(separator: "\n"))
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
        let base = "\(dir)/\(today)-\(Self.slugify(title))"
        var path = base + ".md", n = 2
        while exists(path) { path = "\(base)-\(n).md"; n += 1 }
        func trimmed(_ s: String?) -> String { (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let body = ["---", "description: \(Self.oneLine(description))", "status: accepted", "date: \(today)", "---",
                    "# \(Self.oneLine(title))", "", "## Context", "", trimmed(context), "",
                    "## Options", "", trimmed(options), "", "## Decision", "", trimmed(decision), "",
                    "## Trade-offs", "", trimmed(tradeoffs), ""].joined(separator: "\n")
        try write(path, body)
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
        var path = base + ".md", n = 2
        while exists(path) { path = "\(base)-\(n).md"; n += 1 }

        let entries = learned.map { Self.formatTransit(kind: "fact", text: $0.text, target: $0.home, source: "[[\(MemoryText.stem(path))]]", since: today) }
        var note = ["---", "description: \(title). What \(agent) did in this session and what it learned.", "type: episode", "agent: \(agent)",
                    "date: \(String(ended.prefix(10)))", "started: \(started)", "ended: \(ended)", "duration_min: 0", "by: user"]
        if !homes.isEmpty { note += ["touched:"] + homes.sorted().map { "  - \(yamlQuote("[[\(MemoryText.stem($0))]]"))" } }
        note += ["---", "# \(title)", "", summary, ""]
        if !learned.isEmpty {
            note += ["## Learned", ""] + learned.map { "- \($0.text)\($0.home.map { " -> [[\(MemoryText.stem($0))]]" } ?? "") (waiting for dream)" } + [""]
        }
        if !nextItems.isEmpty { note += ["## Next", ""] + nextItems.map { "- \($0)" } + [""] }
        try write(path, note.joined(separator: "\n"))
        var writes = ["\(path) | (new file) | # \(title)"]
        let transit = "\(system)/memory/inbox/\(agent)/\(today).md"
        if !entries.isEmpty {
            try create(transit, "# Transit \(today)\n")
            let existing = Set((read(transit) ?? "").components(separatedBy: "\n"))
            for entry in entries where !existing.contains(entry) { try appendLines(transit, entry) }
            writes += entries.map { "\(transit) | (none) | \($0)" }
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
