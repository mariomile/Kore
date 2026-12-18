import SwiftUI

/// "What's new" on Mac (whats-new-dialog.tsx): the bundled CHANGELOG.md as
/// one rounded card per release, newest first, its changes grouped as New,
/// Faster and Fixed, in a tall sheet. Parsing is the iPhone's Changelog.
struct WhatsNewSheet: View {
    @Environment(\.koreDismiss) private var dismiss
    @Environment(MacSession.self) private var session
    @State private var limit = 8
    private let current = WhatsNew.version
    private let releases = WhatsNew.releases

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("What’s new").font(MacTokens.font(MacTokens.textLg, .semibold)).foregroundStyle(MacTokens.text)
                Spacer()
                Button { dismiss() } label: {
                    KoreIcon(name: "Close", size: 16).foregroundStyle(MacTokens.textMuted)
                        .frame(width: 28, height: 28).background(Circle().fill(MacTokens.surfaceHover))
                }
                .buttonStyle(.korePlain)
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, MacTokens.space5)
            .padding(.top, MacTokens.space5)
            .padding(.bottom, MacTokens.space3)
            ScrollView {
                VStack(spacing: MacTokens.space3) {
                    let published = releases.firstIndex { $0.version == current }.map { Array(releases[$0...]) } ?? releases
                    if published.isEmpty {
                        EmptyState(icon: "Sparkles", title: "No release notes yet", detail: "Changes show up here with the next version of Kore.")
                            .padding(.top, MacTokens.space8)
                    }
                    // The version the sidebar button holds, read from its
                    // appcast notes, over the installed ones.
                    if let coming = Updates.shared.notes, Updates.shared.pendingVersion == coming.version,
                       Changelog.compare(coming.version, current) > 0 {
                        card(coming)
                    }
                    ForEach(published.prefix(limit)) { card($0) }
                    if published.count > limit {
                        Button("Show earlier versions") { limit += 16 }
                            .buttonStyle(.korePlain)
                            .font(MacTokens.font(MacTokens.textSm, .medium))
                            .foregroundStyle(MacTokens.textSecondary)
                            .padding(.horizontal, MacTokens.space4)
                            .frame(height: 36)
                            .background(Capsule().fill(MacTokens.surfaceApp))
                            .padding(.top, MacTokens.space2)
                    }
                }
                .padding(.horizontal, MacTokens.space5)
                .padding(.bottom, MacTokens.space5)
            }
        }
        .frame(width: 520, height: 620)
        .background(MacTokens.surface)
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(MacTokens.font(MacTokens.textXs, .medium))
            .foregroundStyle(MacTokens.accentSoftText)
            .padding(.horizontal, MacTokens.space2)
            .frame(height: 20)
            .background(Capsule().fill(MacTokens.accentSoft))
    }

    private func card(_ release: Changelog.Release) -> some View {
        VStack(alignment: .leading, spacing: MacTokens.space4) {
            HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                Text(release.version).font(MacTokens.font(MacTokens.textSm, .semibold)).monospacedDigit().foregroundStyle(MacTokens.text)
                if release.version == current, session.justUpdated {
                    badge("Just installed")
                } else if release.version == current {
                    Text("Installed").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                } else if Changelog.compare(release.version, current) > 0 {
                    badge(Updates.shared.phase == .ready(version: release.version) ? "Ready to install" : "Downloading")
                }
                Spacer(minLength: 0)
                if let date = release.date.flatMap(Changelog.day) {
                    Text(date).font(MacTokens.font(MacTokens.textXs)).monospacedDigit().foregroundStyle(MacTokens.textMuted)
                }
            }
            ForEach(release.groups, id: \.kind) { group in
                VStack(alignment: .leading, spacing: MacTokens.space2) {
                    HStack(spacing: 6) {
                        KoreIcon(name: group.kind.icon, size: 14)
                        Text(group.kind.title).font(MacTokens.font(MacTokens.textXs, .medium))
                    }
                    .foregroundStyle(MacTokens.textMuted)
                    ForEach(group.items, id: \.self) { item in
                        Text(item).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textSecondary)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(MacTokens.space4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: MacTokens.radius2xl, style: .continuous).fill(MacTokens.surfaceApp))
    }
}
