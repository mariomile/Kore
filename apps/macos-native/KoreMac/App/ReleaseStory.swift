import AppKit

/// A release as the update card and What's new tell it (Captoo's update
/// card, Mario 2026-12-18): a headline, three or four items with an icon,
/// a title and one line, and a picture of the release.
///
/// It reads the same CHANGELOG.md the shared `Changelog` parser reads, with
/// two optional extras that parser already skips:
/// - `> Headline` under the `## version` line;
/// - `- **[Icon] Title:** one line` items (the shared parser keeps the line).
/// Older sections without them still read: the items' own text becomes the
/// title, the first item the headline, the group's icon the icon.
struct ReleaseStory: Identifiable, Equatable {
    struct Item: Equatable, Hashable {
        let icon: String
        let title: String
        let detail: String
    }

    let version: String
    let date: String?
    let headline: String
    let items: [Item]
    /// The release picture the DMG workflow uploads, for a version not yet
    /// installed (the appcast's section ends with `![](url)`).
    let heroURL: URL?

    var id: String { version }

    static let maxItems = 4

    private static let titled = try! NSRegularExpression(pattern: #"^[*-] \*\*(?:\[([A-Za-z0-9]+)\]\s*)?([^*]+?):\*\*\s*(.+)$"#)
    private static let image = try! NSRegularExpression(pattern: #"^!\[[^\]]*\]\((https://[^)\s]+)\)\s*$"#)

    /// Every release in `markdown`, newest first, as the file lists them.
    static func parse(_ markdown: String) -> [ReleaseStory] {
        var sections: [[String]] = []
        for line in markdown.components(separatedBy: "\n") {
            if line.hasPrefix("## ") { sections.append([line]) } else if !sections.isEmpty { sections[sections.count - 1].append(line) }
        }
        return sections.compactMap(story)
    }

    private static func story(_ lines: [String]) -> ReleaseStory? {
        guard let release = Changelog.parse(lines.joined(separator: "\n")).first else { return nil }
        var headline: String?
        var hero: URL?
        var kind: Changelog.Kind?
        var titledItems: [Item] = []
        var plainItems: [Item] = []
        for line in lines.dropFirst() {
            let ns = line as NSString
            let full = NSRange(location: 0, length: ns.length)
            if line.hasPrefix("> "), headline == nil {
                headline = Changelog.itemText(String(line.dropFirst(2)))
            } else if line.hasPrefix("### ") {
                kind = Changelog.Kind.allCases.first { line.dropFirst(4).trimmingCharacters(in: .whitespaces) == $0.title }
            } else if let m = image.firstMatch(in: line, range: full) {
                hero = URL(string: ns.substring(with: m.range(at: 1)))
            } else if let m = titled.firstMatch(in: line, range: full) {
                let icon = m.range(at: 1).location != NSNotFound ? ns.substring(with: m.range(at: 1)) : (kind ?? .new).icon
                titledItems.append(Item(icon: icon, title: ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces),
                                        detail: Changelog.itemText(ns.substring(with: m.range(at: 3)))))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                plainItems.append(Item(icon: (kind ?? .new).icon, title: Changelog.itemText(String(line.dropFirst(2))), detail: ""))
            }
        }
        let items = Array((titledItems.isEmpty ? plainItems : titledItems).prefix(maxItems))
        return ReleaseStory(version: release.version, date: release.date,
                            headline: headline ?? items.first?.title ?? "",
                            items: items, heroURL: hero)
    }

    /// The installed app's releases, from its bundled CHANGELOG.md.
    static var bundled: [ReleaseStory] {
        guard let url = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return parse(text)
    }

    /// The release picture the app carries (WhatsNew/<version>.jpg), if any.
    var bundledHero: NSImage? {
        Bundle.main.url(forResource: version, withExtension: "jpg", subdirectory: "WhatsNew").flatMap(NSImage.init(contentsOf:))
    }

    /// Every Kore Native for Mac release (getkore.xyz forwards to where they live).
    static let allReleases = URL(string: "https://getkore.xyz/native-mac/releases")!
}
