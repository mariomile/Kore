import Foundation

/// Kore's three-way note merge, ported line for line from
/// `packages/core/src/sync/note-merge.ts` (and the Myers line diff in
/// `packages/utils/src/line-diff.ts`) so a note edited on the iPhone and the
/// Mac between syncs merges here exactly as it does there:
///
/// - edits that don't touch all land, this device's lines first;
/// - the same edit on both sides lands once;
/// - the same lines changed two ways keep both versions, one after the other;
/// - in the frontmatter a clash takes the newer side's value.
///
/// Text is compared byte for byte (UTF-8), never by Swift's Unicode
/// equivalence, so a note travels exactly as it was written.
enum NoteMerge {
    enum Newer { case ours, theirs }

    /// The merged note, or nil when a side already carries conflict markers.
    static func merge(base: String, ours: String, theirs: String, newer: Newer) -> String? {
        if same(ours, theirs) { return ours }
        if hasConflictMarkers(ours) || hasConflictMarkers(theirs) { return nil }
        return lineMerge(base: base, ours: ours, theirs: theirs, newer: newer)
    }

    /// `merge`, for a sync that can't ask anyone and must never drop a side
    /// (`mergeNoteTextKeepingBoth` in note-merge.ts, byte for byte): where the
    /// merge gives up (a side holds old conflict markers), both whole bodies
    /// stay in the note, this device's first, under the `newer` side's
    /// properties. Never a copy file (Mario, Kore #568).
    static func keepBoth(base: String, ours: String, theirs: String, newer: Newer) -> String {
        if let merged = merge(base: base, ours: ours, theirs: theirs, newer: newer) { return merged }
        let (ourHeader, ourBody) = splitHeader(ours)
        let (theirHeader, theirBody) = splitHeader(theirs)
        // `ourBody.replace(/\n*$/, '\n')`: its trailing newlines become one.
        var body = Array(ourBody.utf8)
        while body.last == UInt8(ascii: "\n") { body.removeLast() }
        body.append(UInt8(ascii: "\n"))
        return (newer == .ours ? ourHeader : theirHeader) + String(decoding: body, as: UTF8.self) + "\n" + theirBody
    }

    /// `keepBoth` for two texts whose common ancestor is not known: every line
    /// of either stays, the shared ones once. No line can be told deleted from
    /// one never there, so none is dropped.
    static func union(ours: String, theirs: String, newer: Newer) -> String {
        keepBoth(base: common(ours, theirs), ours: ours, theirs: theirs, newer: newer)
    }

    /// The lines both texts hold, in their order.
    static func common(_ one: String, _ other: String) -> String {
        let all = lines(one)
        var kept: [String] = [], cursor = 0
        for hunk in LineDiff.hunks(all, lines(other)) {
            kept += all[cursor..<hunk.start]
            cursor = hunk.end
        }
        return (kept + all[cursor...]).joined(separator: "\n")
    }

    /// The same lines of the body changed two ways: the clash a person
    /// settles (the note's conflict prompt). Separate lines, the same edit
    /// twice, or two additions at one spot merge without asking; the
    /// frontmatter takes the newer side, so it never asks.
    static func clashes(base: String, ours: String, theirs: String) -> Bool {
        if same(ours, theirs) { return false }
        var clash = false
        _ = mergeLines(splitHeader(base).1, splitHeader(ours).1, splitHeader(theirs).1) { mine, _ in
            clash = true
            return mine
        }
        return clash
    }

    /// The merge itself, markers or not: a text that means to hold them (the
    /// Undo of a conflict's answer) goes through here.
    static func lineMerge(base: String, ours: String, theirs: String, newer: Newer) -> String {
        let (baseHeader, baseBody) = splitHeader(base)
        let (ourHeader, ourBody) = splitHeader(ours)
        let (theirHeader, theirBody) = splitHeader(theirs)
        let newerHeader = newer == .ours ? ourHeader : theirHeader
        let header = mergeLines(baseHeader, ourHeader, theirHeader) { mine, other in newer == .ours ? mine : other }
        let body = mergeLines(baseBody, ourBody, theirBody) { mine, other in mine + other }
        // A header merge that breaks the YAML (the same property added on
        // both devices) falls back to the newer side's header whole.
        if headerIsBroken(header), !headerIsBroken(newerHeader) { return newerHeader + body }
        return header + body
    }

    /// Byte equality: `==` on String treats canonically equivalent text as equal.
    static func same(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }

    /// `source.split('\n')` as JavaScript does it: CRLF lines keep their `\r`.
    static func lines(_ text: String) -> [String] {
        text.utf8.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
    }

    // MARK: Frontmatter

    private static let openFence = try! NSRegularExpression(pattern: "^---[ \\t]*\\r?\\n")
    private static let closeFence = try! NSRegularExpression(pattern: "(?:^|\\r?\\n)---[ \\t]*(?:\\r?\\n|$)")

    /// The frontmatter block (fences included, empty when none) and the body,
    /// split where `splitFrontmatter` in frontmatter.ts splits it.
    static func splitHeader(_ source: String) -> (String, String) {
        let ns = source as NSString
        guard let open = openFence.firstMatch(in: source, range: NSRange(location: 0, length: ns.length)) else { return ("", source) }
        let afterOpen = open.range.length
        let restRange = NSRange(location: afterOpen, length: ns.length - afterOpen)
        // `^` must mean the start of the rest, as in the TS slice.
        let rest = ns.substring(with: restRange)
        guard let close = closeFence.firstMatch(in: rest, range: NSRange(location: 0, length: (rest as NSString).length)) else { return ("", source) }
        let bodyOffset = afterOpen + close.range.location + close.range.length
        return (ns.substring(to: bodyOffset), ns.substring(from: bodyOffset))
    }

    /// YAML that the `yaml` package would refuse. The case a merge can make
    /// is one key twice at the top level, which is what this checks.
    /// The YAML breaks a line merge can make, checked line by line: the same
    /// top-level key twice, a top-level line that is not `key: value` (a plain
    /// scalar inside a mapping), and a top-level `- item` that does not follow
    /// a key with an empty value. parseFrontmatter rejects each of these.
    static func headerIsBroken(_ header: String) -> Bool {
        guard !header.isEmpty else { return false }
        var seen = Set<String>()
        var listAllowed = false
        for raw in lines(header).dropFirst() {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            guard let first = line.first, first != " ", first != "\t", first != "#", !line.hasPrefix("---") else { continue }
            if first == "-" {
                if !listAllowed { return true }
                continue
            }
            guard let colon = line.range(of: ": ")?.lowerBound ?? line.range(of: ":\t")?.lowerBound
                ?? (line.hasSuffix(":") ? line.index(before: line.endIndex) : nil) else { return true }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            // A list may follow a key with no value, or one with only a
            // comment or an anchor (`tags: # mine`, `tags: &t`).
            let value = line[colon...].dropFirst().trimmingCharacters(in: .whitespaces)
            listAllowed = value.isEmpty || value.hasPrefix("#") || (value.hasPrefix("&") && !value.contains(" "))
            // A plain value can't hold `: ` (`title: a: b`); quoted or flow can.
            if let first = value.first, !"\"'{[|>".contains(first),
               (value.range(of: " #").map { value[..<$0.lowerBound] } ?? value[...]).contains(": ") { return true }
            if key.isEmpty { continue }
            if !seen.insert(key).inserted { return true }
        }
        return false
    }

    /// A full `<<<<<<< ` / `=======` / `>>>>>>> ` block outside fenced code.
    static func hasConflictMarkers(_ source: String) -> Bool {
        var stage = 0
        var fenced = false
        for raw in lines(source) {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { fenced.toggle(); continue }
            if fenced { continue }
            switch stage {
            case 0 where line.hasPrefix("<<<<<<< "): stage = 1
            case 1 where line == "=======": stage = 2
            case 2 where line.hasPrefix(">>>>>>> "): return true
            default: break
            }
        }
        return false
    }

    // MARK: Line merge

    private typealias OnClash = ([String], [String]) -> [String]

    private static func mergeLines(_ base: String, _ ours: String, _ theirs: String, onClash: OnClash) -> String {
        let baseLines = lines(base)
        var out: [String] = []
        var cursor = 0
        for group in changeGroups(baseLines, lines(ours), lines(theirs)) {
            out += baseLines[cursor..<group.lo]
            out += resolve(baseLines, group, onClash)
            cursor = group.hi
        }
        out += baseLines[cursor...]
        return out.joined(separator: "\n")
    }

    private struct Group {
        var lo: Int, hi: Int
        var ours: [LineHunk] = [], theirs: [LineHunk] = []
    }

    private static func changeGroups(_ base: [String], _ ours: [String], _ theirs: [String]) -> [Group] {
        let tagged = (LineDiff.hunks(base, ours).map { ($0, true) } + LineDiff.hunks(base, theirs).map { ($0, false) })
            .enumerated()
            .sorted { a, b in
                let (x, y) = (a.element.0, b.element.0)
                if x.start != y.start { return x.start < y.start }
                if x.end != y.end { return x.end < y.end }
                return a.offset < b.offset // Array.sort in JS is stable
            }
            .map(\.element)
        var groups: [Group] = []
        for (hunk, isOurs) in tagged {
            if var last = groups.last, overlaps(last.lo, last.hi, hunk) {
                last.lo = min(last.lo, hunk.start)
                last.hi = max(last.hi, hunk.end)
                if isOurs { last.ours.append(hunk) } else { last.theirs.append(hunk) }
                groups[groups.count - 1] = last
            } else {
                var group = Group(lo: hunk.start, hi: hunk.end)
                if isOurs { group.ours.append(hunk) } else { group.theirs.append(hunk) }
                groups.append(group)
            }
        }
        return groups
    }

    /// Whether `hunk` touches the group spanning base `[lo, hi)`: neighbours
    /// don't, two insertions at one point do, and so does an insertion
    /// strictly inside a changed range.
    private static func overlaps(_ lo: Int, _ hi: Int, _ hunk: LineHunk) -> Bool {
        let groupIsInsertion = lo == hi
        let hunkIsInsertion = hunk.start == hunk.end
        if groupIsInsertion, hunkIsInsertion { return hunk.start == lo }
        if groupIsInsertion { return hunk.start < lo && lo < hunk.end }
        if hunkIsInsertion { return lo < hunk.start && hunk.start < hi }
        return hunk.start < hi && hunk.end > lo
    }

    private static func resolve(_ base: [String], _ group: Group, _ onClash: OnClash) -> [String] {
        let ourText = apply(base, group.lo, group.hi, group.ours)
        let theirText = apply(base, group.lo, group.hi, group.theirs)
        if group.theirs.isEmpty { return ourText }
        if group.ours.isEmpty || sameLines(ourText, theirText) { return theirText }
        if group.lo == group.hi { return ourText + theirText } // both added here: keep both
        return onClash(ourText, theirText)
    }

    private static func apply(_ base: [String], _ lo: Int, _ hi: Int, _ hunks: [LineHunk]) -> [String] {
        var out: [String] = []
        var cursor = lo
        for hunk in hunks {
            out += base[cursor..<hunk.start]
            out += hunk.lines
            cursor = hunk.end
        }
        out += base[cursor..<hi]
        return out
    }

    private static func sameLines(_ a: [String], _ b: [String]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { same($0, $1) }
    }
}

/// One change: lines `[start, end)` of the old text became `lines`.
struct LineHunk {
    let start: Int
    let end: Int
    let lines: [String]
}

/// Myers' O(ND) shortest edit script after trimming the common prefix and
/// suffix, as `lineHunks` in line-diff.ts. Lines are compared as bytes.
enum LineDiff {
    static func hunks(_ before: [String], _ after: [String]) -> [LineHunk] {
        rows(before.map { Data($0.utf8) }, after.map { Data($0.utf8) }, atMost: 4000).map { old, new in
            LineHunk(start: old.lowerBound, end: old.upperBound, lines: Array(after[new]))
        }
    }

    /// Which lines took the place of which, by their rows. Past `most`
    /// differing lines the whole middle is one pair.
    static func rows(_ before: [Data], _ after: [Data], atMost most: Int) -> [(old: Range<Int>, new: Range<Int>)] {
        // Intern lines by their bytes so the search compares integers.
        var ids: [Data: Int] = [:]
        func id(_ line: Data) -> Int {
            if let known = ids[line] { return known }
            ids[line] = ids.count
            return ids.count - 1
        }
        let old = before.map(id), new = after.map(id)
        var prefix = 0
        while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < old.count - prefix, suffix < new.count - prefix,
              old[old.count - 1 - suffix] == new[new.count - 1 - suffix] { suffix += 1 }
        let a = Array(old[prefix..<(old.count - suffix)])
        let b = Array(new[prefix..<(new.count - suffix)])
        if a.isEmpty, b.isEmpty { return [] }
        let matches = myersMatches(a, b, atMost: most) ?? []
        var rows: [(old: Range<Int>, new: Range<Int>)] = []
        var i = 0, j = 0
        for (mi, mj) in matches + [(a.count, b.count)] {
            if mi > i || mj > j { rows.append((old: prefix + i..<prefix + mi, new: prefix + j..<prefix + mj)) }
            i = mi + 1
            j = mj + 1
        }
        return rows
    }

    private static func myersMatches(_ a: [Int], _ b: [Int], atMost most: Int) -> [(Int, Int)]? {
        let n = a.count, m = b.count
        let maxD = min(n + m, most)
        let offset = maxD + 1
        var v = [Int](repeating: 0, count: 2 * maxD + 3)
        func movesDown(_ frontier: [Int], _ k: Int, _ d: Int) -> Bool {
            k == -d || (k != d && frontier[offset + k - 1] < frontier[offset + k + 1])
        }
        var trace: [[Int]] = []
        var found = false
        var d = 0
        while d <= maxD, !found {
            trace.append(v)
            var k = -d
            while k <= d {
                var x = movesDown(v, k, d) ? v[offset + k + 1] : v[offset + k - 1] + 1
                var y = x - k
                while x < n, y < m, a[x] == b[y] { x += 1; y += 1 }
                v[offset + k] = x
                if x >= n, y >= m { found = true; break }
                k += 2
            }
            d += 1
        }
        guard found else { return nil }
        var matches: [(Int, Int)] = []
        var x = n, y = m
        for d in stride(from: trace.count - 1, through: 0, by: -1) {
            let frontier = trace[d]
            let k = x - y
            let prevK = movesDown(frontier, k, d) ? k + 1 : k - 1
            let prevX = d == 0 ? 0 : frontier[offset + prevK]
            let prevY = d == 0 ? 0 : prevX - prevK
            while x > prevX, y > prevY {
                x -= 1
                y -= 1
                matches.append((x, y))
            }
            x = prevX
            y = prevY
        }
        return matches.reversed()
    }
}
