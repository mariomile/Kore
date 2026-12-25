import Foundation

/// The in-app changelog ("What's new"), as Tauri's packages/core/src/app/changelog.ts:
/// the bundled CHANGELOG.md read into releases a person can read, and when an
/// update deserves an announcement. A release is `## 0.3.5 (2026-12-11)` (or
/// release-please's `## [0.3.5](…) (2026-12-11)`) with `### New`, `### Faster`
/// and `### Fixed` groups of `- ` lines; anything else is skipped.
enum Changelog {
    enum Kind: String, CaseIterable, Sendable { case new, faster, fixed }

    struct Group: Equatable, Sendable {
        let kind: Kind
        /// One plain sentence per change, links and commit codes removed.
        let items: [String]
    }

    /// A change worth its own line in What's new: `- **[Icon] Title:** one line`.
    struct Highlight: Hashable, Sendable {
        /// A Kore icon's name; its group's when the line names none.
        let icon: String
        let title: String
        let detail: String
        /// Where the update feed says its picture is (`Picture`).
        var picture: Picture?
    }

    /// A highlight's picture, one for each appearance.
    struct Picture: Hashable, Sendable {
        let light: URL
        let dark: URL
    }

    struct Release: Equatable, Identifiable, Sendable {
        /// `0.3.5`
        let version: String
        /// The release day as `YYYY-MM-DD`, or nil when the heading has none.
        let date: String?
        /// Non-empty groups only, ordered new, faster, fixed.
        let groups: [Group]
        var highlights: [Highlight] = []
        var id: String { version }

        /// The groups without what the highlights already tell.
        var rest: [Group] {
            let told = Set(highlights.map(\.detail))
            return groups.compactMap { group in
                let items = group.items.filter { !told.contains($0) }
                return items.isEmpty ? nil : Group(kind: group.kind, items: items)
            }
        }
    }

    private static let releaseHeading = try! NSRegularExpression(pattern: #"^## (?:\[(\d+\.\d+\.\d+)\]\([^)]*\)|(\d+\.\d+\.\d+))(?: \((\d{4}-\d{2}-\d{2})\))?\s*$"#)
    private static let groupHeading = try! NSRegularExpression(pattern: #"^### (.+?)\s*$"#)
    private static let item = try! NSRegularExpression(pattern: #"^[*-] (.+)$"#)

    private static let titled = try! NSRegularExpression(pattern: #"^[*-] \*\*(?:\[([A-Za-z0-9-]+)\]\s*|(?![a-z]))([^*]+?):\*\*\s*(.+)$"#)

    /// The highlight a changelog line spells out, or nil for a plain one. One
    /// in small letters without an icon is release-please's `**scope:**`.
    static func highlight(_ line: String, in kind: Kind) -> Highlight? {
        let ns = line as NSString
        guard let match = titled.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let icon = match.range(at: 1)
        return Highlight(icon: icon.location == NSNotFound ? kind.icon : ns.substring(with: icon),
                         title: ns.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces),
                         detail: itemText(ns.substring(with: match.range(at: 3))))
    }

    private static let pictured = try! NSRegularExpression(pattern: #"^!\[light\]\((https://[^)\s]+)\) !\[dark\]\((https://[^)\s]+)\)\s*$"#)

    /// The picture line the update feed puts under a highlight.
    private static func picture(_ line: String) -> Picture? {
        let ns = line as NSString
        guard let match = pictured.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
              let light = URL(string: ns.substring(with: match.range(at: 1))),
              let dark = URL(string: ns.substring(with: match.range(at: 2))) else { return nil }
        return Picture(light: light, dark: dark)
    }

    /// Section titles to the group a person reads (release-please's and
    /// Kore Native's own). Others are skipped.
    private static let groupKinds: [String: Kind] = [
        "Features": .new, "Performance Improvements": .faster, "Bug Fixes": .fixed,
        "New": .new, "Faster": .faster, "Fixed": .fixed,
    ]

    /// A bullet as a sentence: no `**scope:**` prefix, no trailing
    /// `([#914](…))` references, no link or code syntax, a capital first letter.
    static func itemText(_ raw: String) -> String {
        var text = raw
        text = text.replacingOccurrences(of: #"^\*\*[^*]+:\*\*\s*"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?:\s*\(\[[^\]]+\]\([^)]*\)\))+\s*$"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: #"`([^`]+)`"#, with: "$1", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }

    /// The changelog's releases, newest first, as the file lists them.
    static func parse(_ markdown: String) -> [Release] {
        var releases: [Release] = []
        var open: (version: String, date: String?, items: [Kind: [String]], highlights: [Highlight])?
        var group: Kind?

        func close() {
            guard let release = open else { return }
            let groups = Kind.allCases.compactMap { kind in release.items[kind].flatMap { $0.isEmpty ? nil : Group(kind: kind, items: $0) } }
            if !groups.isEmpty { releases.append(Release(version: release.version, date: release.date, groups: groups, highlights: release.highlights)) }
            open = nil
        }

        for line in markdown.components(separatedBy: "\n") {
            let ns = line as NSString
            let full = NSRange(location: 0, length: ns.length)
            if line.hasPrefix("## ") {
                close()
                group = nil
                if let m = releaseHeading.firstMatch(in: line, range: full) {
                    let version = m.range(at: 1).location != NSNotFound ? ns.substring(with: m.range(at: 1)) : ns.substring(with: m.range(at: 2))
                    let date = m.range(at: 3).location != NSNotFound ? ns.substring(with: m.range(at: 3)) : nil
                    open = (version, date, [:], [])
                }
                continue
            }
            guard open != nil else { continue }
            if let m = groupHeading.firstMatch(in: line, range: full) {
                group = groupKinds[ns.substring(with: m.range(at: 1))]
                continue
            }
            if let m = item.firstMatch(in: line, range: full), let group {
                let text = itemText(ns.substring(with: m.range(at: 1)))
                guard !text.isEmpty else { continue }
                open?.items[group, default: []].append(text)
                if let highlight = highlight(line, in: group) { open?.highlights.append(highlight) }
            } else if let picture = picture(line), let last = open?.highlights.indices.last {
                open?.highlights[last].picture = picture
            }
        }
        close()
        return releases
    }

    /// Numeric `major.minor.patch` comparison; prerelease and build tags are ignored.
    static func compare(_ a: String, _ b: String) -> Int {
        func parts(_ version: String) -> [Int] {
            version.replacingOccurrences(of: #"[-+].*$"#, with: "", options: .regularExpression)
                .split(separator: ".", omittingEmptySubsequences: false).map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let left = parts(a), right = parts(b)
        for index in 0..<max(left.count, right.count) {
            let difference = (index < left.count ? left[index] : 0) - (index < right.count ? right[index] : 0)
            if difference != 0 { return difference > 0 ? 1 : -1 }
        }
        return 0
    }

    /// Launching `current` after last seeing `lastSeen` is an update worth
    /// announcing. A first launch (nothing seen yet) is not.
    static func isUpdate(since lastSeen: String?, current: String) -> Bool {
        guard let lastSeen else { return false }
        return compare(current, lastSeen) > 0
    }

    /// The releases newer than `lastSeen`, up to and including `current`.
    static func releases(_ releases: [Release], since lastSeen: String, current: String) -> [Release] {
        releases.filter { compare($0.version, lastSeen) > 0 && compare($0.version, current) <= 0 }
    }
}

/// The running app's changelog and the post-update announcement.
enum WhatsNew {
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    /// Where the changelog and its pictures are: the app, or the folder a UI
    /// test gives it (`-KoreReleaseNotes <folder>`).
    static var home: URL? {
        UserDefaults.standard.string(forKey: "KoreReleaseNotes").map { URL(fileURLWithPath: $0, isDirectory: true) } ?? Bundle.main.resourceURL
    }

    static var releases: [Changelog.Release] {
        guard let url = home?.appending(path: "CHANGELOG.md"), let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return Changelog.parse(text)
    }

    /// The version this device last launched, so the next launch can tell it was updated.
    static let lastSeenKey = "kore.whatsNew.lastSeenVersion"

    struct Announcement: Equatable {
        let version: String
        /// The version before the update: What's new opens on the releases after it.
        let since: String
        let headline: String
    }

    /// Once per launch: records the version, and returns the toast to show
    /// when this launch is an update with user-facing changes. A first
    /// launch, and runs on a given vault (UI tests, benches) unless they ask
    /// for it, stay quiet.
    static func announce(defaults: UserDefaults = .standard, current: String = version, releases: @autoclosure () -> [Changelog.Release] = releases) -> Announcement? {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-KoreVaultPath"), !arguments.contains("-KoreAnnounceUpdate") { return nil }
        // Before 0.3.6 the version was kept as the once-only sheet's `whatsNew.seen`.
        let lastSeen = defaults.string(forKey: lastSeenKey) ?? defaults.string(forKey: "whatsNew.seen")
        defaults.set(current, forKey: lastSeenKey)
        guard Changelog.isUpdate(since: lastSeen, current: current), let lastSeen else { return nil }
        let news = Changelog.releases(releases(), since: lastSeen, current: current)
        let changes = news.flatMap { $0.groups.flatMap(\.items) }
        guard let first = news.flatMap(\.highlights).first?.title ?? changes.first else { return nil }
        return Announcement(version: current, since: lastSeen, headline: changes.count > 1 ? "\(first) · and \(changes.count - 1) more" : first)
    }
}

extension Changelog.Kind {
    /// The group's heading.
    var title: String {
        switch self { case .new: "New"; case .faster: "Faster"; case .fixed: "Fixed" }
    }

    /// The group's icon (KoreIcon name).
    var icon: String {
        switch self { case .new: "Sparkles"; case .faster: "Bolt"; case .fixed: "Check" }
    }
}

extension Changelog {
    /// `2026-12-11` as the person's short date ("Dec 11").
    static func day(_ iso: String) -> String? {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        let thisYear = Calendar.current.component(.year, from: .now) == parts[0]
        return thisYear ? date.formatted(.dateTime.month(.abbreviated).day()) : date.formatted(.dateTime.month(.abbreviated).day().year())
    }
}
