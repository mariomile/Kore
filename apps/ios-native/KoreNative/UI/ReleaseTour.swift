import Foundation

/// What's new as both apps show it: a page for each highlight that has a
/// picture, newest version first, then one page with every other change.
/// Nothing is left out: what gets no page of its own is on the last one.
struct ReleaseTour: Equatable {
    struct Page: Equatable {
        let version: String
        let date: String?
        let highlight: Changelog.Highlight
        let picture: Changelog.Picture
    }

    /// A version's changes that have no page.
    struct Rest: Equatable, Identifiable {
        struct Line: Hashable {
            /// A highlight's title; nil for a plain change.
            let title: String?
            let text: String
        }

        struct Group: Equatable {
            let kind: Changelog.Kind
            let lines: [Line]
        }

        let version: String
        let date: String?
        let groups: [Group]
        var id: String { version }
    }

    /// Where the carousel can stop.
    enum Stop: Equatable, Identifiable {
        case page(Page)
        case rest([Rest])

        var id: String {
            switch self {
            case .page(let page): "\(page.version) \(page.highlight.title)"
            case .rest: "rest"
            }
        }
    }

    /// The most pages one version gets, and a whole tour.
    static let perVersion = 4, most = 8

    let stops: [Stop]

    /// The tour of `releases`, newest first.
    init(_ releases: [Changelog.Release], picture: (String, Changelog.Highlight) -> Changelog.Picture? = Self.picture) {
        var pages: [Page] = []
        var rest: [Rest] = []
        for release in releases {
            let room = min(Self.perVersion, Self.most - pages.count)
            let shown = release.highlights
                .compactMap { highlight in
                    picture(release.version, highlight).map { Page(version: release.version, date: release.date, highlight: highlight, picture: $0) }
                }
                .prefix(room)
            let told = Set(shown.map(\.highlight.detail))
            pages += shown
            let left = Rest(release, without: told)
            if !left.groups.isEmpty { rest.append(left) }
        }
        stops = pages.map(Stop.page) + (rest.isEmpty ? [] : [.rest(rest)])
    }

    /// One version as text alone, as an earlier one is read.
    init(reading release: Changelog.Release) {
        stops = [.rest([Rest(release)])]
    }

    /// The feed's picture, else the one this app carries.
    static func picture(_ version: String, _ highlight: Changelog.Highlight) -> Changelog.Picture? {
        if let picture = highlight.picture { return picture }
        func file(_ scheme: String) -> URL? {
            WhatsNew.home.map { $0.appending(path: "WhatsNew/\(version)/\(slug(highlight.title))-\(scheme).jpg") }
                .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        }
        guard let light = file("light"), let dark = file("dark") else { return nil }
        return Changelog.Picture(light: light, dark: dark)
    }

    /// A title as its picture's file name (`scripts/whats-new.py` names them so):
    /// "Kore’s own bar" is `kore-s-own-bar`.
    static func slug(_ title: String) -> String {
        title.lowercased().split { !("a"..."z").contains($0) && !("0"..."9").contains($0) }.joined(separator: "-")
    }
}

/// The releases What's new opens on, and the ones behind "Earlier versions".
struct ReleaseNews: Equatable {
    let fresh: [Changelog.Release]
    let earlier: [Changelog.Release]

    /// `installed` is this app's changelog, `coming` the update feed's. The
    /// update on its way leads, with the versions it skips; then what came
    /// after `since`, the version before this one; then the running version.
    init(installed: [Changelog.Release], coming: [Changelog.Release] = [], current: String, since: String?) {
        // A build the changelog doesn't know starts at the newest.
        let published = installed.firstIndex { $0.version == current }.map { Array(installed[$0...]) } ?? installed
        let newer = coming.filter { Changelog.compare($0.version, current) > 0 }
        let latest = since.map { Changelog.releases(published, since: $0, current: current) } ?? []
        let fresh = !newer.isEmpty ? newer : !latest.isEmpty ? latest : Array(published.prefix(1))
        self.fresh = fresh
        earlier = published.filter { release in !fresh.contains { $0.version == release.version } }
    }
}

extension ReleaseTour.Rest {
    /// The changes of `release`, but for those in `told`, which have a page.
    init(_ release: Changelog.Release, without told: Set<String> = []) {
        version = release.version
        date = release.date
        let titles = Dictionary(release.highlights.map { ($0.detail, $0.title) }) { first, _ in first }
        groups = release.groups.compactMap { group in
            let lines = group.items.filter { !told.contains($0) }.map { Line(title: titles[$0], text: $0) }
            return lines.isEmpty ? nil : ReleaseTour.Rest.Group(kind: group.kind, lines: lines)
        }
    }

    /// "Everything else" may span versions: "0.2.46 to 0.2.48", or one with its day.
    static func span(_ rest: [Self]) -> String {
        guard let newest = rest.first, let oldest = rest.last else { return "" }
        return newest.version == oldest.version ? caption(newest.version, newest.date) : "Kore \(oldest.version) to \(newest.version)"
    }

    /// "Kore 0.2.48 · Dec 23".
    static func caption(_ version: String, _ date: String?) -> String {
        ["Kore \(version)", date.flatMap(Changelog.day)].compactMap { $0 }.joined(separator: " · ")
    }
}
