import SwiftUI

/// The update card at the foot of the sidebar (Captoo's, Mario 2026-12-18):
/// the release's picture, "Kore X" with the accent dot and its
/// headline. It shows once a downloaded version waits for a restart, and
/// after the restart until What's new has been opened. A click opens What's
/// new; the × on hover puts it away for that version.
struct UpdateCard: View {
    @Environment(MacSession.self) private var session
    @AppStorage(UpdateCard.dismissedKey) private var dismissed = ""
    @State private var hovering = false
    private let updates = Updates.shared
    private let unread = UnreadUpdate.shared

    static let dismissedKey = "kore.mac.updateCard.dismissed"

    /// Puts the card away for `version` (its ×).
    static func dismiss(_ version: String) { UserDefaults.standard.set(version, forKey: dismissedKey) }

    /// The release the card speaks for: the one waiting for a restart, else
    /// the one just installed.
    private var story: ReleaseStory? {
        if let coming = updates.story, updates.isReady(coming.version) {
            return coming.version == dismissed ? nil : coming
        }
        guard unread.since != nil, WhatsNew.version != dismissed else { return nil }
        return ReleaseStory.installed
    }

    var body: some View {
        if let story {
            Button { session.showsWhatsNew = true } label: {
                VStack(alignment: .leading, spacing: 0) {
                    ReleaseHero(story: story, inset: 14, corner: 11)
                        .frame(height: 104)
                    HStack(spacing: 6) {
                        Circle().fill(MacTokens.accent).frame(width: 6, height: 6)
                        Text("Kore \(story.version)")
                            .font(MacTokens.font(MacTokens.textSm, .semibold))
                            .monospacedDigit()
                            .foregroundStyle(MacTokens.text)
                    }
                    .padding(.top, 9)
                    .padding(.horizontal, 6)
                    Text(story.headline)
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                        .padding(.horizontal, 6)
                }
                .padding(EdgeInsets(top: 6, leading: 6, bottom: 10, trailing: 6))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: MacTokens.radius2xl, style: .continuous).fill(MacTokens.surface)
                    .shadow(color: .black.opacity(0.06), radius: 9, y: 4)
                    .shadow(color: .black.opacity(0.06), radius: 1, y: 1))
                .contentShape(RoundedRectangle(cornerRadius: MacTokens.radius2xl, style: .continuous))
            }
            .buttonStyle(KorePress())
            .overlay(alignment: .topTrailing) {
                if hovering {
                    Button { withAnimation(MacTokens.snappy) { Self.dismiss(story.version) } } label: {
                        KoreIcon(name: "Close", size: 12)
                            .foregroundStyle(MacTokens.onScrim)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(.black.opacity(0.35)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.korePlain)
                    .iconHelp("Hide until the next version")
                    .padding(12)
                    .transition(.opacity)
                }
            }
            .onHover { over in withAnimation(MacTokens.snappy) { hovering = over } }
            .help(updates.isReady(story.version) ? "Kore \(story.version) is ready: see what's new" : "What's new in Kore \(story.version)")
            .accessibilityLabel(updates.isReady(story.version) ? "Kore \(story.version) is ready to install. \(story.headline)" : "What's new in Kore \(story.version). \(story.headline)")
            .transition(.scale(scale: 0.96, anchor: .bottom).combined(with: .opacity))
        }
    }
}

/// A release's picture on the accent gradient, tucked into the bottom-right
/// corner with its top-left rounded. A release without one of its own shows
/// its first highlight's, else the gradient carries the app's icon.
struct ReleaseHero: View {
    let story: ReleaseStory
    /// The gap the picture leaves at the top and left.
    let inset: CGFloat
    let corner: CGFloat

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottomTrailing) {
                LinearGradient(colors: [MacTokens.accent.mix(with: .white, by: 0.3), MacTokens.accentFill],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if let image = story.bundledHero {
                    shot(Image(nsImage: image), in: geo.size)
                } else if let url = story.heroURL {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image { shot(image, in: geo.size) } else { mark }
                    }
                } else if let page = story.highlight {
                    ReleasePicture(picture: page.picture, icon: page.highlight.icon)
                } else {
                    mark
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .accessibilityHidden(true)
    }

    private func shot(_ image: Image, in size: CGSize) -> some View {
        image.resizable()
            .scaledToFill()
            .frame(width: size.width - inset * 2.4, height: size.height - inset, alignment: .topLeading)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: corner * 0.6, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: inset * 0.6, y: inset * 0.25)
    }

    private var mark: some View {
        Image(nsImage: NSApp.applicationIconImage).resizable().scaledToFit()
            .frame(width: 56, height: 56)
            .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
