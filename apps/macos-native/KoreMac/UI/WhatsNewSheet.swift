import SwiftUI

/// What's new (Captoo's, Mario 2026-12-18): one release at a time, centred.
/// Its picture on the accent gradient, "Kore Native X" with its date and
/// headline, three or four items with an icon, then Restart to update while
/// that version waits (Got it otherwise), and the way to the previous and
/// next versions and every release on GitHub.
struct WhatsNewSheet: View {
    @Environment(\.koreDismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(MacSession.self) private var session
    @State private var stories: [ReleaseStory] = []
    @State private var index = 0
    private let updates = Updates.shared

    var body: some View {
        VStack(spacing: 0) {
            if stories.indices.contains(index) {
                // A short window gets a shorter picture and the items' titles
                // only, so the sheet always fits.
                ViewThatFits(in: .vertical) {
                    page(stories[index], hero: 250, details: true)
                    page(stories[index], hero: 150, details: true)
                    page(stories[index], hero: 110, details: false)
                }
                .id(stories[index].version)
                .transition(.opacity)
            } else {
                EmptyState(icon: "Sparkles", title: "No release notes yet", detail: "Changes show up here with the next version of Kore.")
                    .frame(height: 320)
                footer
            }
        }
        .padding(EdgeInsets(top: 12, leading: 12, bottom: 14, trailing: 12))
        .frame(width: 520)
        .background(MacTokens.surface)
        .onAppear(perform: load)
    }

    /// The installed version and those before it, with the one waiting for
    /// a restart on top; it opens on the waiting one, else the installed one.
    private func load() {
        let installed = ReleaseStory.bundled
        let current = WhatsNew.version
        var list = installed.firstIndex { $0.version == current }.map { Array(installed[$0...]) } ?? installed
        if let coming = updates.story, updates.pendingVersion == coming.version,
           Changelog.compare(coming.version, current) > 0 {
            list.insert(coming, at: 0)
        }
        stories = list
        index = 0
        // Opened once after the restart, the sidebar card has done its job.
        if session.justUpdated { UpdateCard.dismiss(current) }
    }

    private func page(_ story: ReleaseStory, hero: CGFloat, details: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ReleaseHero(story: story, inset: hero / 9, corner: 16)
                .frame(height: hero)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                    Text("Kore Native \(story.version)")
                        .font(MacTokens.font(MacTokens.textXl, .semibold))
                        .monospacedDigit()
                        .foregroundStyle(MacTokens.text)
                    if let day = story.date.flatMap(Changelog.day) {
                        Text(day).font(MacTokens.font(MacTokens.textSm)).monospacedDigit().foregroundStyle(MacTokens.textMuted)
                    }
                }
                if !story.headline.isEmpty {
                    Text(story.headline)
                        .font(MacTokens.font(MacTokens.textBase))
                        .foregroundStyle(MacTokens.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, MacTokens.space4)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(story.items, id: \.self) { item($0, details: details) }
            }
            .padding(.horizontal, 10)
            .padding(.top, MacTokens.space4)
            actions(story)
            footer
        }
    }

    private func item(_ item: ReleaseStory.Item, details: Bool) -> some View {
        let detail = details ? item.detail : ""
        return HStack(alignment: .top, spacing: 14) {
            KoreIcon(name: item.icon, size: 18)
                .foregroundStyle(MacTokens.textSecondary)
                .frame(width: 36, height: 36)
                .background(Circle().fill(MacTokens.surfaceHover))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(MacTokens.font(MacTokens.textBase, .medium))
                    .foregroundStyle(MacTokens.text)
                if !detail.isEmpty {
                    Text(detail)
                        .font(MacTokens.font(MacTokens.textSm))
                        .foregroundStyle(MacTokens.textSecondary)
                        .lineSpacing(3)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, detail.isEmpty ? 8 : 1)
        }
    }

    @ViewBuilder
    private func actions(_ story: ReleaseStory) -> some View {
        let waiting = updates.pendingVersion == story.version
        let ready = updates.isReady(story.version)
        VStack(spacing: 10) {
            Button(waiting ? (ready ? "Restart to update" : "Downloading…") : "Got it") {
                if waiting { updates.restart() } else { dismiss() }
            }
            .buttonStyle(WideAccentPill())
            .disabled(waiting && !ready)
            .keyboardShortcut(.defaultAction)
            if waiting {
                Button("Later: it installs when you quit") { dismiss() }
                    .buttonStyle(.korePlain)
                    .font(MacTokens.font(MacTokens.textSm))
                    .foregroundStyle(MacTokens.textSecondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 18)
    }

    /// Previous (older) on the left, every release in the middle, next
    /// (newer) on the right.
    private var footer: some View {
        HStack {
            step(older: true)
            Spacer()
            Button { openURL(ReleaseStory.allReleases) } label: {
                HStack(spacing: 4) {
                    Text("All releases")
                    KoreIcon(name: "ExternalLink", size: 13)
                }
            }
            .buttonStyle(.korePlain)
            .foregroundStyle(MacTokens.textSecondary)
            Spacer()
            step(older: false)
        }
        .font(MacTokens.font(MacTokens.textSm))
        .padding(.horizontal, 14)
        .padding(.top, MacTokens.space3)
    }

    private func step(older: Bool) -> some View {
        let target = older ? index + 1 : index - 1
        let story = stories.indices.contains(target) ? stories[target] : nil
        return Button { withAnimation(MacTokens.snappy) { index = target } } label: {
            HStack(spacing: 4) {
                if older { KoreIcon(name: "ChevronLeft", size: 14) }
                Text(older ? (story?.version ?? "Earlier") : "Next")
                    .monospacedDigit()
                if !older { KoreIcon(name: "ChevronRight", size: 14) }
            }
            .frame(minWidth: 72, alignment: older ? .leading : .trailing)
        }
        .buttonStyle(.korePlain)
        .foregroundStyle(MacTokens.textSecondary)
        .opacity(story == nil ? 0.4 : 1)
        .disabled(story == nil)
        .keyboardShortcut(older ? .leftArrow : .rightArrow, modifiers: [])
        .help(story.map { "Kore Native \($0.version)" } ?? "")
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
