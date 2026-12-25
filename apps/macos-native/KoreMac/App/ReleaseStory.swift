import AppKit

/// A release as the sidebar's update card tells it: a headline and a picture.
///
/// It reads the same CHANGELOG.md as `Changelog`, which skips both extras:
/// - `> Headline` under the `## version` line;
/// - `![](url)`, the release's picture in the update feed (the DMG workflow
///   puts it there, for a version not yet installed).
struct ReleaseStory: Equatable {
    let version: String
    let headline: String
    let heroURL: URL?
    /// Its first highlight's, for a release without a picture of its own.
    let highlight: ReleaseTour.Page?

    private static let image = try! NSRegularExpression(pattern: #"^!\[\]\((https://[^)\s]+)\)\s*$"#)

    /// Every release in `markdown`, newest first, as the file lists them.
    static func parse(_ markdown: String) -> [ReleaseStory] {
        sections(markdown).compactMap(story)
    }

    private static func sections(_ markdown: String) -> [[String]] {
        var sections: [[String]] = []
        for line in markdown.components(separatedBy: "\n") {
            if line.hasPrefix("## ") { sections.append([line]) } else if !sections.isEmpty { sections[sections.count - 1].append(line) }
        }
        return sections
    }

    private static func story(_ lines: [String]) -> ReleaseStory? {
        guard let release = Changelog.parse(lines.joined(separator: "\n")).first else { return nil }
        let headline = lines.first { $0.hasPrefix("> ") }.map { Changelog.itemText(String($0.dropFirst(2))) }
        let hero = lines.lazy.compactMap { line -> URL? in
            let ns = line as NSString
            return image.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)).flatMap { URL(string: ns.substring(with: $0.range(at: 1))) }
        }.first
        let page: ReleaseTour.Page? = if case .page(let page) = ReleaseTour([release]).stops.first { page } else { nil }
        return ReleaseStory(version: release.version,
                            headline: headline ?? release.highlights.first?.title ?? release.groups.first?.items.first ?? "",
                            heroURL: hero, highlight: page)
    }

    /// The running version's story, from the changelog the app carries.
    static var installed: ReleaseStory? {
        guard let url = WhatsNew.home?.appending(path: "CHANGELOG.md"), let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return sections(text).first { $0[0].hasPrefix("## \(WhatsNew.version) ") }.flatMap(story)
    }

    /// The release picture the app carries (WhatsNew/<version>.jpg), if any.
    var bundledHero: NSImage? {
        WhatsNew.home.flatMap { NSImage(contentsOf: $0.appending(path: "WhatsNew/\(version).jpg")) }
    }

    /// Every Kore for Mac release on GitHub.
    static let allReleases = URL(string: "https://github.com/mariomile/Kore/releases?q=native-mac&expanded=true")!
}
