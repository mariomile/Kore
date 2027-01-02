import Foundation

// A note's versions and the notes deleted anywhere, as Kore Cloud keeps them
// (Worker 0.8.6; packages/core/src/cloud/note-versions.ts and client.ts,
// spec /mnt/project-files/specs/kore-cloud-versions-trash.md, Mario
// 2026-12-13). Shared by the Mac and the iPhone: no UI here.

/// One earlier text of a note that Kore Cloud keeps (`note_versions`).
/// `device` names the app that wrote it (`owner`, `owner:<app>`,
/// `device:<id>`), nil for agents and before Worker 0.8.6.
struct CloudKeptVersion: Decodable, Identifiable, Sendable {
    let id: Int
    let path: String
    let version: Int
    /// The agent that wrote it; nil for the owner's apps and paired devices.
    let author: String?
    var device: String? = nil
    var why: String? = nil
    let writtenAt: String
    let replacedAt: String
    var replacedBy: String? = nil
    /// The device whose write replaced or deleted it.
    var replacedByDevice: String? = nil
    let deleted: Bool
    /// Absent from the trash listing, and from history before Worker 0.8.6.
    var source: String? = nil
}

/// Who wrote a note's current text in Kore Cloud, and when.
struct CloudLiveVersion: Decodable, Sendable {
    let version: Int
    let author: String?
    let device: String?
    let why: String?
    let writtenAt: String
}

/// A note's history: who wrote its current text (nil once deleted, or from
/// an old Worker), then its kept texts, newest first.
struct CloudNoteHistory: Decodable, Sendable {
    let live: CloudLiveVersion?
    let versions: [CloudKeptVersion]
}

extension CloudClient {
    /// A note's kept texts, newest first, each with its text, and who wrote the current one.
    func history(path: String, limit: Int = 50) async throws -> CloudNoteHistory {
        try await request("/sync/history?path=\(Self.query(path))&limit=\(limit)&source=1")
    }

    /// One kept text, by its id (a trash entry's, to restore it).
    func keptVersion(id: Int) async throws -> CloudKeptVersion {
        try await request("/sync/version?id=\(id)")
    }

    /// Notes deleted on any device that Kore Cloud still keeps, most recently deleted first.
    func trash(limit: Int = 100) async throws -> [CloudKeptVersion] {
        struct Answer: Decodable { let notes: [CloudKeptVersion] }
        let answer: Answer = try await request("/sync/trash?limit=\(limit)")
        return answer.notes
    }

    static func query(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#/")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

/// Who wrote a version, as the Versions list names it.
enum VersionWriter: Equatable, Sendable {
    case agent(String)
    /// `kind` is `mac`, `iphone` or `ipad`; `isSelf` when it is this app.
    case device(name: String, kind: String, isSelf: Bool)
    /// A text written before Kore Cloud recorded devices.
    case unknown

    /// "This Mac", "This iPhone", "iPad", "Claude", "Kore Cloud".
    var label: String {
        switch self {
        case .agent(let name): name
        case .unknown: "Kore Cloud"
        case .device(let name, _, let isSelf): isSelf ? "This \(name)" : name
        }
    }

    /// The same in a sentence: "on this Mac", "on your iPhone", "by Claude";
    /// nil when nobody knows.
    var phrase: String? {
        switch self {
        case .agent(let name): "by \(name)"
        case .unknown: nil
        case .device(let name, _, true): "on this \(name)"
        // Two devices of a kind go by their own names: "on Studio iPhone".
        case .device(let name, _, false): ["Mac", "iPhone", "iPad"].contains(name) ? "on your \(name)" : "on \(name)"
        }
    }
}

/// This app, as Kore Cloud knows it: a paired device has an id; the owner's key none.
struct VersionsSelf: Sendable {
    let deviceID: String?

    init(_ access: CloudAccess?) { deviceID = access?.deviceId }
    init(deviceID: String?) { self.deviceID = deviceID }
}

/// What a version changed against the one before it.
enum VersionChange: Equatable, Sendable {
    case lines(added: Int, removed: Int)
    case created
    /// The oldest kept text: nothing older to compare with.
    case earliest
}

/// One row of the Versions list.
struct NoteVersionEntry: Identifiable, Sendable {
    /// Kore Cloud's id for a kept text; nil for the current one.
    let keptID: Int?
    let writer: VersionWriter
    /// When it was written (ISO): the current text's is when Kore Cloud stored it.
    let writtenAt: String
    let source: String
    /// The reason its writer gave (an agent's why, a restore).
    let why: String?
    var change: VersionChange = .earliest

    var id: String { keptID.map(String.init) ?? "current" }
    var isCurrent: Bool { keptID == nil }
    var date: Date { NoteVersions.date(writtenAt) ?? Date() }

    /// "+2 −1 lines", "Created", an agent's reason in quotes, "Restored a version".
    var summary: String {
        if let why { return NoteVersions.words(why: why) }
        switch change {
        case .created: return "Created"
        case .earliest: return "Earliest kept"
        case .lines(let added, let removed):
            let parts = [added > 0 ? "+\(added)" : nil, removed > 0 ? "−\(removed)" : nil].compactMap { $0 }
            if parts.isEmpty { return "Properties changed" }
            return parts.joined(separator: " ") + (added + removed == 1 ? " line" : " lines")
        }
    }
}

enum NoteVersions {
    /// An older `version` as it goes back over the note as it is `now`. The
    /// link is the one the note has: the version's own may be deleted since, and
    /// the live one must stay in reach. A private note stays private.
    static func restored(_ version: String, over now: String) -> String {
        let linked = NoteGist.setting(NoteGist.record(in: now), in: version)
        guard NoteText.isPrivate(now), !NoteText.isPrivate(linked) else { return linked }
        return NoteText.settingProperty(linked, key: "private", value: .bool(true))
    }

    /// A writer's reason as its row says it.
    static func words(why: String) -> String { why.hasPrefix("Restored ") ? "Restored a version" : "“\(why)”" }

    private static let deviceNames = ["mac": "Mac", "iphone": "iPhone", "ipad": "iPad"]

    /// Who wrote a text: an agent by its name; a paired device by its kind,
    /// or its own name when two devices share a kind; the owner's apps as the Mac.
    static func writer(author: String?, device: String?, devices: [CloudDevice], me: VersionsSelf) -> VersionWriter {
        if let author { return .agent(author) }
        guard let device else { return .unknown }
        if device == "owner" || device.hasPrefix("owner:") {
            return .device(name: "Mac", kind: "mac", isSelf: me.deviceID == nil)
        }
        let id = device.hasPrefix("device:") ? String(device.dropFirst("device:".count)) : device
        let found = devices.first { $0.id == id }
        let kind = found?.kind ?? "iphone"
        let shared = devices.filter { $0.kind == kind }.count > 1
        let name = shared && found != nil ? found!.name : (deviceNames[kind] ?? "iPhone")
        return .device(name: name, kind: kind, isSelf: me.deviceID == id)
    }

    /// Lines added and removed turning `before` into `after`.
    static func lineChanges(_ before: String, _ after: String) -> (added: Int, removed: Int) {
        LineDiff.hunks(lines(before), lines(after)).reduce(into: (0, 0)) { sum, hunk in
            sum.0 += hunk.lines.count
            sum.1 += hunk.end - hunk.start
        }
    }

    /// The timeline, newest first: `current` (this disk's text, written as
    /// Kore Cloud's live version says), then the kept texts. A kept text equal
    /// to the one after it is a resave that changed nothing, and is left out.
    static func timeline(history: CloudNoteHistory, current: String, devices: [CloudDevice], me: VersionsSelf, now: Date = Date()) -> [NoteVersionEntry] {
        let live = history.live
        let mine = me.deviceID.map { "device:\($0)" } ?? "owner"
        var entries = [NoteVersionEntry(
            keptID: nil,
            writer: live.map { writer(author: $0.author, device: $0.device, devices: devices, me: me) }
                ?? writer(author: nil, device: mine, devices: devices, me: me),
            writtenAt: live?.writtenAt ?? iso(now),
            source: current,
            why: live?.why)]
        for kept in history.versions {
            guard let source = kept.source, source != entries.last?.source else { continue }
            entries.append(NoteVersionEntry(
                keptID: kept.id,
                writer: writer(author: kept.author, device: kept.device, devices: devices, me: me),
                writtenAt: kept.writtenAt, source: source, why: kept.why))
        }
        let oldest = history.versions.last?.version
        for index in entries.indices {
            if index + 1 < entries.count {
                let (added, removed) = lineChanges(entries[index + 1].source, entries[index].source)
                entries[index].change = .lines(added: added, removed: removed)
            } else {
                let first = entries[index].isCurrent ? history.versions.isEmpty : oldest == 1
                entries[index].change = first ? .created : .earliest
            }
        }
        return entries
    }

    /// The reason a restore gives Kore Cloud, so the text it replaces is kept.
    static func restoreReason(_ entry: NoteVersionEntry) -> String {
        "Restored the version of \(entry.writtenAt)"
    }

    /// How many names a restored note tries before giving up.
    static let restoreAttempts = 20

    /// Where a deleted note comes back on its `attempt`-th try: its own path,
    /// then `Plan (restored).md`, `Plan (restored 2).md`… beside it, so a
    /// note made since at that name is never written over.
    static func restoredPath(_ path: String, attempt: Int) -> String {
        guard attempt > 0 else { return path }
        let folder = (path as NSString).deletingLastPathComponent
        var stem = (path as NSString).lastPathComponent
        if stem.lowercased().hasSuffix(".md") { stem = String(stem.dropLast(3)) }
        let name = stem + (attempt == 1 ? " (restored)" : " (restored \(attempt))") + ".md"
        return folder.isEmpty ? name : folder + "/" + name
    }

    // MARK: Day labels

    /// "Today", "Yesterday", a weekday this week, else "Dec 9" (or "Dec 9, 2025").
    static func dayLabel(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 99
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US")
        if days < 7 {
            format.dateFormat = "EEEE"
        } else {
            format.dateFormat = calendar.component(.year, from: date) == calendar.component(.year, from: now) ? "MMM d" : "MMM d, yyyy"
        }
        return format.string(from: date)
    }

    /// One day of the list.
    struct Day: Identifiable, Sendable {
        let label: String
        var entries: [NoteVersionEntry]
        var id: String { entries.first?.id ?? label }
    }

    /// The entries by day, newest first; the current text always heads Today.
    static func byDay(_ entries: [NoteVersionEntry], now: Date = Date()) -> [Day] {
        var groups: [Day] = []
        for entry in entries {
            let label = entry.isCurrent ? "Today" : dayLabel(entry.date, now: now)
            if groups.last?.label == label { groups[groups.count - 1].entries.append(entry) }
            else { groups.append(Day(label: label, entries: [entry])) }
        }
        return groups
    }

    /// The notes deleted on one day, newest first.
    struct DeletedDay: Identifiable, Sendable {
        let label: String
        var notes: [CloudKeptVersion]
        var id: Int { notes.first?.id ?? 0 }
    }

    /// Recently deleted by day, in the order Kore Cloud gives them.
    static func byDay(_ deleted: [CloudKeptVersion], now: Date = Date()) -> [DeletedDay] {
        var days: [DeletedDay] = []
        for note in deleted {
            let label = date(note.replacedAt).map { dayLabel($0, now: now) } ?? "Earlier"
            if days.last?.label == label { days[days.count - 1].notes.append(note) } else { days.append(DeletedDay(label: label, notes: [note])) }
        }
        return days
    }

    /// Who deleted a note, and from where.
    static func deleter(of note: CloudKeptVersion, devices: [CloudDevice], me: VersionsSelf) -> VersionWriter {
        writer(author: note.replacedBy, device: note.replacedByDevice, devices: devices, me: me)
    }

    /// "Today 7:05pm", "Yesterday 6:47pm", "Dec 9 10:05am".
    static func moment(_ entry: NoteVersionEntry, now: Date = Date()) -> String {
        "\(dayLabel(entry.date, now: now)) \(clock(entry.date))"
    }

    /// Kore's time of day: `6:21pm`, as every list in the app writes it.
    static func clock(_ date: Date) -> String { clockFormat.string(from: date).lowercased() }
    private static let clockFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "h:mma"
        return f
    }()

    /// What the list's foot promises.
    static let promise = "Kore Cloud keeps every version for 12 months. Restoring makes a new version, so nothing is ever lost."

    // MARK: Dates

    static func date(_ iso: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
    }

    static func iso(_ date: Date) -> String {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format.string(from: date)
    }

    // MARK: Diff

    static func lines(_ text: String) -> [String] {
        var split = text.components(separatedBy: "\n")
        if split.last == "" { split.removeLast() }
        return split
    }

    /// Most of a line that may change and still read as one edited line.
    private static let wordDiffMaxChanged = 0.6

    /// `after` with what changed since `before` marked as ranges into it:
    /// added words and lines as `added`, removed ones as struck text put back
    /// in place (`removed`). Lines inside code fences are left unmarked
    /// (removed ones out), as Tauri's version view does.
    struct Diff: Sendable {
        var text = ""
        /// UTF-16 ranges in `text`.
        var added: [NSRange] = []
        var removed: [NSRange] = []
    }

    static func diff(before: String?, after: String) -> Diff {
        var out = Diff()
        guard let before else { out.text = after; return out }
        let old = lines(before), new = lines(after)
        var fenced = false
        func isFence(_ line: String) -> Bool {
            let t = line.drop { $0 == " " || $0 == "\t" }
            return t.hasPrefix("```") || t.hasPrefix("~~~")
        }
        func append(_ piece: String, _ kind: Int = 0) {
            let start = (out.text as NSString).length
            out.text += piece
            let range = NSRange(location: start, length: (piece as NSString).length)
            guard range.length > 0, !piece.allSatisfy(\.isWhitespace) else { return }
            if kind > 0 { out.added.append(range) } else if kind < 0 { out.removed.append(range) }
        }
        func line(_ text: String, _ kind: Int = 0) {
            // Marks start after the line's block syntax (list, task, heading, quote).
            let prefix = blockPrefix(text)
            append(String(text.prefix(prefix)))
            append(String(text.dropFirst(prefix)), kind)
            append("\n")
        }
        func same(_ lines: ArraySlice<String>) {
            for l in lines {
                line(l)
                if isFence(l) { fenced.toggle() }
            }
        }
        var cursor = 0
        for hunk in LineDiff.hunks(old, new) {
            same(old[cursor..<hunk.start])
            let removed = Array(old[hunk.start..<hunk.end]), added = hunk.lines
            if fenced || added.contains(where: isFence) || removed.contains(where: isFence) {
                same(added[...])
            } else if removed.count == added.count {
                for (was, now) in zip(removed, added) {
                    if !words(was, now, append: append) {
                        if !was.allSatisfy(\.isWhitespace) { line(was, -1) }
                        line(now, now.allSatisfy(\.isWhitespace) ? 0 : 1)
                    }
                }
            } else {
                for was in removed where !was.allSatisfy(\.isWhitespace) { line(was, -1) }
                for now in added { line(now, now.allSatisfy(\.isWhitespace) ? 0 : 1) }
            }
            cursor = hunk.end
        }
        same(old[cursor...])
        return out
    }

    /// One edited line, word by word; false when most of it changed.
    private static func words(_ before: String, _ after: String, append: (String, Int) -> Void) -> Bool {
        let prefix = blockPrefix(after)
        guard blockPrefix(before) == prefix, before.prefix(prefix) == after.prefix(prefix) else { return false }
        let oldWords = tokens(String(before.dropFirst(prefix))), newWords = tokens(String(after.dropFirst(prefix)))
        let hunks = LineDiff.hunks(oldWords, newWords)
        let changed = hunks.reduce(0) { $0 + max($1.end - $1.start, $1.lines.count) }
        if Double(changed) > Double(max(oldWords.count, newWords.count)) * wordDiffMaxChanged { return false }
        append(String(after.prefix(prefix)), 0)
        var cursor = 0
        for hunk in hunks {
            append(oldWords[cursor..<hunk.start].joined(), 0)
            let removed = oldWords[hunk.start..<hunk.end].joined()
            let added = hunk.lines.joined()
            if !removed.allSatisfy(\.isWhitespace) {
                append(removed, -1)
                if !added.allSatisfy(\.isWhitespace), removed.last?.isWhitespace != true { append(" ", 0) }
            }
            append(added, 1)
            cursor = hunk.end
        }
        append(oldWords[cursor...].joined(), 0)
        append("\n", 0)
        return true
    }

    /// Words and the runs of space between them, in order.
    private static func tokens(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        var inSpace: Bool?
        for ch in text {
            let space = ch.isWhitespace
            if inSpace != nil, space != inSpace { out.append(current); current = "" }
            current.append(ch)
            inSpace = space
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// Characters of block syntax at a line's start: lists, tasks, headings, quotes.
    static func blockPrefix(_ line: String) -> Int {
        let chars = Array(line)
        var i = 0
        func spaces() { while i < chars.count, chars[i] == " " || chars[i] == "\t" { i += 1 } }
        while true {
            let start = i
            spaces()
            guard i < chars.count else { return start }
            let c = chars[i]
            if "-*+".contains(c), i + 1 < chars.count, chars[i + 1] == " " {
                i += 1; spaces()
                if i + 2 < chars.count, chars[i] == "[", "xX /?>-".contains(chars[i + 1]), chars[i + 2] == "]" {
                    i += 3; spaces()
                }
            } else if c.isNumber {
                var j = i
                while j < chars.count, chars[j].isNumber { j += 1 }
                guard j < chars.count, chars[j] == "." || chars[j] == ")", j + 1 < chars.count, chars[j + 1] == " " else { return start }
                i = j + 1; spaces()
            } else if c == "#" {
                var j = i
                while j < chars.count, chars[j] == "#", j - i < 6 { j += 1 }
                guard j < chars.count, chars[j] == " " else { return start }
                i = j; spaces()
            } else if c == ">" {
                i += 1
                if i < chars.count, chars[i] == " " { i += 1 }
            } else {
                return start
            }
        }
    }
}
