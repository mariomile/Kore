import SwiftUI

/// "What's new": a page for each new thing with its picture, then one with
/// every other change (`ReleaseTour`), turned by a swipe or Next. After an
/// update it covers every release since the last one read; the ones before
/// that are a page of their own, as text.
struct WhatsNewView: View {
    @State private var news = ReleaseNews(installed: [], current: "", since: nil)
    @State private var stops: [ReleaseTour.Stop] = []
    /// The page in front.
    @State private var shown: String?
    @State private var readsEarlier = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if stops.isEmpty {
                    EmptyState(title: "No release notes yet", icon: "Sparkles", message: "Changes show up here with the next version of Kore.")
                        .frame(maxHeight: .infinity)
                } else {
                    ReleasePages(stops: stops, shown: $shown)
                    if stops.count > 1 { ReleaseDots(stops: stops, shown: $shown) }
                    WhatsNewActions(stops: stops, shown: $shown, earlier: news.earlier.isEmpty ? nil : { readsEarlier = true }, close: dismiss)
                }
            }
            .modifier(WhatsNewBar(title: "What's new", close: dismiss))
            .navigationDestination(isPresented: $readsEarlier) {
                EarlierReleases(releases: news.earlier).modifier(WhatsNewBar(title: "Earlier versions", close: dismiss))
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(token: Tokens.surface))
        .accessibilityIdentifier("whats-new")
        .onAppear {
            news = ReleaseNews(installed: WhatsNew.releases, current: WhatsNew.version, since: UnreadUpdate.shared.since)
            stops = ReleaseTour(news.fresh).stops
            shown = stops.first?.id
        }
        // Not before: the row in Settings that opened this goes once it's read.
        .onDisappear { withAnimation(.koreSnappy) { UnreadUpdate.shared.read() } }
    }
}

/// The title and the × that closes the sheet, also from the page inside it.
private struct WhatsNewBar: ViewModifier {
    let title: String
    let close: DismissAction

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { close() } label: { Label("Close", image: "Close") }
                }
            }
    }
}

/// Next until the last page, then Got it; and the way to the versions before.
private struct WhatsNewActions: View {
    let stops: [ReleaseTour.Stop]
    @Binding var shown: String?
    /// Opens the earlier versions; nil when there are none.
    let earlier: (() -> Void)?
    let close: DismissAction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let next = (stops.firstIndex { $0.id == shown } ?? 0) + 1
        VStack(spacing: Tokens.space1) {
            Button {
                if stops.indices.contains(next) {
                    withAnimation(reduceMotion ? nil : .koreSnappy) { shown = stops[next].id }
                } else {
                    close()
                }
            } label: {
                Text(stops.indices.contains(next) ? "Next" : "Got it")
                    .font(.kore(.headline))
                    .foregroundStyle(Color(token: Tokens.textOnAccent))
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Capsule().fill(Color(token: Tokens.accentFill)))
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityIdentifier("whats-new-next")
            if let earlier {
                Button("Earlier versions", action: earlier)
                    .font(.kore(.control))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .frame(minHeight: KoreLayout.target)
            }
        }
        .padding(.horizontal, KoreLayout.margin)
        .padding(.top, Tokens.space2)
        .padding(.bottom, Tokens.space1)
    }
}

/// The versions before: a card each, newest first, as text.
private struct EarlierReleases: View {
    let releases: [Changelog.Release]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Tokens.space3) {
                ForEach(releases) { EarlierRelease(release: $0) }
            }
            .padding(.horizontal, KoreLayout.margin)
            .padding(.top, Tokens.space2)
            .padding(.bottom, Tokens.space6)
        }
    }
}

private struct EarlierRelease: View {
    let release: Changelog.Release

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space4) {
            HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
                Text(release.version).font(.kore(.row, .semibold)).foregroundStyle(Color(token: Tokens.text))
                Spacer(minLength: 0)
                if let day = release.date.flatMap(Changelog.day) {
                    Text(day).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textMuted))
                }
            }
            .monospacedDigit()
            ReleaseRestGroups(groups: ReleaseTour.Rest(release).groups)
        }
        .padding(Tokens.space4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surfaceApp)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Kore \(release.version)")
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
