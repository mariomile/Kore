import SwiftUI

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

    struct Release: Equatable, Identifiable, Sendable {
        /// `0.3.5`
        let version: String
        /// The release day as `YYYY-MM-DD`, or nil when the heading has none.
        let date: String?
        /// Non-empty groups only, ordered new, faster, fixed.
        let groups: [Group]
        var id: String { version }
    }

    private static let releaseHeading = try! NSRegularExpression(pattern: #"^## (?:\[(\d+\.\d+\.\d+)\]\([^)]*\)|(\d+\.\d+\.\d+))(?: \((\d{4}-\d{2}-\d{2})\))?\s*$"#)
    private static let groupHeading = try! NSRegularExpression(pattern: #"^### (.+?)\s*$"#)
    private static let item = try! NSRegularExpression(pattern: #"^[*-] (.+)$"#)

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
        var open: (version: String, date: String?, items: [Kind: [String]])?
        var group: Kind?

        func close() {
            guard let release = open else { return }
            let groups = Kind.allCases.compactMap { kind in release.items[kind].flatMap { $0.isEmpty ? nil : Group(kind: kind, items: $0) } }
            if !groups.isEmpty { releases.append(Release(version: release.version, date: release.date, groups: groups)) }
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
                    open = (version, date, [:])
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
                if !text.isEmpty { open?.items[group, default: []].append(text) }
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

    static var releases: [Changelog.Release] {
        guard let url = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return Changelog.parse(text)
    }

    /// The version this device last launched, so the next launch can tell it was updated.
    static let lastSeenKey = "kore.whatsNew.lastSeenVersion"

    struct Announcement: Equatable {
        let version: String
        /// The version before the update: releases after it open as "New in this update".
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
        let changes = Changelog.releases(releases(), since: lastSeen, current: current).flatMap { $0.groups.flatMap(\.items) }
        guard let first = changes.first else { return nil }
        return Announcement(version: current, since: lastSeen, headline: changes.count > 1 ? "\(first) · and \(changes.count - 1) more" : first)
    }
}

/// "What's new": one rounded card per release, newest first, its changes
/// grouped as New, Faster and Fixed. Opened from an update, the releases
/// since the previous version lead under their own heading and the rest wait
/// behind a button. Tauri's WhatsNewReleases, in a sheet.
struct WhatsNewView: View {
    /// The version before this update, when opened from its toast.
    var since: String? = nil
    var current: String = WhatsNew.version
    var releases: [Changelog.Release] = WhatsNew.releases
    @Environment(\.dismiss) private var dismiss
    /// How many releases before this update are listed; nil until the person asks for more.
    @State private var restLimit: Int?

    /// Releases shown before "Show earlier versions", and how many each press adds.
    static let page = 8

    var body: some View {
        NavigationStack {
            ScrollView {
                content
                    .padding(.horizontal, Tokens.screenMargin)
                    .padding(.top, Tokens.space2)
                    .padding(.bottom, Tokens.space6)
            }
            .navigationTitle("What's new")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", image: "Close") }
                        .accessibilityLabel("Close")
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(token: Tokens.surface))
        .accessibilityIdentifier("whats-new")
    }

    @ViewBuilder private var content: some View {
        // Start at the running version; a build the changelog doesn't know lists everything.
        let installedAt = releases.firstIndex { $0.version == current }
        let published = installedAt.map { Array(releases[$0...]) } ?? releases
        if published.isEmpty {
            EmptyState(title: "No release notes yet", icon: "Sparkles", message: "Changes show up here with the next version of Kore.")
                .padding(.top, Tokens.space6)
        } else {
            let fresh = since.map { Changelog.releases(published, since: $0, current: current) } ?? []
            let rest = Array(published.dropFirst(fresh.count))
            let limit = restLimit ?? (fresh.isEmpty ? Self.page : 0)
            let visible = Array(rest.prefix(limit))
            let hidden = rest.count - visible.count
            LazyVStack(alignment: .leading, spacing: Tokens.space3) {
                if !fresh.isEmpty {
                    label("New in this update")
                    ForEach(fresh) { card($0) }
                    if !visible.isEmpty { label("Earlier").padding(.top, Tokens.space4) }
                }
                ForEach(visible) { card($0) }
                if hidden > 0 {
                    Button {
                        restLimit = limit + Self.page * 2
                    } label: {
                        Text(visible.isEmpty ? "Show earlier versions" : "Show more")
                            .font(.inter(15, .medium))
                            .foregroundStyle(Color(token: Tokens.textSecondary))
                            .padding(.horizontal, Tokens.space4)
                            .frame(minHeight: 44)
                            .background(Capsule().fill(Color(token: Tokens.surfaceApp)))
                    }
                    .buttonStyle(PressScaleStyle())
                    .frame(maxWidth: .infinity)
                    .padding(.top, Tokens.space2)
                }
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.inter(14, .semibold)).foregroundStyle(Color(token: Tokens.text))
            .padding(.horizontal, Tokens.space1)
    }

    private func card(_ release: Changelog.Release) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space4) {
            HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
                Text(release.version).font(.inter(15, .semibold)).monospacedDigit().foregroundStyle(Color(token: Tokens.text))
                if release.version == current {
                    Text("Installed").font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
                }
                Spacer(minLength: 0)
                if let date = release.date.flatMap(Self.day) {
                    Text(date).font(.inter(13)).monospacedDigit().foregroundStyle(Color(token: Tokens.textMuted))
                }
            }
            ForEach(release.groups, id: \.kind) { group in
                VStack(alignment: .leading, spacing: Tokens.space2) {
                    HStack(spacing: 6) {
                        KoreIcon(name: Self.icon(group.kind), size: 14)
                        Text(Self.title(group.kind)).font(.inter(13, .medium))
                    }
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    ForEach(group.items, id: \.self) { item in
                        Text(item).font(.inter(15)).foregroundStyle(Color(token: Tokens.textSecondary))
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.horizontal, Tokens.space4)
        .padding(.vertical, Tokens.space4 - 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Tokens.radiusXl + 4, style: .continuous).fill(Color(token: Tokens.surfaceApp)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Kore \(release.version)")
    }

    static func title(_ kind: Changelog.Kind) -> String {
        switch kind { case .new: "New"; case .faster: "Faster"; case .fixed: "Fixed" }
    }

    static func icon(_ kind: Changelog.Kind) -> String {
        switch kind { case .new: "Sparkles"; case .faster: "Bolt"; case .fixed: "Check" }
    }

    /// `2026-12-11` as the person's short date ("Dec 11").
    static func day(_ iso: String) -> String? {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        let thisYear = Calendar.current.component(.year, from: .now) == parts[0]
        return thisYear ? date.formatted(.dateTime.month(.abbreviated).day()) : date.formatted(.dateTime.month(.abbreviated).day().year())
    }
}

extension WhatsNew {
    /// The sheet's item when opened from the update toast.
    struct Since: Identifiable {
        let version: String
        var id: String { version }
    }
}

/// "Kore updated to X", the headline change, and What's new: the glass
/// toast after an update (Tauri's update announcement), in place of a sheet
/// that opened on its own.
struct UpdateToast: View {
    let announcement: WhatsNew.Announcement
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tabBarClearance) private var tabBarClearance

    var body: some View {
        HStack(spacing: Tokens.space3) {
            KoreIcon(name: "Sparkles", size: 20).foregroundStyle(Color(token: Tokens.accent))
            VStack(alignment: .leading, spacing: 2) {
                Text("Kore updated to \(announcement.version)")
                    .font(.inter(14, .semibold))
                    .foregroundStyle(Color(token: Tokens.text))
                Text(announcement.headline)
                    .font(.inter(13))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            Button("What's new", action: open)
                .font(.inter(14, .semibold))
                .foregroundStyle(Color(token: Tokens.accent))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityIdentifier("update-toast-whats-new")
        }
        .padding(.leading, Tokens.space4)
        .padding(.trailing, Tokens.space3)
        .padding(.vertical, Tokens.space2)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: Tokens.radiusXl + 4))
        .padding(.horizontal, Tokens.space4)
        .padding(.bottom, Tokens.space3 + tabBarClearance)
        .transition(reduceMotion ? .opacity : .offset(y: Tokens.space6).combined(with: .opacity).combined(with: .scale(scale: 0.92, anchor: .bottom)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("update-toast")
    }
}
