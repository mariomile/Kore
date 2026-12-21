import SwiftUI

/// Tauri's "Unlinked mentions (N)" under the backlinks
/// (unlinked-mentions-panel.tsx): notes whose prose names this note's title
/// without linking it. Each row is the source's title over the line, the
/// words themselves on the accent wash, and a Link pill on hover that turns
/// them into a `[[wiki link]]`; the reindex then moves the row up into the
/// backlinks. Nothing shows when there are none.
struct UnlinkedMentionsPanel: View {
    let mentions: [UnlinkedMention]
    @Environment(VaultStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var open = true
    @State private var linking: Set<String> = []
    @State private var failed: Set<String> = []
    /// Linked here: hidden at once, before the reindex moves them to the backlinks.
    @State private var done: Set<String> = []
    private var shown: [UnlinkedMention] { mentions.filter { !done.contains($0.id) } }

    var body: some View {
        if shown.isEmpty {
            Color.clear.frame(height: 1)
        } else {
            VStack(alignment: .leading, spacing: MacTokens.space3) {
                Button { open.toggle() } label: {
                    HStack(spacing: MacTokens.space2) {
                        KoreIcon(name: "ChevronDown", size: 12)
                            .rotationEffect(.degrees(open ? 0 : -90))
                            .animation(reduceMotion ? nil : MacTokens.snappy, value: open)
                        Text(shown.count == 1 ? "Unlinked mention (1)" : "Unlinked mentions (\(shown.count))")
                            .font(MacTokens.font(MacTokens.textSm))
                    }
                    .foregroundStyle(MacTokens.textMuted)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.korePlain)
                .accessibilityIdentifier("unlinked.header")
                if open {
                    VStack(alignment: .leading, spacing: MacTokens.space1) {
                        ForEach(shown) { mention in
                            MentionRow(mention: mention, linking: linking.contains(mention.id), failed: failed.contains(mention.id)) {
                                Task { await link(mention) }
                            }
                        }
                    }
                }
            }
            .padding(.top, MacTokens.space8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Unlinked mentions")
        }
    }

    /// Writes the link on a fresh read of the source, off the main thread;
    /// open editors and Kore Cloud hear about the change like any write.
    private func link(_ mention: UnlinkedMention) async {
        failed.remove(mention.id)
        linking.insert(mention.id)
        defer { linking.remove(mention.id) }
        let vault = store.vault
        let wrote = await Task.detached(priority: .userInitiated) { (try? vault.linkMention(mention)) == true }.value
        guard wrote else { failed.insert(mention.id); return }
        withAnimation(reduceMotion ? nil : MacTokens.snappy) { _ = done.insert(mention.id) }
        store.noteChangedOnDisk(mention.note.path)
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: mention.note.path)
    }
}

/// One mention: the source's title (opens it), the line, and Link on hover.
private struct MentionRow: View {
    let mention: UnlinkedMention
    let linking: Bool
    let failed: Bool
    let link: () -> Void
    @Environment(MacSession.self) private var session
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: MacTokens.space2) {
                Button(mention.note.displayTitle) { session.open(.note(mention.note.path)) }
                    .buttonStyle(.korePlain)
                    .font(MacTokens.font(MacTokens.textSm, .medium))
                    .foregroundStyle(MacTokens.text)
                    .lineLimit(1)
                Spacer(minLength: MacTokens.space2)
                Button(action: link) {
                    HStack(spacing: MacTokens.space1) {
                        KoreIcon(name: "Link", size: 12)
                        Text(linking ? "Linking…" : "Link").font(MacTokens.font(MacTokens.text2xs, .medium))
                    }
                    .foregroundStyle(MacTokens.accentSoftText)
                    .padding(.horizontal, MacTokens.space2)
                    .frame(height: 22)
                    .background(Capsule().fill(MacTokens.accentSoft))
                    .contentShape(Capsule())
                }
                .buttonStyle(.korePlain)
                .disabled(linking)
                .opacity(hovering || linking ? 1 : 0)
                .accessibilityIdentifier("unlinked.link")
                .iconHelp("Link this mention")
            }
            Text(snippet)
                .font(MacTokens.font(MacTokens.textXs))
                .foregroundStyle(MacTokens.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
            if failed {
                Text("Couldn’t link this mention. Try again.")
                    .font(MacTokens.font(MacTokens.text2xs))
                    .foregroundStyle(MacTokens.destructive)
            }
        }
        .padding(.horizontal, MacTokens.space2)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd).fill(hovering ? MacTokens.surfaceHover : .clear))
        .padding(.leading, MacTokens.space3)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        // The pill shows on hover only; VoiceOver reaches Link from the row.
        .accessibilityAction(named: "Link this mention", link)
        .accessibilityIdentifier("unlinked.row")
    }

    /// The line with the mention on the accent wash.
    private var snippet: AttributedString {
        let raw = mention.snippet as NSString
        let match = mention.match
        guard match.lowerBound >= 0, match.upperBound <= raw.length, !match.isEmpty else { return AttributedString(mention.snippet) }
        var out = AttributedString(raw.substring(to: match.lowerBound))
        var words = AttributedString(raw.substring(with: NSRange(location: match.lowerBound, length: match.count)))
        words.foregroundColor = MacTokens.accentSoftText
        words.backgroundColor = MacTokens.accentSoft
        out += words
        out += AttributedString(raw.substring(from: match.upperBound))
        return out
    }
}
