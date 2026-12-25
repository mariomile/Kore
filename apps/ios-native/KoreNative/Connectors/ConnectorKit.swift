import Foundation

// Connectors (Granola; Readwise now runs on Kore Cloud, `ReadwiseCloud`): a
// Swift port of packages/core/src/connectors.
// A connector is a read-only source of notes; the engine owns placement,
// finding a note again across runs and devices, and the rule that a file Kore
// did not write is never touched. Foundation only, so the same files compile
// into a command-line check that runs the engine against recorded API replies.

// MARK: - Definitions

enum ConnectorID: String, CaseIterable, Identifiable, Sendable {
    case granola
    var id: String { rawValue }
}

struct ConnectorOption: Sendable {
    let key: String
    let label: String
    let detail: String
}

/// One note a connector wants in the vault, keyed by its source identity.
struct ConnectorNote {
    let sourceId: String
    /// Other ids the same item carries in notes another tool wrote.
    var aliases: [String] = []
    /// The values this item offers to the user's path pattern, by token name.
    let fields: [String: String]
    /// The full markdown for a note that does not exist yet.
    let source: String
    /// Fresh source data folded into the note on disk; nil leaves it untouched.
    let merge: (String) -> String?
    /// Whether a file without this connector's id, at this note's natural path,
    /// is the same item written by another app.
    var adopts: ((String) -> Bool)?
    /// The day (`YYYY-MM-DD`) and local `HH:MM` the daily-note link lands on.
    var day: (date: String, time: String?)?
    let title: String
}

struct ConnectorFetchInput {
    let token: String
    let tags: [String]
    let options: [String: Bool]
    let since: Date?
    let fetch: HTTPFetch
    let isStale: @Sendable () -> Bool
    let hasNote: (String) async -> Bool
}

struct ConnectorDef: Sendable {
    let id: ConnectorID
    let label: String
    let detail: String
    let idKey: String
    let defaultFolder: String
    let defaultPattern: String
    let patternFields: [String]
    let exampleFields: [String: String]
    let defaultTags: [String]
    let options: [ConnectorOption]
    let dailyHeading: String
    let tokenURL: URL
    let tokenHint: String?
    let tokenLabel: String
    let tokenNoun: String
    /// How far a run looks back before the last successful sync.
    let overlap: TimeInterval
    let verify: @Sendable (_ token: String, _ fetch: HTTPFetch) async throws -> Void
    let fetchNotes: @Sendable (ConnectorFetchInput) -> AsyncThrowingStream<ConnectorNote, Error>

    /// The connector library, in display order.
    static let all: [ConnectorDef] = [.granola]

    /// Its logo in the asset catalogs, `Logo<Label>`.
    var logo: String { "Logo" + label }
    static func of(_ id: ConnectorID) -> ConnectorDef { all.first { $0.id == id }! }
}

// MARK: - Errors and HTTP

struct ConnectorError: LocalizedError {
    enum Kind { case auth, network, parse, io }
    let kind: Kind
    let message: String
    var status: Int?
    var errorDescription: String? { message }
}

typealias HTTPFetch = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

enum HTTP {
    /// The real transport.
    static let live: HTTPFetch = { request in
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw ConnectorError(kind: .network, message: "No answer from the server") }
            return (data, http)
        } catch let error as ConnectorError {
            throw error
        } catch {
            throw ConnectorError(kind: .network, message: error.localizedDescription)
        }
    }

    /// What `URLSearchParams` leaves unescaped.
    static let queryAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~*"))

    /// A time as the sources' `since` filters want it, with milliseconds.
    static func isoString(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }

    static func sleep(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

    /// GET a JSON endpoint of a connector's source and decode the body. A
    /// rate-limit answer is waited out once when the source names a short
    /// `Retry-After`; 401/403 map to `auth`, other failures to `network`, and a
    /// body that does not decode to `parse`.
    static func getJSON<T: Decodable>(_ fetch: HTTPFetch, _ url: String, headers: [String: String], as type: T.Type, what: String) async throws -> T {
        func request() throws -> URLRequest {
            guard let target = URL(string: url) else { throw ConnectorError(kind: .parse, message: "\(what): bad address") }
            var r = URLRequest(url: target)
            r.setValue("application/json", forHTTPHeaderField: "Accept")
            for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
            return r
        }
        var (data, response) = try await fetch(try request())
        if response.statusCode == 429 {
            let wait = Double(response.value(forHTTPHeaderField: "Retry-After") ?? "").flatMap { $0 >= 0 ? $0 : nil } ?? 5
            if wait > 60 { throw ConnectorError(kind: .network, message: "\(what): rate limited, try again later") }
            await sleep(wait)
            (data, response) = try await fetch(try request())
        }
        if response.statusCode == 401 || response.statusCode == 403 {
            throw ConnectorError(kind: .auth, message: "\(what): the access token was rejected")
        }
        guard (200..<300).contains(response.statusCode) else {
            throw ConnectorError(kind: .network, message: "\(what): request failed (\(response.statusCode))", status: response.statusCode)
        }
        do { return try JSONDecoder().decode(T.self, from: data) } catch {
            throw ConnectorError(kind: .parse, message: "\(what): unexpected response shape")
        }
    }
}

// MARK: - Markdown helpers (markdown.ts)

enum ConnectorMarkdown {
    /// Characters no filename may carry, plus the ones wiki links reserve.
    private static let unsafe = CharacterSet(charactersIn: "\\/:*?\"<>|#^[]").union(.controlCharacters)

    /// `text` as one safe path segment, or `""` when nothing printable is left.
    static func cleanStem(_ text: String) -> String {
        var s = String(String.UnicodeScalarView(text.unicodeScalars.map { unsafe.contains($0) ? " " : $0 }))
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        while s.hasPrefix(".") { s.removeFirst() }
        s = String(s.prefix(120)).trimmingCharacters(in: .whitespaces)
        return s
    }

    static func fileStem(_ title: String, fallback: String) -> String {
        let t = cleanStem(title)
        if !t.isEmpty { return t }
        let f = cleanStem(fallback)
        return f.isEmpty ? "Untitled" : f
    }

    /// A title safe to use as a one-line H1.
    static func headingText(_ title: String) -> String {
        title.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    /// Indent every line after the first so multi-line text stays inside a list item.
    static func indentContinuation(_ text: String, _ indent: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines).enumerated().map { index, line in
            index == 0 || line.trimmingCharacters(in: .whitespaces).isEmpty ? line.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression) : indent + line
        }.joined(separator: "\n")
    }

    /// Append `block` to `source`, separated by exactly one blank line.
    static func appendBlock(_ source: String, _ block: String) -> String {
        source.replacingOccurrences(of: #"\s*$"#, with: "", options: .regularExpression) + "\n\n" + block.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    /// A frontmatter value: one string or a list of strings.
    enum Value { case text(String), list([String]) }

    /// A YAML frontmatter block (keys in the given order, nil values and empty
    /// lists dropped) followed by `body`, laid out the way the `yaml` package
    /// the Mac uses does: plain scalars unless they would read as something
    /// else, double quotes otherwise, block lists indented by two.
    static func note(_ frontmatter: [(String, Value?)], body: String) -> String {
        var yaml = ""
        for (key, value) in frontmatter {
            switch value {
            case nil: continue
            case let .text(s)?: yaml += "\(key): \(scalar(s))\n"
            case let .list(items)?:
                if items.isEmpty { continue }
                yaml += "\(key):\n" + items.map { "  - \(scalar($0))\n" }.joined()
            }
        }
        return "---\n\(yaml)---\n\(body)"
    }

    private static let plainBreakers = try! NSRegularExpression(pattern: #"^[\n\t ,\[\]{}#&*!|>'"%@`]|^[?-]$|^[?-][ \t]|[\n:][ \t]|[ \t]\n|[\n\t ]#|[\n\t :]$"#)
    private static let readsAsOther = try! NSRegularExpression(pattern: #"^(?:null|Null|NULL|~|true|True|TRUE|false|False|FALSE|[-+]?[0-9]+|0o[0-7]+|0x[0-9a-fA-F]+|[-+]?(?:\.[0-9]+|[0-9]+(?:\.[0-9]*)?)(?:[eE][-+]?[0-9]+)?|[-+]?\.(?:inf|Inf|INF)|\.(?:nan|NaN|NAN))$"#)

    static func scalar(_ s: String) -> String {
        let range = NSRange(location: 0, length: (s as NSString).length)
        let needsQuotes = s.isEmpty || plainBreakers.firstMatch(in: s, range: range) != nil || readsAsOther.firstMatch(in: s, range: range) != nil
        guard needsQuotes else { return s }
        if s.contains("\""), !s.contains("'") { return "'" + s + "'" }
        var out = "\""
        for ch in s.unicodeScalars {
            switch ch {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            case "\r": out += "\\r"
            default: out.unicodeScalars.append(ch)
            }
        }
        return out + "\""
    }

    /// The frontmatter value of `key` in a note's source, as the engine reads
    /// an item's id back: a string or a number as text.
    static func frontmatterID(_ source: String, key: String) -> String? {
        let (yaml, _) = MiniYAML.split(source)
        guard let value = MiniYAML.parse(yaml)[key]?.string, !value.isEmpty else { return nil }
        return value
    }
}

// MARK: - Placement (pattern.ts)

/// What a source offers to a file name pattern: its fields, an example item
/// for the preview, and the pattern it starts with.
struct PatternSpec: Sendable {
    let label: String
    let fields: [String]
    let example: [String: String]
    let defaultPattern: String
}

extension ConnectorDef {
    var patternSpec: PatternSpec { PatternSpec(label: label, fields: patternFields, example: exampleFields, defaultPattern: defaultPattern) }
}

enum ConnectorPlacement {
    private static let token = try! NSRegularExpression(pattern: #"\{([a-z]+)\}"#)

    static func tokens(in pattern: String) -> [String] {
        let ns = pattern as NSString
        return token.matches(in: pattern, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
    }

    /// Validate a destination folder: graph-relative, never leaving the vault or landing in a hidden tree.
    static func normalizeFolder(_ folder: String) throws -> String {
        let trimmed = folder.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"^/+|/+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"/{2,}"#, with: "/", options: .regularExpression)
        if trimmed.isEmpty { return "" }
        if trimmed.split(separator: "/").contains(where: { $0.hasPrefix(".") }) {
            throw ConnectorError(kind: .parse, message: "“\(folder)” can’t hold notes; choose another folder")
        }
        return trimmed
    }

    static func normalizePattern(_ pattern: String, for spec: PatternSpec) throws -> String {
        let trimmed = pattern.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"^/+|/+$"#, with: "", options: .regularExpression)
        if trimmed.isEmpty { throw ConnectorError(kind: .parse, message: "The file name pattern can’t be empty") }
        let names = tokens(in: trimmed)
        for name in names where !spec.fields.contains(name) {
            throw ConnectorError(kind: .parse, message: "{\(name)} isn’t a \(spec.label) field; use \(spec.fields.map { "{\($0)}" }.joined(separator: ", "))")
        }
        if names.isEmpty { throw ConnectorError(kind: .parse, message: "Use at least one field, like {title}, or every note gets the same name") }
        return trimmed
    }

    /// Render `pattern` with `fields`; a segment that renders empty is dropped.
    static func render(_ pattern: String, fields: [String: String], fallbackStem: String) -> (dir: String, stem: String) {
        var segments = pattern.components(separatedBy: "/").map { segment -> String in
            let ns = segment as NSString
            var filled = ""
            var last = 0
            for m in token.matches(in: segment, range: NSRange(location: 0, length: ns.length)) {
                filled += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                filled += fields[ns.substring(with: m.range(at: 1))] ?? ""
                last = m.range.location + m.range.length
            }
            filled += ns.substring(from: last)
            // An empty field leaves its separator behind ("{author} - {title}").
            return ConnectorMarkdown.cleanStem(filled).replacingOccurrences(of: #"^[\s,;–—_-]+|[\s,;–—_-]+$"#, with: "", options: .regularExpression)
        }
        let popped = segments.popLast() ?? ""
        return (segments.filter { !$0.isEmpty }.joined(separator: "/"), popped.isEmpty ? fallbackStem : popped)
    }

    /// Parse a comma-separated tag list as typed in settings (`#` optional).
    static func parseTags(_ text: String) -> [String] {
        var seen: [String] = []
        for raw in text.components(separatedBy: ",") {
            var tag = raw.trimmingCharacters(in: .whitespaces)
            if tag.hasPrefix("#") { tag.removeFirst() }
            tag = tag.replacingOccurrences(of: #"\s+"#, with: "-", options: .regularExpression)
            if !tag.isEmpty, !seen.contains(tag) { seen.append(tag) }
        }
        return seen
    }

    /// Where a typical item would land with this folder and pattern: the settings preview.
    static func preview(_ spec: PatternSpec, folder: String, pattern: String) -> String {
        let usable = (try? normalizePattern(pattern, for: spec)) ?? spec.defaultPattern
        let (dir, stem) = render(usable, fields: spec.example, fallbackStem: spec.label)
        let cleanFolder = folder.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"^/+|/+$"#, with: "", options: .regularExpression)
        return [cleanFolder, dir, "\(stem).md"].filter { !$0.isEmpty }.joined(separator: "/")
    }

    /// The daily-note heading as typed in settings, in its stored form.
    static func normalizeDailyHeading(_ text: String, for def: ConnectorDef) -> String? {
        let heading = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"^#+\s*"#, with: "", options: .regularExpression)
        return heading.isEmpty || heading == def.dailyHeading ? nil : heading
    }
}

// MARK: - Daily-note links (daily-link.ts)

struct DailyLinkEntry {
    let path: String
    let title: String
    let date: String
    let time: String?
}

enum DailyLinks {
    private static func target(_ path: String) -> String {
        path.lowercased().hasSuffix(".md") ? String(path.dropLast(3)) : path
    }

    private static func fold(_ s: String) -> String { s.precomposedStringWithCanonicalMapping.lowercased() }

    static func wikiLinkSafe(_ text: String) -> String {
        text.replacingOccurrences(of: #"[\[\]|\r\n]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    /// The list line for `entry`, without the bullet.
    static func line(_ entry: DailyLinkEntry) -> String {
        let safe = wikiLinkSafe(entry.title)
        let title = safe.isEmpty ? (target(entry.path).components(separatedBy: "/").last ?? "Untitled") : safe
        let link = "[[\(target(entry.path))|\(title)]]"
        return entry.time.map { "\($0) \(link)" } ?? link
    }

    /// `source` with a line for every entry it does not link yet, under `heading`
    /// (created as an H2 at the end when missing), in time order.
    static func with(_ source: String, heading: String, entries: [DailyLinkEntry]) -> String {
        var known = Set<String>()
        for m in MemoryText.matches(#"\[\[([^\[\]|\r\n]+)(?:\|[^\[\]\r\n]*)?\]\]"#, in: source) {
            let raw = (m[1] ?? "").components(separatedBy: "#").first ?? ""
            known.insert(fold(target(raw.trimmingCharacters(in: .whitespaces))))
        }
        let fresh = entries.filter { !known.contains(fold(target($0.path))) }.sorted { ($0.time ?? "") < ($1.time ?? "") }
        var next = source
        for entry in fresh { next = appendListItem(next, underHeading: heading, line(entry)) }
        return next
    }

    /// Insert a list item into the list beneath the first heading named
    /// `heading` (any level, outside code fences); a missing heading becomes an H2 at the end.
    static func appendListItem(_ source: String, underHeading heading: String, _ content: String) -> String {
        var lines = source.components(separatedBy: "\n")
        let key = heading.trimmingCharacters(in: .whitespaces).lowercased()
        var fenced = false
        var start: Int?
        for (i, line) in lines.enumerated() {
            if line.hasPrefix("```") || line.hasPrefix("~~~") { fenced.toggle(); continue }
            guard !fenced, let m = MemoryText.first(#"^ {0,3}#{1,6}[ \t]+(.*?)(?:[ \t]+#+)?[ \t]*$"#, in: line) else { continue }
            if (m[1] ?? "").trimmingCharacters(in: .whitespaces).lowercased() == key { start = i; break }
        }
        guard let start else {
            var out = source.replacingOccurrences(of: #"\s*$"#, with: "", options: .regularExpression)
            out += (out.isEmpty ? "" : "\n\n") + "## \(heading.trimmingCharacters(in: .whitespaces))\n\n- \(content.trimmingCharacters(in: .whitespaces))\n"
            return out
        }
        // The section ends at the next heading of any level.
        var end = lines.count
        fenced = false
        for i in (start + 1)..<max(start + 1, lines.count) {
            if lines[i].hasPrefix("```") { fenced.toggle() }
            if !fenced, MemoryText.first(#"^ {0,3}#{1,6}[ \t]"#, in: lines[i]) != nil { end = i; break }
        }
        let item = content.trimmingCharacters(in: .whitespaces)
        // Join the section's first bullet list; the last line of that list is the anchor.
        var listStart: Int?
        for i in (start + 1)..<max(start + 1, end) where MemoryText.first(#"^\s*[-+*]\s"#, in: lines[i]) != nil { listStart = i; break }
        if let listStart {
            var last = listStart
            var i = listStart + 1
            while i < end {
                let l = lines[i]
                if MemoryText.first(#"^\s*[-+*]\s"#, in: l) != nil || (l.hasPrefix(" ") && !l.trimmingCharacters(in: .whitespaces).isEmpty) { last = i; i += 1 } else { break }
            }
            let mark = MemoryText.first(#"^\s*([-+*])\s"#, in: lines[listStart])?[1] ?? "-"
            lines.insert("\(mark) \(item)", at: last + 1)
            return lines.joined(separator: "\n")
        }
        lines.insert(contentsOf: ["", "- \(item)"], at: start + 1)
        if start + 3 < lines.count, !lines[start + 3].trimmingCharacters(in: .whitespaces).isEmpty { lines.insert("", at: start + 3) }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Sync engine (sync.ts)

struct SyncInput {
    let def: ConnectorDef
    let token: String
    /// Vault-relative destination folder; `""` is the vault root.
    let folder: String
    let pattern: String?
    let tags: [String]?
    let options: [String: Bool]
    let dailyHeading: String?
    let since: Date?
    let floor: Date?
    let root: URL
    /// Vault-relative path of the daily note for a `YYYY-MM-DD` day.
    let dailyPath: @Sendable (String) -> String
    let fetch: HTTPFetch
    let isStale: @Sendable () -> Bool
}

struct SyncResult {
    var created = 0
    var updated = 0
    /// When this run started: the next run's `since`. Nil when the run was cut short.
    var syncedAt: Date?
}

enum ConnectorEngine {
    private static let maxPathAttempts = 100

    private enum Placement { case created, updated, unchanged }

    /// The window start: the last sync minus the overlap, but never before `floor`.
    static func effectiveSince(_ since: Date?, floor: Date?, overlap: TimeInterval) -> Date? {
        let overlapped = since.map { $0.addingTimeInterval(-overlap) }
        guard let floor else { return overlapped }
        guard let overlapped, overlapped >= floor else { return floor }
        return overlapped
    }

    /// Sync one connector into the vault. Throws on a source or credential
    /// failure; notes already placed stay placed.
    static func sync(_ input: SyncInput) async throws -> SyncResult {
        let def = input.def
        let startedAt = Date()
        let folder = try ConnectorPlacement.normalizeFolder(input.folder)
        let pattern = input.pattern ?? def.defaultPattern
        let ids = IdIndex(root: input.root, idKey: def.idKey)
        var result = SyncResult()
        var dailyEntries: [DailyLinkEntry] = []
        let today = Self.day(Date())
        let dailyHeading = input.dailyHeading?.trimmingCharacters(in: .whitespaces).nilIfEmpty

        func knownItemPath(_ note: ConnectorNote) -> String? {
            for id in [note.sourceId] + note.aliases { if let path = ids.path(of: id) { return path } }
            return nil
        }

        func itemID(_ id: String?, _ note: ConnectorNote) -> Bool { id.map { ([note.sourceId] + note.aliases).contains($0) } ?? false }

        func merge(_ path: String, _ note: ConnectorNote) throws -> Placement {
            try change(input.root.appendingPathComponent(path)) { $0.flatMap(note.merge) } ? .updated : .unchanged
        }

        func place(_ note: ConnectorNote) throws -> Placement {
            if let known = knownItemPath(note), let existing = read(input.root, known),
               itemID(ConnectorMarkdown.frontmatterID(existing, key: def.idKey), note) {
                ids.placed[note.sourceId] = known
                return try merge(known, note)
            }
            for ordinal in 1...maxPathAttempts {
                let path = candidatePath(def, folder, pattern, note, ordinal)
                if try createIfAbsent(note.source, at: input.root.appendingPathComponent(path)) {
                    ids.placed[note.sourceId] = path
                    return .created
                }
                // Occupied: ours from another device, or the same item written by
                // the source's Obsidian plugin (merge into either), or an
                // unrelated file (never touched; try the next name).
                if let existing = read(input.root, path) {
                    let id = ConnectorMarkdown.frontmatterID(existing, key: def.idKey)
                    let owned = id != nil ? itemID(id, note) : (note.adopts?(existing) ?? false)
                    if owned {
                        ids.placed[note.sourceId] = path
                        return try merge(path, note)
                    }
                }
            }
            throw ConnectorError(kind: .io, message: "no free filename for “\(fallbackStem(def, note))” in \(folder.isEmpty ? "the vault" : folder)")
        }

        let notes = def.fetchNotes(ConnectorFetchInput(
            token: input.token, tags: input.tags ?? def.defaultTags, options: input.options,
            since: effectiveSince(input.since, floor: input.floor, overlap: def.overlap),
            fetch: input.fetch, isStale: input.isStale,
            hasNote: { ids.path(of: $0) != nil }))
        for try await note in notes {
            if input.isStale() { result.syncedAt = nil; return result }
            switch try place(note) {
            case .created:
                result.created += 1
                if dailyHeading != nil, let path = ids.placed[note.sourceId] {
                    dailyEntries.append(DailyLinkEntry(path: path, title: note.title, date: note.day?.date ?? today, time: note.day?.time))
                }
            case .updated: result.updated += 1
            case .unchanged: break
            }
        }
        if let dailyHeading, !dailyEntries.isEmpty, !input.isStale() {
            try linkInDailyNotes(dailyEntries, heading: dailyHeading, input: input)
        }
        result.syncedAt = input.isStale() ? nil : startedAt
        return result
    }

    private static func linkInDailyNotes(_ entries: [DailyLinkEntry], heading: String, input: SyncInput) throws {
        var byDate: [String: [DailyLinkEntry]] = [:]
        var order: [String] = []
        for entry in entries {
            if byDate[entry.date] == nil { order.append(entry.date) }
            byDate[entry.date, default: []].append(entry)
        }
        for date in order {
            let path = input.dailyPath(date)
            try change(input.root.appendingPathComponent(path)) { DailyLinks.with($0 ?? "", heading: heading, entries: byDate[date]!) }
        }
    }

    private static func fallbackStem(_ def: ConnectorDef, _ note: ConnectorNote) -> String {
        ConnectorPlacement.render(def.defaultPattern, fields: note.fields,
                                  fallbackStem: ConnectorMarkdown.fileStem("\(def.label) \(note.sourceId)", fallback: "Untitled")).stem
    }

    private static func candidatePath(_ def: ConnectorDef, _ folder: String, _ pattern: String, _ note: ConnectorNote, _ ordinal: Int) -> String {
        let (subfolder, stem) = ConnectorPlacement.render(pattern, fields: note.fields, fallbackStem: fallbackStem(def, note))
        let name = ordinal == 1 ? "\(stem).md" : "\(stem) \(ordinal).md"
        let dir = [folder, subfolder].filter { !$0.isEmpty }.joined(separator: "/")
        return dir.isEmpty ? name : "\(dir)/\(name)"
    }

    static func day(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private static func read(_ root: URL, _ path: String) -> String? {
        try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// Writes `next(what the file holds)`; false when that is nil or changes nothing.
    @discardableResult
    private static func change(_ url: URL, _ next: (String?) -> String?) throws -> Bool {
        do {
            return try Vault.writing(url) {
                for _ in 0..<Vault.rounds {
                    let onDisk = try Vault.existingText(url)
                    guard let text = next(onDisk), text != (onDisk ?? "") else { return false }
                    if let onDisk {
                        guard try Vault.replace(url, holding: onDisk, with: text) else { continue }
                    } else {
                        guard try createIfAbsent(text, at: url) else { continue }
                        return true
                    }
                    Vault.wrote(url)
                    return true
                }
                throw CocoaError(.fileWriteFileExists)
            }
        } catch { throw ConnectorError(kind: .io, message: error.localizedDescription) }
    }

    /// Writes only when nothing is there; false when the name is taken.
    private static func createIfAbsent(_ text: String, at url: URL) throws -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url, options: .withoutOverwriting)
            Vault.wrote(url)
            return true
        } catch let error as CocoaError where error.code == .fileWriteFileExists { return false } catch {
            throw ConnectorError(kind: .io, message: error.localizedDescription)
        }
    }
}

/// Finds a note again by its frontmatter id: the notes this run placed, then
/// one scan of the vault's files (the head of each, where the frontmatter is),
/// so a note synced on another device, or moved by the user, is still recognised.
final class IdIndex: @unchecked Sendable {
    var placed: [String: String] = [:]
    private let root: URL
    private let idKey: String
    private var scanned: [String: String]?

    init(root: URL, idKey: String) {
        self.root = root
        self.idKey = idKey
    }

    func path(of id: String) -> String? {
        if let path = placed[id] { return path }
        if scanned == nil { scanned = scan() }
        guard let path = scanned?[id], FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) else { return nil }
        return path
    }

    private func scan() -> [String: String] {
        let fm = FileManager.default
        guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [:] }
        let rootPath = root.standardizedFileURL.path
        var files: [(URL, String)] = []
        for case let url as URL in walker where url.pathExtension.lowercased() == "md" {
            files.append((url, String(url.standardizedFileURL.path.dropFirst(rootPath.count + 1))))
        }
        let needle = idKey + ":"
        let lock = NSLock()
        var hits: [(id: String, path: String)] = []
        DispatchQueue.concurrentPerform(iterations: files.count) { i in
            guard let handle = try? FileHandle(forReadingFrom: files[i].0) else { return }
            defer { try? handle.close() }
            let head = String(decoding: (try? handle.read(upToCount: 4096)) ?? Data(), as: UTF8.self)
            guard head.hasPrefix("---"), head.contains(needle), let id = ConnectorMarkdown.frontmatterID(head + "\n---\n", key: idKey) else { return }
            lock.lock(); hits.append((id, files[i].1)); lock.unlock()
        }
        var map: [String: String] = [:]
        for hit in hits.sorted(by: { $0.path < $1.path }) where map[hit.id] == nil { map[hit.id] = hit.path }
        return map
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
