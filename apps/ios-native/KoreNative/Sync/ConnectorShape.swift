import Foundation

// The settings block every source Kore Cloud syncs shares (Readwise, X,
// Granola; Worker 0.15.0, apps/cloud/src/connector-settings.ts and
// connector-apply.ts): where the notes go and what they are called, the type
// and extra tags, which source fields become properties under which key,
// which body sections the note holds in which order, the daily-note link,
// and "Apply to N notes" for the notes already written. The Worker keeps the
// settings and writes the notes; Mac and iPhone only edit them, from here.
// A change shapes new notes; only Apply touches old ones, never their text.

/// A property key or a daily heading, or off: the Worker's `string | false`.
enum KeyOrOff: Codable, Equatable, Hashable, Sendable {
    case key(String)
    case off

    var key: String? { if case let .key(name) = self { name } else { nil } }

    init(from decoder: Decoder) throws {
        let one = try decoder.singleValueContainer()
        if let name = try? one.decode(String.self) { self = .key(name); return }
        // `false` is off; `true` is nothing the Worker sends, read as off too.
        _ = try one.decode(Bool.self)
        self = .off
    }

    func encode(to encoder: Encoder) throws {
        var one = encoder.singleValueContainer()
        switch self {
        case let .key(name): try one.encode(name)
        case .off: try one.encode(false)
        }
    }
}

/// One body section in the user's order (`{ id, on }`).
struct NoteSection: Codable, Equatable, Hashable, Sendable, Identifiable {
    var id: String
    var on: Bool
}

/// The settings as Kore Cloud keeps them (`settings` in a source's status).
struct ConnectorShape: Codable, Equatable, Sendable {
    /// Vault folder the notes land in; `""` is the vault root.
    var folder: String
    /// The file name inside it, from the source's `{fields}`; a `/` makes a subfolder.
    var pattern: String
    /// The type every note is: its first tag, and its page `tags/<type>.md`.
    var type: String
    /// More tags after the type's.
    var tags: [String]
    /// The daily-note heading new notes are linked under, or off.
    var daily: KeyOrOff
    /// Each source field's property key, or off; every offered field is here.
    var properties: [String: KeyOrOff]
    /// Every offered section, in the user's order.
    var body: [NoteSection]

    /// These settings with `change` laid over them, as the Worker lays a `PUT` over what it keeps.
    func applying(_ change: ConnectorShapeChange) -> ConnectorShape {
        var next = self
        if let v = change.folder { next.folder = v }
        if let v = change.pattern { next.pattern = v }
        if let v = change.type { next.type = v }
        if let v = change.tags { next.tags = v }
        if let v = change.daily { next.daily = v }
        if let v = change.properties { next.properties.merge(v) { _, new in new } }
        if let v = change.body { next.body = v }
        return next
    }
}

/// What a source offers to set (`offers` in its status): the app draws the block from it.
struct ConnectorOffers: Decodable, Equatable, Sendable {
    struct Field: Decodable, Equatable, Sendable, Identifiable {
        /// The source field, and the property key it gets by default.
        let key: String
        let label: String
        var id: String { key }
    }

    struct Section: Decodable, Equatable, Sendable, Identifiable {
        let id: String
        let label: String
        let on: Bool
    }

    /// The `{fields}` a file name may use.
    let patternFields: [String]
    /// Whether the source links new notes in the daily note at all.
    let daily: Bool
    let properties: [Field]
    let sections: [Section]
}

/// A running Apply (`applying`): notes done of the notes to do.
struct ApplyProgress: Decodable, Equatable, Sendable {
    let done: Int
    let total: Int
}

/// How the last Apply ended (`lastApplied`).
struct ApplyResult: Decodable, Equatable, Sendable {
    let done: Int
    let moved: Int
    let failed: Int
    /// Links a move could not rewrite: they still name the old path.
    let linksLeft: Int
    let at: String
}

/// The fields a settings edit sends (`PUT /<source>/settings`); the rest stay as Kore Cloud has them.
struct ConnectorShapeChange: Encodable, Equatable, Sendable {
    var folder: String?
    var pattern: String?
    var type: String?
    var tags: [String]?
    var daily: KeyOrOff?
    /// Only the fields that change.
    var properties: [String: KeyOrOff]?
    /// The whole order, when it changes.
    var body: [NoteSection]?
}

/// A source's status, once it carries the settings block.
protocol ConnectorShapeStatus: CloudSyncStatus {
    /// Nil from a Worker before the settings, or while nothing is connected.
    var settings: ConnectorShape? { get set }
    var offers: ConnectorOffers? { get }
    /// Notes the sync keeps, written by it or found in the vault: what Apply would update.
    var notes: Int? { get }
    var applying: ApplyProgress? { get set }
    var lastApplied: ApplyResult? { get set }
    /// What the block says about the source, which the Worker does not send.
    static var source: ConnectorSource { get }
}

/// What the app knows about a source that the Worker does not send: its
/// name in sentences, the property it always writes, and a typical item for
/// the file-name preview.
struct ConnectorSource: Sendable {
    let label: String
    /// The id property (`readwise_id`): always written, never renamed, so nothing lands twice.
    let idKey: String
    let example: [String: String]
    let defaultPattern: String
    /// The heading a daily link goes under when it is turned back on; nil when the source never links.
    let dailyHeading: String?
}

extension ConnectorSource {
    /// The name of the connected source whose notes are of the type `key`,
    /// asked of Kore Cloud now; nil with none, or without an answer.
    @MainActor static func writing(type key: String) async -> String? {
        async let granola = name(GranolaCloudModel(), writing: key)
        async let readwise = name(ReadwiseCloudModel(), writing: key)
        async let bookmarks = name(XBookmarksModel(), writing: key)
        let found = await [granola, readwise, bookmarks]
        return found.compactMap(\.self).first
    }

    @MainActor private static func name<Status: ConnectorShapeStatus>(_ model: CloudSyncModel<Status>, writing key: String) async -> String? {
        await model.refresh()
        guard let status = model.status, status.connected, let shape = status.settings, NoteType.fold(shape.type) == key else { return nil }
        return Status.source.label
    }
}

/// The checks the Worker makes, made here first so a bad value is said at once.
enum ConnectorShapeRules {
    /// Keys the Worker writes itself (note-shape.ts RESERVED_KEYS).
    static let reservedKeys: Set<String> = ["tags", "title", "aliases"]

    struct Problem: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func patternSpec(_ source: ConnectorSource, _ offers: ConnectorOffers) -> PatternSpec {
        PatternSpec(label: source.label, fields: offers.patternFields, example: source.example, defaultPattern: source.defaultPattern)
    }

    /// `change` in the form Kore Cloud keeps, checked against `current`
    /// (a property key no other field holds) and the source's offers.
    static func checked(_ change: ConnectorShapeChange, current: ConnectorShape, offers: ConnectorOffers,
                        source: ConnectorSource) throws -> ConnectorShapeChange {
        var out = change
        if let folder = change.folder { out.folder = try ConnectorPlacement.normalizeFolder(folder) }
        if let pattern = change.pattern { out.pattern = try ConnectorPlacement.normalizePattern(pattern, for: patternSpec(source, offers)) }
        if let type = change.type { out.type = try tagName(type, what: "The type", nested: false) }
        if let tags = change.tags {
            var seen: [String] = []
            for tag in tags { let name = try tagName(tag, what: "The tag", nested: true); if !seen.contains(name) { seen.append(name) } }
            out.tags = seen
        }
        if case let .key(heading)? = change.daily {
            let name = heading.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"^#+\s*"#, with: "", options: .regularExpression)
            guard !name.isEmpty, !name.contains("\n") else { throw Problem(message: "The daily heading needs a name") }
            out.daily = .key(name)
        }
        if let properties = change.properties {
            var trimmed: [String: KeyOrOff] = [:]
            for (field, value) in properties {
                guard offers.properties.contains(where: { $0.key == field }) else {
                    throw Problem(message: "“\(field)” is not a field \(source.label) writes")
                }
                trimmed[field] = try value.key.map { .key(try propertyKey($0, source: source)) } ?? .off
            }
            out.properties = trimmed
            let keys = current.applying(.init(properties: trimmed)).properties.values.compactMap(\.key)
            if Set(keys).count != keys.count { throw Problem(message: "Two properties can’t share one name") }
        }
        return out
    }

    /// A property key the Worker takes: what YAML and the properties panel read unquoted.
    static func propertyKey(_ text: String, source: ConnectorSource) throws -> String {
        let key = text.trimmingCharacters(in: .whitespaces)
        guard key.range(of: #"^[A-Za-z_][\w-]*$"#, options: .regularExpression) != nil else {
            throw Problem(message: key.isEmpty ? "A property needs a name" : "“\(key)” can’t be a property name: letters, digits, - and _")
        }
        guard !reservedKeys.contains(key), key != source.idKey else {
            throw Problem(message: "“\(key)” is kept by Kore and can’t be a property name here")
        }
        return key
    }

    /// A tag as typed: `#` optional, spaces as dashes; a type has no `/` (its page is `tags/<type>.md`).
    static func tagName(_ text: String, what: String, nested: Bool) throws -> String {
        var name = text.trimmingCharacters(in: .whitespaces)
        if name.hasPrefix("#") { name.removeFirst() }
        name = name.replacingOccurrences(of: #"\s+"#, with: "-", options: .regularExpression)
        guard !name.isEmpty, !name.contains("#"), nested || !name.contains("/"),
              !name.hasPrefix("/"), !name.hasSuffix("/") else {
            throw Problem(message: name.isEmpty ? "\(what) needs a name" : "\(what) “\(name)” can’t be a tag\(nested ? "" : ": no / or #")")
        }
        return name
    }

    /// Where a typical item lands: the preview under the file name.
    static func preview(folder: String, pattern: String, source: ConnectorSource, offers: ConnectorOffers) -> String {
        ConnectorPlacement.preview(patternSpec(source, offers), folder: folder, pattern: pattern)
    }

    /// The Apply line: what the button will do, what it is doing, how it went.
    static func applyLine(notes: Int, applying: ApplyProgress?, last: ApplyResult?) -> String {
        if let applying { return "Updating \(applying.done) of \(applying.total) notes…" }
        guard notes > 0 else { return "New notes use these settings." }
        var line = "New notes use these settings; Apply brings the \(count(notes)) already written in line."
        if let last {
            var parts = ["Last update: \(count(last.done))"]
            if last.moved > 0 { parts.append("\(last.moved) moved") }
            if last.failed > 0 { parts.append("\(last.failed) left as they were") }
            if last.linksLeft > 0 { parts.append("\(last.linksLeft) links still name the old place") }
            line += " " + parts.joined(separator: ", ") + "."
        }
        return line + " Apply moves, renames and retypes them; it never changes their text."
    }

    /// The Apply button's title.
    static func applyTitle(notes: Int, working: Bool) -> String { working ? "Updating…" : "Apply to \(count(notes))" }

    private static func count(_ notes: Int) -> String { notes == 1 ? "1 note" : "\(notes) notes" }
}

/// The parts of the block, each with its own card: where a refused edit is said.
enum ShapePart: Sendable { case place, kind, properties, body, daily, apply }

/// A setting the user types, and the change its text makes.
enum ShapeField: Hashable, Sendable {
    case folder, pattern, type, tags, daily
    case property(String)

    func change(_ text: String) -> ConnectorShapeChange {
        switch self {
        case .folder: .init(folder: text)
        case .pattern: .init(pattern: text)
        case .type: .init(type: text)
        case .tags: .init(tags: ConnectorPlacement.parseTags(text))
        case .daily: .init(daily: .key(text))
        case let .property(field): .init(properties: [field: .key(text)])
        }
    }
}

extension ConnectorShapeChange {
    /// The card the change was made in.
    var part: ShapePart {
        if folder != nil || pattern != nil { return .place }
        if type != nil || tags != nil { return .kind }
        if properties != nil { return .properties }
        return body != nil ? .body : .daily
    }
}

/// Edits on their way to Kore Cloud. The block shows an edit at once, so the
/// next one starts from it, and falls back to `kept` when it is refused.
struct ShapeEdits {
    /// The settings Kore Cloud last answered with.
    var kept: ConnectorShape?
    /// Edits sent and not answered yet.
    var unanswered = 0
    /// Why the last edit or Apply did not go through, and in which card.
    var problem: (part: ShapePart, message: String)?
    /// This device is asking Kore Cloud for an Apply's batches.
    var applying = false
}

extension CloudSyncModel where Status: ConnectorShapeStatus {
    /// What went wrong in one card of the block, if anything.
    func shapeProblem(_ part: ShapePart) -> String? {
        shapeEdits.problem.flatMap { $0.part == part ? $0.message : nil }
    }

    /// Checks `change`, shows it, sends it, and shows what Kore Cloud kept;
    /// false when it was refused or never got there.
    @discardableResult
    func save(_ change: ConnectorShapeChange) async -> Bool {
        guard let current = status?.settings, let offers = status?.offers else { return false }
        shapeEdits.problem = nil
        let checked: ConnectorShapeChange
        do { checked = try ConnectorShapeRules.checked(change, current: current, offers: offers, source: Status.source) }
        catch { shapeEdits.problem = (change.part, error.localizedDescription); return false }
        // A field left as it was (it only lost focus) sends nothing.
        let next = current.applying(checked)
        guard next != current else { return true }
        if shapeEdits.unanswered == 0 { shapeEdits.kept = current }
        showSettings(next)
        #if DEBUG
        if fixture != nil { return true }
        #endif
        shapeEdits.unanswered += 1
        let route = route
        let answer = await run { access -> Status in
            do {
                return try await CloudClient(access: access).request("\(route)/settings", method: "PUT", body: try JSONEncoder().encode(checked))
            } catch CloudError.http(400, let body, _) {
                throw ConnectorShapeRules.Problem(message: CloudError.reason(body) ?? "Kore Cloud refused that setting")
            }
        }
        shapeEdits.unanswered -= 1
        guard let answer else {
            moveProblem(to: change.part)
            if shapeEdits.unanswered == 0, let kept = shapeEdits.kept { showSettings(kept) }
            return false
        }
        shapeEdits.kept = answer.settings
        take(answer)
        return true
    }

    /// "Apply to N notes": first the edits still in a field (`unsaved`), then
    /// the job, asking Kore Cloud for the next batch while it says
    /// `applying`. The Worker's cron finishes it if the app closes first.
    func applyToNotes(unsaved: [ConnectorShapeChange] = []) async {
        guard !shapeEdits.applying else { return }
        shapeEdits.applying = true
        defer { shapeEdits.applying = false }
        shapeEdits.problem = nil
        for change in unsaved { guard await save(change) else { return } }
        #if DEBUG
        if fixture != nil, var answer = status {
            let total = answer.notes ?? 0
            answer.applying = nil
            answer.lastApplied = ApplyResult(done: total, moved: total, failed: 0, linksLeft: 0, at: Date.now.formatted(.iso8601))
            show(answer)
            return
        }
        #endif
        let route = route
        while true {
            guard let answer = await run({ try await CloudClient(access: $0).request("\(route)/apply", method: "POST") as Status }) else {
                moveProblem(to: .apply)
                return
            }
            take(answer)
            guard answer.applying != nil else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
        }
    }

    /// Shows an answer, with the edits it does not know about yet on top.
    private func take(_ answer: Status) {
        var answer = answer
        if shapeEdits.unanswered > 0, let edited = status?.settings { answer.settings = edited }
        show(answer)
    }

    private func showSettings(_ settings: ConnectorShape) {
        guard var next = status else { return }
        next.settings = settings
        show(next)
    }

    /// Says a failed call's reason in the card it came from, not on the source's row.
    private func moveProblem(to part: ShapePart) {
        shapeEdits.problem = problem.map { (part: part, message: $0) }
        clearProblem()
    }
}

extension ConnectorOffers {
    /// The settings before anyone changes them: every field under its own
    /// key, the sections as offered (the fixtures, and the tests).
    func defaults(folder: String, pattern: String, type: String, tags: [String], daily: KeyOrOff) -> ConnectorShape {
        ConnectorShape(folder: folder, pattern: pattern, type: type, tags: tags, daily: daily,
                       properties: Dictionary(uniqueKeysWithValues: properties.map { ($0.key, KeyOrOff.key($0.key)) }),
                       body: sections.map { NoteSection(id: $0.id, on: $0.on) })
    }
}

/// The edits the block's controls make, the same on Mac and iPhone.
extension ConnectorShape {
    /// The file name with `{field}` added at its end (a tapped field chip).
    func addingField(_ field: String, to draft: String? = nil) -> ConnectorShapeChange {
        let base = (draft ?? pattern).trimmingCharacters(in: .whitespaces)
        return ConnectorShapeChange(pattern: base.isEmpty ? "{\(field)}" : "\(base) {\(field)}")
    }

    /// A property turned on (under its own key, the field's name) or off.
    func turning(property field: String, on: Bool) -> ConnectorShapeChange {
        ConnectorShapeChange(properties: [field: on ? .key(field) : .off])
    }

    /// A body section turned on or off, the order kept.
    func turning(section id: String, on: Bool) -> ConnectorShapeChange {
        ConnectorShapeChange(body: body.map { $0.id == id ? NoteSection(id: id, on: on) : $0 })
    }

    /// The body sections at `from` moved to the offset `to` (a drag, as `onMove` reports it), the rest kept.
    func moving(sections from: IndexSet, to: Int) -> ConnectorShapeChange {
        var next = body
        let picked = from.sorted().map { next[$0] }
        for index in from.sorted(by: >) { next.remove(at: index) }
        let landing = to - from.filter { $0 < to }.count
        next.insert(contentsOf: picked, at: min(max(landing, 0), next.count))
        return ConnectorShapeChange(body: next)
    }

    /// The daily link turned on (under the source's own heading) or off.
    func turning(daily on: Bool, source: ConnectorSource) -> ConnectorShapeChange {
        ConnectorShapeChange(daily: on ? .key(source.dailyHeading ?? "Links") : .off)
    }

    /// The section `id` dropped where `target` is (a drag onto a row, on the Mac).
    func moving(section id: String, onto target: String) -> ConnectorShapeChange? {
        guard id != target, let from = body.firstIndex(where: { $0.id == id }),
              let to = body.firstIndex(where: { $0.id == target }) else { return nil }
        return moving(sections: [from], to: to > from ? to + 1 : to)
    }
}
