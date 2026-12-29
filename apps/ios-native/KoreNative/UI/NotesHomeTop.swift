import SwiftUI

/// The first line of Notes: Settings, the field that searches everything,
/// and a new note.
struct NotesHomeTop: View {
    let settings: () -> Void
    let newNote: () -> Void
    /// An update whose notes aren't read: a dot on Settings.
    @State private var unread = UnreadUpdate.shared
    @Environment(\.openSearch) private var openSearch

    var body: some View {
        HStack(spacing: Tokens.space2) {
            KoreIconButton(icon: "Settings", label: "Settings", action: settings)
                .overlay(alignment: .topTrailing) {
                    if unread.since != nil { UnreadDot().allowsHitTesting(false).padding(Tokens.space1 / 2) }
                }
                .animation(.koreSnappy, value: unread.since)
                .accessibilityValue(unread.since == nil ? "" : "Update notes not read")
            Button { openSearch?() } label: {
                SearchPill(placeholder: SearchPill.anything, text: .constant(""), glass: true)
                    .allowsHitTesting(false)
                    .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Search notes")
            .accessibilityAddTraits(.isButton)
            KoreIconButton(icon: "NotePlus", label: "New note", action: newNote)
        }
        .pushedBar()
    }
}

/// What sync has to say, in words, only while there is something: a tap opens Sync.
struct SyncStatusRow: View {
    let open: () -> Void
    @Environment(VaultStore.self) private var store

    var body: some View {
        SyncStatusReader { line in
            if let line {
                Card {
                    Button(action: open) {
                        HStack(spacing: KoreLayout.glyphGap) {
                            SyncStatusGlyph(kind: line.kind, size: KoreLayout.glyphSize)
                                .frame(width: KoreLayout.glyphSlot)
                            Text(line.row(reviews: store.conflicts.count))
                                .font(.kore(.row))
                                .foregroundStyle(Color(token: Tokens.text))
                                .lineLimit(1)
                            Spacer(minLength: Tokens.space2)
                            KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                        }
                        .padding(.horizontal, Tokens.rowPadding)
                        .frame(minHeight: KoreLayout.rowSingle)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(KorePressStyle())
                    .accessibilityHint(line.detail ?? "")
                    .accessibilityIdentifier("sync-status-row")
                }
                .padding(.top, Tokens.space4)
                .transition(.opacity)
            }
        }
    }
}
