import SwiftUI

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
            PageScroll {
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
        .onAppear { withAnimation(.koreSnappy) { UnreadUpdate.shared.read() } }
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
                if let date = release.date.flatMap(Changelog.day) {
                    Text(date).font(.inter(13)).monospacedDigit().foregroundStyle(Color(token: Tokens.textMuted))
                }
            }
            ForEach(release.groups, id: \.kind) { group in
                VStack(alignment: .leading, spacing: Tokens.space2) {
                    HStack(spacing: 6) {
                        KoreIcon(name: group.kind.icon, size: 14)
                        Text(group.kind.title).font(.inter(13, .medium))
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
