import SwiftUI

/// Find's bar in the top right corner of the page it is on, nothing on others.
struct NoteFindCorner: View {
    @Environment(MacSession.self) private var session
    @Environment(\.pageVisibility) private var visibility

    var body: some View {
        if let find = session.noteFind, find.session?.page === visibility {
            NoteFindBar(find: find)
                .frame(height: MacTokens.titleBar)
                .padding(.horizontal, PaneCorner.inset)
        }
    }
}

/// Find's bar over the open note's top right corner (note-find-bar.tsx):
/// Return and ⇧Return step through the matches, as its arrows and ⌘G do.
struct NoteFindBar: View {
    let find: NoteFind
    @Environment(MacSession.self) private var session

    private var total: Int { find.matches.ranges.count }
    private var position: Int { find.active.map { $0 + 1 } ?? 0 }

    var body: some View {
        HStack(spacing: MacTokens.space1) {
            KoreIcon(name: "Search", size: 16).foregroundStyle(MacTokens.textMuted)
            KeyField(text: Binding(get: { find.words }, set: { find.search($0) }), placeholder: "Find in note…",
                     size: MacTokens.textXs, weight: .regular, accessibilityLabel: "Find in note",
                     submit: { find.step(forward: true) }, submitBack: { find.step(forward: false) },
                     cancel: { find.close(returnKeys: true) }, id: "find.field", focusRequest: find.focusRequest)
                .frame(minWidth: 60, idealWidth: 160, maxWidth: 160)
            if !find.words.isEmpty {
                Text("\(position)/\(total)")
                    .font(MacTokens.meta)
                    .monospacedDigit()
                    .foregroundStyle(MacTokens.textMuted)
                    .fixedSize()
                    .accessibilityLabel(total == 0 ? "No matches" : "Match \(position) of \(total)")
                    .accessibilityIdentifier("find.count")
            }
            HStack(spacing: 0) {
                StripButton(icon: "ChevronUp", size: 14, muted: true, help: "Previous match  ⇧⌘G") { find.step(forward: false) }
                    .disabled(total == 0)
                StripButton(icon: "ChevronDown", size: 14, muted: true, help: "Next match  ⌘G") { find.step(forward: true) }
                    .disabled(total == 0)
                StripButton(icon: "Replace", size: 14, muted: true, help: "Replace in vault…") {
                    let words = find.words
                    find.close(returnKeys: true)
                    session.replacing = VaultReplaceRequest(seed: words)
                }
                .disabled(find.words.isEmpty)
                StripButton(icon: "Close", size: 14, muted: true, help: "Close find  Esc") { find.close(returnKeys: true) }
            }
        }
        .padding(.leading, MacTokens.space2)
        .padding(.trailing, MacTokens.space1)
        .frame(height: 36)
        .background {
            RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous)
                .fill(MacTokens.surface)
                .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
        }
        .overlay {
            RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous)
                .strokeBorder(MacTokens.borderStrong)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("find.bar")
    }
}
