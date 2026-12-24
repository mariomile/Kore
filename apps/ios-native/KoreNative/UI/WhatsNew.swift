import SwiftUI

/// "What's new": the version you have, its highlights with a title and one
/// line each, then a tap away what else it holds and the versions before it.
struct WhatsNewView: View {
    /// The version before this update, when opened from its toast.
    var since: String? = nil
    var current: String = WhatsNew.version
    var releases: [Changelog.Release] = WhatsNew.releases
    @Environment(\.dismiss) private var dismiss
    /// A page inside takes the sheet to its full height, and keeps it closable.
    @State private var inside = false

    /// From the running version on; a build the changelog doesn't know lists everything.
    private var published: ArraySlice<Changelog.Release> {
        releases[(releases.firstIndex { $0.version == current } ?? releases.startIndex)...]
    }

    var body: some View {
        KoreSheet(title: "What’s new", tall: inside) {
            if let latest = published.first {
                VStack(alignment: .leading, spacing: Tokens.space5) {
                    ReleaseNotes(release: latest, leads: true)
                        .padding(.horizontal, KoreLayout.cardContent)
                    more(than: latest)
                }
                .padding(.top, Tokens.space2)
            } else {
                EmptyState(title: "No release notes yet", icon: "Sparkles", message: "Changes show up here with the next version of Kore.")
                    .padding(.top, Tokens.space6)
            }
        }
        .accessibilityIdentifier("whats-new")
        .onAppear { withAnimation(.koreSnappy) { UnreadUpdate.shared.read() } }
    }

    @ViewBuilder private func more(than latest: Changelog.Release) -> some View {
        let folded = latest.folded, earlier = Array(published.dropFirst())
        if !folded.isEmpty || !earlier.isEmpty {
            KoreCard {
                if !folded.isEmpty {
                    let name = folded.allSatisfy { $0.kind == .fixed } ? "Fixed in this version" : "Also in this version"
                    KoreLinkRow(row: KoreRow(title: name, accessory: .valueChevron("\(folded.reduce(0) { $0 + $1.items.count })"))) {
                        KorePage { ReleaseGroups(groups: folded, headed: folded.count > 1).padding(.horizontal, KoreLayout.cardContent) }
                            .koreCollectionTitle(name)
                            .modifier(InnerPage(inside: $inside, close: { dismiss() }))
                    }
                    .accessibilityIdentifier("whats-new-rest")
                }
                if !earlier.isEmpty {
                    KoreLinkRow(row: KoreRow(title: "Earlier versions", accessory: .chevron)) {
                        EarlierReleases(releases: earlier, fresh: since.map { Changelog.releases(earlier, since: $0, current: current).count } ?? 0)
                            .modifier(InnerPage(inside: $inside, close: { dismiss() }))
                    }
                    .accessibilityIdentifier("whats-new-earlier")
                }
            }
        }
    }
}

/// A page of the sheet: the same Close as the first one.
private struct InnerPage: ViewModifier {
    @Binding var inside: Bool
    let close: () -> Void

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button(action: close) { Label("Close", image: "Close") } }
            }
            .onAppear { inside = true }
            .onDisappear { inside = false }
    }
}

private extension Changelog.Release {
    /// What waits behind a row: with no highlights to lead, everything shows at once.
    var folded: [Changelog.Group] { highlights.isEmpty ? [] : rest }
}

/// The versions before the one you have; those the same update brought lead.
private struct EarlierReleases: View {
    let releases: [Changelog.Release]
    let fresh: Int

    var body: some View {
        KorePage {
            LazyVStack(alignment: .leading, spacing: Tokens.space6) {
                if fresh > 0 { SectionLabel(text: "New in this update") }
                ForEach(releases.prefix(fresh)) { ReleaseNotes(release: $0) }
                if fresh > 0, fresh < releases.count { SectionLabel(text: "Earlier") }
                ForEach(releases.dropFirst(fresh)) { ReleaseNotes(release: $0) }
            }
            .padding(.horizontal, KoreLayout.cardContent)
        }
        .koreCollectionTitle("Earlier versions")
    }
}

/// One version: its number and day, its highlights, then its other changes.
private struct ReleaseNotes: View {
    let release: Changelog.Release
    /// The version the page is about: larger, with what `folded` holds left to its row.
    var leads = false

    private var groups: [Changelog.Group] {
        leads && !release.folded.isEmpty ? [] : release.rest
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space4) {
            VStack(alignment: .leading, spacing: Tokens.space1) {
                Text("Kore \(release.version)")
                    .font(.kore(leads ? .title : .headline))
                    .foregroundStyle(Color(token: Tokens.text))
                    .accessibilityAddTraits(.isHeader)
                if let date = release.date.flatMap(Changelog.day) {
                    Text(date).font(.kore(leads ? .row : .secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                }
            }
            ForEach(release.highlights, id: \.self) { highlight in
                HStack(alignment: .top, spacing: Tokens.space3) {
                    KoreIcon(name: highlight.icon, size: 20)
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .frame(width: Self.icon, height: Self.icon)
                        .background(Circle().fill(Color(token: Tokens.surfaceHover)))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(highlight.title).font(.kore(.row, .medium)).foregroundStyle(Color(token: Tokens.text))
                        Text(highlight.detail).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            if !groups.isEmpty { ReleaseGroups(groups: groups) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static let icon = KoreLayout.target - Tokens.space1
}

/// Changes as plain lines under New, Faster and Fixed.
private struct ReleaseGroups: View {
    let groups: [Changelog.Group]
    /// Off where the page is already named after its one group.
    var headed = true

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space5) {
            ForEach(groups, id: \.kind) { group in
                VStack(alignment: .leading, spacing: Tokens.space3) {
                    if headed {
                        HStack(spacing: Tokens.space2) {
                            KoreIcon(name: group.kind.icon, size: 16)
                            Text(group.kind.title).font(.kore(.secondary, .medium))
                        }
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(group.items, id: \.self) { item in
                        Text(item).font(.kore(.control)).foregroundStyle(Color(token: Tokens.text))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

/// An update whose notes aren't read yet. Its toast goes after a few
/// seconds; until What's new is opened, a dot on the Settings button and the
/// first row of Settings keep it, where it waits without covering the page
/// (Rex's dot on the place that has news).
@MainActor @Observable
final class UnreadUpdate {
    static let shared = UnreadUpdate()
    static let key = "kore.whatsNew.unreadSince"

    /// The version before the update, so its notes open on what is new.
    private(set) var since: String?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        since = defaults.string(forKey: Self.key)
    }

    /// An update was announced: keep it until its notes are opened. A second
    /// update before that keeps the older version, so nothing is skipped.
    func mark(since version: String) {
        guard since == nil else { return }
        since = version
        defaults.set(version, forKey: Self.key)
    }

    /// What's new was opened, from anywhere.
    func read() {
        guard since != nil else { return }
        since = nil
        defaults.removeObject(forKey: Self.key)
    }
}

/// The accent dot on a button with something waiting behind it.
struct UnreadDot: View {
    var body: some View {
        Circle()
            .fill(Color(token: Tokens.accent))
            .frame(width: 8, height: 8)
            .decoration(Circle().stroke(Color(token: Tokens.surfaceApp), lineWidth: 2))
            .transition(.scale.combined(with: .opacity))
            .accessibilityHidden(true)
    }
}
