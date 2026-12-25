import SwiftUI

/// What's new: a page for each new thing with its picture, then one with
/// every other change (`ReleaseTour`). It opens on the version waiting for a
/// restart and the ones it skips, else on what the last update brought.
/// Restart to update is on every page, and the versions before are a menu,
/// read as text.
struct WhatsNewSheet: View {
    @Environment(\.koreDismiss) private var dismiss
    @State private var news = ReleaseNews(installed: [], current: "", since: nil)
    @State private var tour = ReleaseTour([])
    /// The page in front.
    @State private var shown: String?
    /// The earlier version being read; nil on the news.
    @State private var reading: String?
    @State private var keys: Any?
    private let updates = Updates.shared

    /// The version on its way, when the news is about it.
    private var waiting: String? {
        news.fresh.first?.version == updates.pendingVersion ? updates.pendingVersion : nil
    }

    var body: some View {
        VStack(spacing: 0) {
            if tour.stops.isEmpty {
                EmptyState(icon: "Sparkles", title: "No release notes yet", detail: "Changes show up here with the next version of Kore.")
                    .frame(height: 320)
            } else {
                ReleasePages(stops: tour.stops, shown: $shown)
                    .id(reading)
                    .transition(.opacity)
                if tour.stops.count > 1 { ReleasePageBar(stops: tour.stops, shown: $shown) }
            }
            action
            WhatsNewFooter(news: news, reading: reading, waiting: waiting != nil) { version in
                withAnimation(MacTokens.snappy) { show(version) }
            }
        }
        .padding(EdgeInsets(top: 12, leading: 12, bottom: 10, trailing: 12))
        .panelWidth(520)
        .background(MacTokens.surface)
        .onAppear {
            let current = WhatsNew.version
            let coming = updates.coming.first?.version == updates.pendingVersion ? updates.coming : []
            news = ReleaseNews(installed: WhatsNew.releases, coming: coming, current: current, since: UnreadUpdate.shared.since)
            show(nil)
            // The sidebar's card has done its job.
            withAnimation(MacTokens.snappy) { UnreadUpdate.shared.read() }
            listen()
        }
        .onDisappear {
            if let keys { NSEvent.removeMonitor(keys) }
            keys = nil
        }
    }

    /// ⌥← and ⌥→ walk the versions. As a shortcut on a hidden
    /// button they did nothing on macOS 27, so the sheet takes the keys itself.
    private func listen() {
        guard keys == nil else { return }
        let home = NSApp.keyWindow
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak home] event in
            guard let step = VersionKeys.step(event), let home, event.window === home else { return event }
            let versions = [nil] + news.earlier.map { Optional($0.version) }
            let next = (versions.firstIndex(of: reading) ?? 0) + step
            if versions.indices.contains(next) { withAnimation(MacTokens.snappy) { show(versions[next]) } }
            return nil
        }
    }

    /// Shows an earlier version, or the news.
    private func show(_ version: String?) {
        let earlier = news.earlier.first { $0.version == version }
        reading = earlier?.version
        tour = earlier.map { ReleaseTour(reading: $0) } ?? ReleaseTour(news.fresh)
        shown = tour.stops.first?.id
    }

    private var action: some View {
        let action = WhatsNewAction(waiting: waiting != nil, ready: waiting.map { updates.isReady($0) } ?? false)
        return Button(action.rawValue) {
            if action == .restart { updates.restart() } else { dismiss() }
        }
        .buttonStyle(WideAccentPill())
        .disabled(action == .wait)
        .keyboardShortcut(.defaultAction)
        .padding(.horizontal, 10)
        .padding(.top, tour.stops.count > 1 ? MacTokens.space3 : 18)
    }
}

/// What the sheet's button does, in its words.
enum WhatsNewAction: String {
    case restart = "Restart to update", wait = "Downloading…", close = "Got it"

    /// `waiting`: the news is about a version on its way; `ready`: it is downloaded.
    init(waiting: Bool, ready: Bool) {
        self = !waiting ? .close : ready ? .restart : .wait
    }
}

/// Later while an update waits, and the versions before it (⌥← and ⌥→ walk them).
private struct WhatsNewFooter: View {
    let news: ReleaseNews
    let reading: String?
    let waiting: Bool
    let read: (String?) -> Void
    @Environment(\.koreDismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    /// Versions the menu lists; the rest are on GitHub.
    private static let listed = 12

    var body: some View {
        HStack(spacing: 0) {
            if waiting {
                Button("Later: it installs when you quit") { dismiss() }
                    .buttonStyle(.korePlain)
                Spacer(minLength: MacTokens.space3)
            }
            Menu {
                if reading != nil, let newest = news.fresh.first {
                    Button("Back to \(newest.version)") { read(nil) }
                    Divider()
                }
                ForEach(news.earlier.prefix(Self.listed)) { release in
                    Button(ReleaseTour.Rest.caption(release.version, release.date)) { read(release.version) }
                        .disabled(release.version == reading)
                }
                Divider()
                Button("All releases on GitHub") { openURL(ReleaseStory.allReleases) }
            } label: {
                HStack(spacing: 5) {
                    Text("Earlier versions")
                    KoreIcon(name: "ChevronDown", size: 13)
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.korePlain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Earlier versions (⌥← and ⌥→)")
            .accessibilityIdentifier("whats-new.earlier")
        }
        .font(MacTokens.font(MacTokens.textXs))
        .foregroundStyle(MacTokens.textSecondary)
        .padding(.horizontal, 10)
        .padding(.top, MacTokens.space2)
        .frame(minHeight: 40)
    }
}

/// The keys that walk the versions: ⌥← is one older, ⌥→ one newer, and
/// before the first earlier one is the news.
enum VersionKeys {
    static func step(_ event: NSEvent) -> Int? {
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]) == .option else { return nil }
        switch event.keyCode {
        case 123: return 1
        case 124: return -1
        default: return nil
        }
    }
}

/// The sheet's one action: a full-width accent pill.
private struct WideAccentPill: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(MacTokens.font(MacTokens.textBase, .medium))
            .foregroundStyle(MacTokens.textOnAccent)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(Capsule().fill(MacTokens.accentFill))
            .opacity(enabled ? (configuration.isPressed ? 0.85 : 1) : 0.5)
            .contentShape(Capsule())
    }
}
