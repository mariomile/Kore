import Foundation

// What a cyber-brain vault remembers, read straight from the kit's own files
// (System/memory, System/runs, System/identity). A Swift port of
// packages/core/src/cyber-brain: config.ts, format.ts, sessions.ts and
// memory-view.ts. Reading only: the kit's script stays the one writer. Foundation
// only, so the same file compiles into a command-line check against the kit's
// shared vectors.

// MARK: - A small YAML reader

/// The slice of YAML the kit's front matter uses: `key: value`, quoted
/// strings, inline and block lists, and one level of nested keys (`paths:`).
indirect enum YAMLValue: Equatable {
    case scalar(String)
    case list([String])
    case map([String: YAMLValue])

    var string: String? {
        if case let .scalar(s) = self { return s }
        return nil
    }

    /// A list, or a lone string as a list of one (core's `stringList`).
    var strings: [String] {
        switch self {
        case let .list(items): items
        case let .scalar(s): s.isEmpty ? [] : [s]
        case .map: []
        }
    }
}

enum MiniYAML {
    /// The front matter of a note and its body, as `splitFrontmatter` in core.
    static func split(_ text: String) -> (yaml: String?, body: String) {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        guard normalized.hasPrefix("---\n"),
              let close = normalized.range(of: "\n---", range: normalized.index(normalized.startIndex, offsetBy: 4)..<normalized.endIndex)
        else { return (nil, normalized) }
        let yaml = String(normalized[normalized.index(normalized.startIndex, offsetBy: 4)..<close.lowerBound])
        var bodyStart = close.upperBound
        if let newline = normalized[bodyStart...].firstIndex(of: "\n") { bodyStart = normalized.index(after: newline) } else { bodyStart = normalized.endIndex }
        return (yaml, String(normalized[bodyStart...]))
    }

    static func parse(_ yaml: String?) -> [String: YAMLValue] {
        guard let yaml else { return [:] }
        let lines = yaml.components(separatedBy: "\n")
        return block(lines, from: 0, indent: 0).value
    }

    private static func indentOf(_ line: String) -> Int { line.prefix { $0 == " " }.count }

    private static func isBlank(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.isEmpty || t.hasPrefix("#")
    }

    /// Parses the map whose keys sit at `indent`; returns where it stopped.
    private static func block(_ lines: [String], from start: Int, indent: Int) -> (value: [String: YAMLValue], end: Int) {
        var map: [String: YAMLValue] = [:]
        var i = start
        while i < lines.count {
            let line = lines[i]
            if isBlank(line) { i += 1; continue }
            let here = indentOf(line)
            if here < indent { break }
            guard here == indent, let colon = line.firstIndex(of: ":") else { i += 1; continue }
            let key = line[line.index(line.startIndex, offsetBy: here)..<colon].trimmingCharacters(in: .whitespaces)
            let rest = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            i += 1
            if !rest.isEmpty {
                map[unquote(key)] = scalarOrInline(rest)
                continue
            }
            // An empty value: a block list or a nested map on the lines below.
            var j = i
            while j < lines.count, isBlank(lines[j]) { j += 1 }
            guard j < lines.count, indentOf(lines[j]) >= indent else { map[key] = .scalar(""); continue }
            let first = lines[j].trimmingCharacters(in: .whitespaces)
            if first.hasPrefix("- ") || first == "-" {
                var items: [String] = []
                var k = j
                while k < lines.count {
                    let item = lines[k]
                    if isBlank(item) { k += 1; continue }
                    let t = item.trimmingCharacters(in: .whitespaces)
                    // A list may sit at the key's own indent (`key:` then `- a`).
                    guard indentOf(item) >= indent, t.hasPrefix("- ") || t == "-" else { break }
                    items.append(unquote(String(t.dropFirst(1)).trimmingCharacters(in: .whitespaces)))
                    k += 1
                }
                map[key] = .list(items)
                i = k
            } else if indentOf(lines[j]) > indent {
                let nested = block(lines, from: j, indent: indentOf(lines[j]))
                map[key] = .map(nested.value)
                i = nested.end
            } else {
                map[key] = .scalar("")
            }
        }
        return (map, i)
    }

    private static func scalarOrInline(_ raw: String) -> YAMLValue {
        if raw.hasPrefix("["), raw.hasSuffix("]"), !raw.hasPrefix("[[") {
            let inner = String(raw.dropFirst().dropLast())
            return .list(inner.split(separator: ",").map { unquote($0.trimmingCharacters(in: .whitespaces)) }.filter { !$0.isEmpty })
        }
        return .scalar(unquote(raw))
    }

    static func unquote(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.count >= 2, s.hasPrefix("\""), s.hasSuffix("\"") {
            return String(s.dropFirst().dropLast())
                .replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "\\\\", with: "\\")
        }
        if s.count >= 2, s.hasPrefix("'"), s.hasSuffix("'") {
            return String(s.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        // A trailing comment on a plain scalar.
        if let hash = s.range(of: " #") { return String(s[..<hash.lowerBound]).trimmingCharacters(in: .whitespaces) }
        return s
    }
}

// MARK: - Config

/// A vault's cyber-brain configuration, as its `AGENTS.md` declares it.
struct CyberBrainConfig: Equatable {
    let version: String
    let systemPath: String
    let episodesPath: String

    /// `AGENTS.md`, the only file a cyber-brain vault declares itself in.
    static let contractPath = "AGENTS.md"

    /// A vault-relative folder the kit may own: forward slashes, no leading
    /// slash, no empty, `.` or `..` segment.
    static func isSafeFolder(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\") else { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { $0 != "" && $0 != "." && $0 != ".." }
    }

    /// The configuration in an `AGENTS.md` source agents may read, or nil when
    /// it declares none or is private.
    static func parse(_ source: String) -> CyberBrainConfig? {
        if MiniYAML.parse(MiniYAML.split(source).yaml)["private"]?.string?.lowercased() == "true" { return nil }
        return declared(source)
    }

    /// The configuration an `AGENTS.md` source declares, private or not; nil
    /// without a `cyber_brain:` key or a readable front matter.
    static func declared(_ source: String) -> CyberBrainConfig? {
        let data = MiniYAML.parse(MiniYAML.split(source).yaml)
        guard let version = data["cyber_brain"]?.string?.trimmingCharacters(in: .whitespaces), !version.isEmpty else { return nil }
        var system = "System"
        var episodes: String?
        if case let .map(paths)? = data["paths"] {
            if let s = paths["system"]?.string?.trimmingCharacters(in: .whitespaces), isSafeFolder(s) { system = s }
            if let e = paths["episodes"]?.string?.trimmingCharacters(in: .whitespaces), isSafeFolder(e) { episodes = e }
        }
        return CyberBrainConfig(version: version, systemPath: system, episodesPath: episodes ?? "\(system)/memory/episodes")
    }

    /// Whether the vault's kit writes episodes (since 0.3).
    var writesEpisodes: Bool { !Self.isOlder(version, than: "0.3") }

    /// Whether one kit version is older than another: major.minor as numbers,
    /// so 0.10 is newer than 0.3. A version nobody can read is never older.
    static func isOlder(_ version: String, than other: String) -> Bool {
        func parts(_ text: String) -> (Int, Int)? {
            let numbers = text.split(separator: ".").prefix(2).map { Int($0.prefix { $0.isNumber }) }
            guard numbers.count == 2, let major = numbers[0], let minor = numbers[1] else { return nil }
            return (major, minor)
        }
        guard let have = parts(version), let want = parts(other) else { return false }
        return have < want
    }
}

// MARK: - Records

struct MemoryLoop: Equatable {
    let id: String
    let title: String
    let status: String
    let opened: String?
    let resurface: String?
    let owner: String?
    let state: String?
}

struct MemoryDecision: Equatable {
    let path: String
    let title: String
    let description: String
    let date: String?
}

struct MemoryRunWrite: Equatable {
    let path: String
    let before: String
    let after: String
}

struct MemoryRun: Equatable {
    let key: String
    let at: String
    let agent: String
    let skill: String
    let outcome: String
    let summary: String
    let commit: String?
    let episode: String?
    let writes: [MemoryRunWrite]
}

struct MemoryEpisodeFact: Equatable {
    let text: String
    let note: String?
    let queued: Bool
}

struct MemoryEpisode: Equatable {
    let path: String
    let title: String
    let summary: String
    let agent: String
    let started: String?
    let ended: String?
    let durationMin: Int?
    let touched: [String]
    let learned: [MemoryEpisodeFact]
    let runKeys: [String]
}

/// An episode with what it changed, as the Memory view shows it.
struct MemoryEpisodeEntry: Equatable, Identifiable, Hashable {
    enum Recorded { case episode, runs }
    let episode: MemoryEpisode
    let writes: [MemoryRunWrite]
    let recorded: Recorded

    var id: String { episode.path }
    var path: String { episode.path }
    var title: String { episode.title }
    var agent: String { episode.agent }
    func hash(into hasher: inout Hasher) { hasher.combine(episode.path) }
}

struct MemoryExclusion: Equatable {
    let topic: String
    let reason: String?
    let since: String?
}

struct MemoryTransit: Equatable {
    let path: String
    let agent: String
    let kind: String
    let text: String
    let target: String
    let since: String?
}

struct MemoryOverview {
    var now: (path: String, body: String)?
    var transit: [MemoryTransit] = []
    var exclusions: [MemoryExclusion] = []
    var exclusionsPath = ""
    var openLoops: [MemoryLoop] = []
    var closedLoops = 0
    var loopsPath = ""
    var decisions: [MemoryDecision] = []
    var runs: [MemoryRun] = []
    var episodes: [MemoryEpisodeEntry] = []
}

/// One changed line of a file, as a diff shows it.
struct MemoryChangeLine: Equatable {
    let added: Bool
    let text: String
}

struct MemoryFileChange: Equatable {
    let path: String
    let lines: [MemoryChangeLine]
    var added: Int { lines.filter(\.added).count }
    var removed: Int { lines.filter { !$0.added }.count }
}

// MARK: - Text helpers

enum MemoryText {
    /// Matches of `pattern` in `text`, each as its capture groups (nil for a group that did not take part).
    static func matches(_ pattern: String, in text: String, options: NSRegularExpression.Options = []) -> [[String?]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { match in
            (0..<match.numberOfRanges).map { i in
                let r = match.range(at: i)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
        }
    }

    static func first(_ pattern: String, in text: String, options: NSRegularExpression.Options = []) -> [String?]? {
        matches(pattern, in: text, options: options).first
    }

    /// Collapse newlines and excess whitespace into one line.
    static func collapseOneLine(_ value: String) -> String {
        value.replacingOccurrences(of: #"[\r\n]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Clip to `max` UTF-16 units, ending in `…` when cut (the kit's `clip`).
    static func clip(_ value: String, _ max: Int) -> String {
        let ns = value as NSString
        guard ns.length > max else { return value }
        let cut = ns.substring(to: max - 1)
        return cut.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression) + "…"
    }

    /// `[[Note]]` or `[Note](path)` to the note's name; anything else as is.
    static func linkName(_ link: String) -> String {
        let trimmed = link.trimmingCharacters(in: .whitespaces)
        if let m = first(#"^\[\[([^\]|#]+)(?:[|#][^\]]*)?\]\]$"#, in: trimmed), let name = m[1] { return name.trimmingCharacters(in: .whitespaces) }
        if let m = first(#"^\[([^\]]+)\]\([^)]*\)$"#, in: trimmed), let name = m[1] { return name.trimmingCharacters(in: .whitespaces) }
        return trimmed
    }

    static func firstHeading(_ text: String) -> String? {
        first(#"^#\s+(.+)$"#, in: text, options: .anchorsMatchLines)?[1]?.trimmingCharacters(in: .whitespaces)
    }

    /// The file name without its folder and `.md`.
    static func stem(_ path: String) -> String {
        ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }
}

// MARK: - Parsers (format.ts, memory-view.ts)

enum MemoryParse {
    /// `## loop-…` blocks with `- key: value` lines (the kit's `parseLoops`).
    static func loops(_ text: String) -> [MemoryLoop] {
        var parts: [[String]] = []
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("## loop-") { parts.append([String(line.dropFirst(3))]) }
            else if !parts.isEmpty { parts[parts.count - 1].append(line) }
        }
        return parts.map { lines in
            var fields: [String: String] = [:]
            for line in lines.dropFirst() {
                if let m = MemoryText.first(#"^- ([a-z-]+):\s*(.*)$"#, in: line), let k = m[1], let v = m[2] {
                    fields[k] = v.trimmingCharacters(in: .whitespaces)
                }
            }
            let id = lines[0].trimmingCharacters(in: .whitespaces)
            return MemoryLoop(id: id, title: fields["title"] ?? id, status: fields["status"] ?? "open",
                              opened: fields["opened"], resurface: fields["resurface"], owner: fields["owner"], state: fields["state"])
        }
    }

    struct RunRecord {
        let key: String
        let at: String
        let agent: String
        let skill: String
        let fields: [String: String]
        let writes: [String]
    }

    /// Run records as the kit's `parseRuns` reads them. Pass the same `seen`
    /// across a brain's run files, oldest first, to number repeated headings
    /// the way the kit does across months.
    static func runRecords(_ text: String, seen: inout [String: Int]) -> [RunRecord] {
        var parts: [[String]] = []
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("## "), MemoryText.first(#"^## \d{4}-\d{2}-\d{2}T"#, in: line) != nil { parts.append([String(line.dropFirst(3))]) }
            else if !parts.isEmpty { parts[parts.count - 1].append(line) }
        }
        return parts.map { lines in
            let header = lines[0].trimmingCharacters(in: .whitespaces)
            let repeatCount = (seen[header] ?? 0) + 1
            seen[header] = repeatCount
            var fields: [String: String] = [:]
            var writes: [String] = []
            for line in lines.dropFirst() {
                guard let m = MemoryText.first(#"^- ([a-z]+):\s*(.*)$"#, in: line), let key = m[1], let value = m[2] else { continue }
                if key == "write" { writes.append(value) } else { fields[key] = value.trimmingCharacters(in: .whitespaces) }
            }
            let words = header.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            let at = words.first ?? ""
            let headerAgent = words.count > 1 ? words[1] : ""
            let headerSkill = words.count > 2 ? words[2] : ""
            func nonEmpty(_ s: String?, _ fallback: String) -> String { (s?.isEmpty == false) ? s! : fallback }
            return RunRecord(key: repeatCount > 1 ? "\(header) #\(repeatCount)" : header, at: at,
                             agent: nonEmpty(fields["agent"], headerAgent), skill: nonEmpty(fields["skill"], headerSkill),
                             fields: fields, writes: writes)
        }
    }

    static func write(_ text: String) -> MemoryRunWrite {
        let parts = text.components(separatedBy: " | ")
        let path = parts.first ?? ""
        let before = parts.count > 1 ? parts[1] : ""
        let after = parts.count > 2 ? parts[2...].joined(separator: " | ") : ""
        return MemoryRunWrite(path: path.trimmingCharacters(in: .whitespaces), before: before.trimmingCharacters(in: .whitespaces), after: after.trimmingCharacters(in: .whitespaces))
    }

    static func runs(_ text: String) -> [MemoryRun] {
        var seen: [String: Int] = [:]
        return runRecords(text, seen: &seen).map { run in
            MemoryRun(key: run.key, at: run.at, agent: run.agent, skill: run.skill,
                      outcome: run.fields["outcome"] ?? "ok", summary: run.fields["summary"] ?? "",
                      commit: run.fields["commit"], episode: run.fields["episode"],
                      writes: run.writes.map(write))
        }
    }

    /// Active exclusions from `memory/exclusions.md`.
    static func exclusions(_ body: String) -> [MemoryExclusion] {
        var entries: [MemoryExclusion] = []
        for raw in body.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard MemoryText.first(#"^[-*]\s+"#, in: line) != nil else { continue }
            if let m = MemoryText.first(#"^[-*]\s+(.+?)\s*\[([^\]]*)\]\s*$"#, in: line), let topicRaw = m[1], let metaRaw = m[2] {
                var meta: [String: String] = [:]
                for part in metaRaw.components(separatedBy: "; ") {
                    if let kv = MemoryText.first(#"^([a-z_]+):\s*(.*)$"#, in: part.trimmingCharacters(in: .whitespaces)), let k = kv[1], let v = kv[2] {
                        meta[k] = v.trimmingCharacters(in: .whitespaces)
                    }
                }
                let topic = MemoryText.collapseOneLine(topicRaw)
                if !topic.isEmpty {
                    entries.append(MemoryExclusion(topic: topic, reason: meta["reason"].flatMap { $0.isEmpty ? nil : $0 }, since: meta["since"].flatMap { $0.isEmpty ? nil : $0 }))
                }
                continue
            }
            let topic = MemoryText.collapseOneLine(line.replacingOccurrences(of: #"^[-*]\s+"#, with: "", options: .regularExpression))
            if !topic.isEmpty { entries.append(MemoryExclusion(topic: topic, reason: nil, since: nil)) }
        }
        return entries
    }

    /// Transit lines of one `memory/inbox/<agent>/YYYY-MM-DD.md` file.
    static func transit(path: String, agent: String, body: String) -> [MemoryTransit] {
        body.components(separatedBy: "\n").compactMap { line in
            guard let m = MemoryText.first(#"^\s*-\s+\[([a-z]+)\]\s+(.+?)\s+->\s+(.+?)\s+\[(source:[^\]]*)\]\s*$"#, in: line),
                  let kind = m[1], let text = m[2], let target = m[3], let metaRaw = m[4] else { return nil }
            var meta: [String: String] = [:]
            for part in metaRaw.components(separatedBy: "; ") {
                if let kv = MemoryText.first(#"^([a-z_]+):\s*(.*)$"#, in: part.trimmingCharacters(in: .whitespaces)), let k = kv[1], let v = kv[2] {
                    meta[k] = v.trimmingCharacters(in: .whitespaces)
                }
            }
            return MemoryTransit(path: path, agent: agent, kind: kind, text: text.trimmingCharacters(in: .whitespaces),
                                 target: target.trimmingCharacters(in: .whitespaces), since: meta["since"].flatMap { $0.isEmpty ? nil : $0 })
        }
    }

    /// An episode note as the kit writes it, or nil when it isn't one or is private.
    static func episode(path: String, source: String) -> MemoryEpisode? {
        let (yaml, body) = MiniYAML.split(source)
        let data = MiniYAML.parse(yaml)
        if data["private"]?.string?.lowercased() == "true" || data["type"]?.string != "episode" { return nil }
        let lines = body.components(separatedBy: "\n")
        let learnedAt = lines.firstIndex { MemoryText.first(#"^##\s+Learned\s*$"#, in: $0) != nil }
        let sectionAt = lines.firstIndex { MemoryText.first(#"^##\s"#, in: $0) != nil }
        let summaryLines = (sectionAt.map { Array(lines[..<$0]) } ?? lines).filter { MemoryText.first(#"^#\s"#, in: $0) == nil }
        var learned: [MemoryEpisodeFact] = []
        if let learnedAt {
            for line in lines[(learnedAt + 1)...] {
                if MemoryText.first(#"^##\s"#, in: line) != nil { break }
                guard let m = MemoryText.first(#"^- (.*?)(?: -> (\[\[[^\]]+\]\]|\[[^\]]+\]\([^)]*\)))?( \(waiting for dream\))?$"#, in: line.trimmingCharacters(in: .whitespaces)),
                      let text = m[1]?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { continue }
                learned.append(MemoryEpisodeFact(text: text, note: m[2].map(MemoryText.linkName), queued: m[3] != nil))
            }
        }
        func field(_ key: String) -> String? { data[key]?.string.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0.trimmingCharacters(in: .whitespaces) } }
        let name = MemoryText.stem(path)
        return MemoryEpisode(
            path: path,
            title: MemoryText.firstHeading(body) ?? name,
            summary: summaryLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines),
            agent: field("agent") ?? "agent",
            started: field("started"), ended: field("ended"),
            durationMin: field("duration_min").flatMap { Double($0) }.flatMap { $0.isFinite ? Int($0) : nil },
            touched: (data["touched"]?.strings ?? []).map(MemoryText.linkName),
            learned: learned,
            runKeys: data["runs"]?.strings ?? [])
    }

    /// Writes outside the kit's own logs (`runs/`, `archive/`).
    static func visibleWrites(_ writes: [MemoryRunWrite], system: String) -> [MemoryRunWrite] {
        let hidden = ["\(system)/runs/", "\(system)/archive/"]
        return writes.filter { w in !hidden.contains { w.path.hasPrefix($0) } }
    }

    /// An episode joined to the runs that wrote it: the lines changed, oldest
    /// first, leaving out the episode note itself and the kit's own logs.
    static func entry(_ episode: MemoryEpisode, runs: [MemoryRun], system: String) -> MemoryEpisodeEntry {
        let keys = Set(episode.runKeys)
        let own = runs.filter { keys.contains($0.key) || ($0.skill == "episode" && $0.episode == episode.path) }
        let writes = own.sorted { $0.at < $1.at }.flatMap(\.writes).filter { $0.path != episode.path }
        return MemoryEpisodeEntry(episode: episode, writes: visibleWrites(writes, system: system), recorded: .episode)
    }

    /// A session no agent wrote an episode for.
    static func entry(_ session: ImplicitSession, system: String) -> MemoryEpisodeEntry {
        let writes = visibleWrites(session.writes.map(write), system: system)
        let minutes = Int(((MemoryDates.parse(session.ended)?.timeIntervalSince1970 ?? 0) - (MemoryDates.parse(session.started)?.timeIntervalSince1970 ?? 0)) / 60 + 0.5)
        var touched: [String] = []
        for w in writes where !w.path.hasPrefix("\(system)/") && w.path.hasSuffix(".md") {
            let name = MemoryText.stem(w.path)
            if !touched.contains(name) { touched.append(name) }
        }
        let title = session.title.prefix(1).uppercased() + session.title.dropFirst()
        let episode = MemoryEpisode(path: "runs:\(session.agent):\(session.started)", title: title, summary: session.summary, agent: session.agent,
                                    started: session.started, ended: session.ended, durationMin: minutes > 0 ? minutes : nil,
                                    touched: touched, learned: [], runKeys: session.runs)
        return MemoryEpisodeEntry(episode: episode, writes: writes, recorded: .runs)
    }

    /// Group writes by file into diff lines, in order of first touch.
    static func fileChanges(_ writes: [MemoryRunWrite]) -> [MemoryFileChange] {
        var order: [String] = []
        var byPath: [String: [MemoryChangeLine]] = [:]
        func isMarker(_ v: String) -> Bool { MemoryText.first(#"^\(.*\)$"#, in: v) != nil }
        for w in writes {
            if byPath[w.path] == nil { order.append(w.path); byPath[w.path] = [] }
            if !isMarker(w.before), !w.before.isEmpty { byPath[w.path]!.append(MemoryChangeLine(added: false, text: w.before)) }
            if !isMarker(w.after), !w.after.isEmpty { byPath[w.path]!.append(MemoryChangeLine(added: true, text: w.after)) }
        }
        return order.compactMap { p in byPath[p]!.isEmpty ? nil : MemoryFileChange(path: p, lines: byPath[p]!) }
    }
}

enum MemoryDates {
    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func parse(_ iso: String) -> Date? {
        plain.date(from: iso) ?? fractional.date(from: iso)
    }
}

// MARK: - Implicit sessions (sessions.ts)

struct ImplicitSession: Equatable {
    let agent: String
    let started: String
    let ended: String
    let title: String
    let summary: String
    let runs: [String]
    let writes: [String]
}

enum ImplicitSessions {
    static let gapMin = 60.0
    static let headMax = 60
    static let titleMax = 80
    static let titleParts = 3

    private struct Run {
        let record: MemoryParse.RunRecord
        let summary: String
    }

    private static func runs(_ texts: [String]) -> [Run] {
        var seen: [String: Int] = [:]
        return texts.flatMap { text in
            MemoryParse.runRecords(text, seen: &seen).map { Run(record: $0, summary: MemoryText.collapseOneLine($0.fields["summary"] ?? "")) }
        }
    }

    private static func runHead(_ run: Run) -> String {
        let summary = run.summary
        if summary.isEmpty {
            let skill = MemoryText.collapseOneLine(run.record.skill)
            return skill.isEmpty ? "run" : skill
        }
        if let m = MemoryText.first(#"^(?:(?:stored|queued) [a-z]+|decision): (.*?)(?: -> .*)?$"#, in: summary), let text = m[1], !text.isEmpty {
            return MemoryText.clip(text, headMax)
        }
        let ns = summary as NSString
        let colon = ns.range(of: ": ")
        if colon.location == NSNotFound || colon.location <= 0 || colon.location > headMax { return MemoryText.clip(summary, headMax) }
        let before = ns.substring(to: colon.location).lowercased()
        let generic = [run.record.skill, run.record.agent].contains { !$0.isEmpty && before == $0.lowercased() }
        return generic ? MemoryText.clip(ns.substring(from: colon.location + 2), headMax) : ns.substring(to: colon.location)
    }

    /// The sessions no episode covers, newest first.
    static func sessions(runs texts: [String], episodes: [(path: String, text: String)]) -> [ImplicitSession] {
        let gap = gapMin * 60
        let episodeData = episodes.map { MiniYAML.parse(MiniYAML.split($0.text).yaml) }.filter { $0["type"]?.string == "episode" }
        let claimed = Set(episodeData.flatMap { $0["runs"]?.strings ?? [] })
        func covered(_ agent: String, _ iso: String) -> Bool {
            episodeData.contains { data in
                guard data["agent"]?.string == agent, let s = data["started"]?.string, let e = data["ended"]?.string else { return false }
                return s <= iso && iso <= e
            }
        }
        let left = runs(texts)
            .filter { !["episode", "undo"].contains($0.record.skill) }
            .filter { !claimed.contains($0.record.key) && !covered($0.record.agent, $0.record.at) }
            .sorted { $0.record.at < $1.record.at }

        struct Group { var agent: String; var started: String; var ended: String; var runs: [Run] }
        var open: [String: Int] = [:]
        var groups: [Group] = []
        for run in left {
            if let index = open[run.record.agent],
               let t = MemoryDates.parse(run.record.at)?.timeIntervalSince1970, let e = MemoryDates.parse(groups[index].ended)?.timeIntervalSince1970,
               t - e <= gap {
                groups[index].runs.append(run)
                groups[index].ended = run.record.at
            } else {
                open[run.record.agent] = groups.count
                groups.append(Group(agent: run.record.agent, started: run.record.at, ended: run.record.at, runs: [run]))
            }
        }
        return groups.map { group in
            var heads: [String] = []
            for head in group.runs.map(runHead) where !heads.contains(head) { heads.append(head) }
            let title = heads.prefix(titleParts).joined(separator: " · ") + (heads.count > titleParts ? " · …" : "")
            return ImplicitSession(agent: group.agent, started: group.started, ended: group.ended, title: MemoryText.clip(title, titleMax),
                                   summary: group.runs.map(\.summary).filter { !$0.isEmpty }.joined(separator: "\n"),
                                   runs: group.runs.map(\.record.key), writes: group.runs.flatMap(\.record.writes))
        }
        .sorted { $0.started != $1.started ? $0.started > $1.started : $0.agent < $1.agent }
    }
}

// MARK: - Loading the vault's memory

enum MemoryStore {
    static let runsLimit = 50
    static let episodesLimit = 40
    static let runMonths = 2

    /// The vault's cyber-brain config, or nil when it runs none.
    static func config(root: URL) -> CyberBrainConfig? {
        guard let source = try? String(contentsOf: root.appendingPathComponent(CyberBrainConfig.contractPath), encoding: .utf8) else { return nil }
        return CyberBrainConfig.parse(source)
    }

    /// Whether the vault has a memory to show, read off the main thread.
    static func isSetUp(root: URL) async -> Bool {
        await Task.detached(priority: .utility) { config(root: root) != nil }.value
    }

    /// Markdown files under `dir` (vault-relative), recursively unless `shallow`.
    private static func markdown(root: URL, under dir: String, shallow: Bool = false) -> [String] {
        let base = root.appendingPathComponent(dir, isDirectory: true)
        let fm = FileManager.default
        var found: [String] = []
        if shallow {
            for name in (try? fm.contentsOfDirectory(atPath: base.path)) ?? [] where name.hasSuffix(".md") { found.append("\(dir)/\(name)") }
            return found
        }
        guard let walker = fm.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return [] }
        let prefix = base.standardizedFileURL.path
        for case let url as URL in walker where url.pathExtension == "md" {
            guard !Task.isCancelled else { return [] }
            found.append("\(dir)/" + String(url.standardizedFileURL.path.dropFirst(prefix.count + 1)))
        }
        return found
    }

    private static func file(_ path: String) -> String { (path as NSString).lastPathComponent }

    /// Newest file name first, the folder path breaking ties (the kit's ordering).
    private static func newestFirst(_ paths: [String]) -> [String] {
        paths.sorted { a, b in
            let fa = file(a), fb = file(b)
            return fa != fb ? fa > fb : a > b
        }
    }

    /// The text of a file without its front matter; nil when missing or private.
    private static func body(root: URL, _ path: String) -> String? {
        guard let text = try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) else { return nil }
        let (yaml, body) = MiniYAML.split(text)
        return MiniYAML.parse(yaml)["private"]?.string?.lowercased() == "true" ? nil : body
    }

    static func load(root: URL) async -> (CyberBrainConfig, MemoryOverview)? {
        await cancellableDetached { () -> (CyberBrainConfig, MemoryOverview)? in
            guard !Task.isCancelled, let config = config(root: root),
                  let data = overview(root: root, config: config) else { return nil }
            return (config, data)
        }
    }

    /// Everything the Memory view shows. Missing files read as empty, never fail.
    private static func overview(root: URL, config: CyberBrainConfig) -> MemoryOverview? {
        let system = config.systemPath
        let nowPath = "\(system)/identity/NOW.md"
        let loopsPath = "\(system)/memory/loops.md"
        let exclusionsPath = "\(system)/memory/exclusions.md"
        let inboxDir = "\(system)/memory/inbox/"
        let decisionsDir = "\(system)/memory/decisions"
        let runsDir = "\(system)/runs"

        let decisionPaths = markdown(root: root, under: decisionsDir, shallow: true)
        let transitPaths = Array(newestFirst(markdown(root: root, under: "\(system)/memory/inbox")).prefix(20))
        let episodePaths = Array(newestFirst(markdown(root: root, under: config.episodesPath)).prefix(episodesLimit))
        let runPaths = Array(markdown(root: root, under: runsDir, shallow: true)
            .filter { MemoryText.first(#"^\d{4}-\d{2}\.md$"#, in: file($0)) != nil }
            .sorted().reversed().prefix(runMonths))

        guard !Task.isCancelled else { return nil }
        let nowBody = body(root: root, nowPath)
        let loops = body(root: root, loopsPath).map(MemoryParse.loops) ?? []
        let openLoops = loops.filter { $0.status != "closed" }.sorted { ($0.resurface ?? "9999") < ($1.resurface ?? "9999") }
        let runTexts = runPaths.compactMap { body(root: root, $0) }
        let allRuns = runTexts.flatMap(MemoryParse.runs).sorted { $0.at > $1.at }
        let episodeNotes: [(path: String, text: String)] = episodePaths.compactMap { path in
            guard !Task.isCancelled else { return nil }
            return (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)).map { (path, $0) }
        }
        let written = episodeNotes.compactMap { MemoryParse.episode(path: $0.path, source: $0.text) }.map { MemoryParse.entry($0, runs: allRuns, system: system) }
        guard !Task.isCancelled else { return nil }
        let implicit = ImplicitSessions.sessions(runs: Array(runTexts.reversed()), episodes: episodeNotes).map { MemoryParse.entry($0, system: system) }
        let episodes = (written + implicit)
            .sorted { ($0.episode.started ?? $0.episode.ended ?? "") > ($1.episode.started ?? $1.episode.ended ?? "") }
            .prefix(episodesLimit)

        let decisions: [MemoryDecision] = decisionPaths.compactMap { path in
            guard !Task.isCancelled, let text = try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) else { return nil }
            let (yaml, body) = MiniYAML.split(text)
            let data = MiniYAML.parse(yaml)
            if data["private"]?.string?.lowercased() == "true" { return nil }
            let name = MemoryText.stem(path)
            return MemoryDecision(path: path, title: MemoryText.firstHeading(body) ?? name,
                                  description: data["description"]?.string?.trimmingCharacters(in: .whitespaces) ?? "",
                                  date: MemoryText.first(#"^(\d{4}-\d{2}-\d{2})"#, in: name)?[1])
        }.sorted { $0.path > $1.path }

        var transit: [MemoryTransit] = []
        for path in transitPaths {
            guard !Task.isCancelled else { return nil }
            guard let text = body(root: root, path) else { continue }
            let agent = String(path.dropFirst(inboxDir.count)).split(separator: "/").first.map(String.init) ?? "agent"
            transit += MemoryParse.transit(path: path, agent: agent, body: text)
        }

        var now: (path: String, body: String)?
        let nowText = (nowBody ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^# .*\n+"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        if !nowText.isEmpty { now = (nowPath, nowText) }

        return MemoryOverview(now: now, transit: transit,
                              exclusions: body(root: root, exclusionsPath).map(MemoryParse.exclusions) ?? [], exclusionsPath: exclusionsPath,
                              openLoops: openLoops, closedLoops: loops.count - openLoops.count, loopsPath: loopsPath,
                              decisions: decisions, runs: Array(allRuns.prefix(runsLimit)), episodes: Array(episodes))
    }
}
