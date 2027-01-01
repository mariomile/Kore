import SwiftUI

/// The notes opened last, as cards in a row that slides sideways.
struct RecentRow: View {
    let notes: [NoteSummary]
    let zoom: Namespace.ID
    let open: (NoteSummary) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: Tokens.space3) {
                ForEach(notes) { note in
                    NoteRowButton(note: note, zoom: zoom, open: open) { RecentNoteCard(note: note) }
                }
            }
            .frame(height: RecentNoteCard.size.height)
        }
        .contentMargins(.horizontal, Tokens.screenMargin, for: .scrollContent)
        .accessibilityIdentifier("recent-notes")
    }
}

/// A note as a card of one size: its picture over its name, or its name over
/// how it starts, and when it last changed at the foot.
struct RecentNoteCard: View {
    static let size = CGSize(width: 168, height: 220)

    let note: NoteSummary

    var body: some View {
        NoteLookReader(note: note) { RecentCardFace(note: note, look: $0) }
            .frame(width: Self.size.width, height: Self.size.height)
            .modifier(CardSurface())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(note.displayTitle), \(note.modified.koreShort)")
    }
}

/// What stands on the card. It takes the height it is given however long the
/// note is: a taller face is centred on the card, which cuts its name.
struct RecentCardFace: View {
    private static let picture: CGFloat = 134
    private static let fade: CGFloat = 26

    let note: NoteSummary
    let look: NoteLook?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let picture = look?.picture {
                CardPicture(file: picture.file).frame(height: Self.picture)
            }
            VStack(alignment: .leading, spacing: Tokens.space2) {
                Text(note.displayTitle)
                    .font(CardStyle.title)
                    .foregroundStyle(CardStyle.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let look, look.picture == nil, !look.preview.blocks.isEmpty {
                    CardBlocks(look: look, ink: Tokens.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
                        .clipped()
                        .mask { fading }
                } else {
                    Spacer(minLength: 0)
                }
                Text(note.modified.koreShort)
                    .font(CardStyle.meta)
                    .foregroundStyle(CardStyle.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, Tokens.space3 + 2)
            .padding(.vertical, Tokens.space3)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// The words go out before the date instead of ending in half a line.
    private var fading: some View {
        VStack(spacing: 0) {
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
        }
    }
}
