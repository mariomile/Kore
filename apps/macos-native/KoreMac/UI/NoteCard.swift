import AppKit
import SwiftUI

/// A note in the grid, as Tauri's card and the iPhone's: its first picture
/// edge to edge, the title, the start of the note drawn as it reads, then
/// its tags and when it changed. A typed note's card carries its property
/// chips under the title (all-notes-grid.tsx `CardPropertyChips`).
struct NoteCard: View {
    let note: NoteSummary
    var chips: [CardChip] = []
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @Environment(TitleFlight.self) private var flight: TitleFlight?

    var body: some View {
        NoteLookReader(note: note) { look in
            let content = CardContent(title: note.displayTitle, isPinned: note.pinned, chips: chips, look: look,
                                      tags: store.noteTags[note.path] ?? [], day: RelativeDay.recency(note.modified), inks: MacInks.shared.version)
            CardFace(path: note.path, content: content, titleAway: flight?.away.contains(note.path) == true,
                     open: { [session, note] in session.openPath(note.path) },
                     menu: { [session, store, openWindow, note] in
                         NSMenu(MenuAction.note(note, store: store, session: session, openWindow: { openWindow(id: "note", value: $0) }))
                     })
                .flyingTitles(look: .init(font: MacTokens.font(MacTokens.textSm, .semibold), lines: 6)) { size, _ in
                    [.init(id: note.path, title: note.displayTitle, box: CardFaceView.titleBox(content, width: size.width))]
                }
        }
    }
}

/// The start of a note as it reads, at its own height, on a card of SwiftUI's
/// (the cards under an answer): the same drawing as the grid's cards.
struct CardBlocks: View {
    let look: NoteLook
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    /// Moves when a link's title or a post's face came.
    @State private var arrived = 0

    var body: some View {
        let _ = (arrived, MacInks.shared.version)
        AsTallAsDrawn(look: look) {
            Canvas { [look, scheme, scale] context, size in
                context.withCGContext { target in
                    NSGraphicsContext.saveGraphicsState()
                    defer { NSGraphicsContext.restoreGraphicsState() }
                    NSGraphicsContext.current = NSGraphicsContext(cgContext: target, flipped: true)
                    MainActor.assumeIsolated {
                        NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
                            CardDrawing.words(of: look, width: size.width).draw(scale: scale)
                        }
                    }
                }
            }
            .id(arrived)
        }
        .onReceive(NotificationCenter.default.publisher(for: LinkPreviews.changed)) { note in
            if let url = note.object as? String, look.preview.blocks.contains(.link(url)) { arrived += 1 }
        }
        .task(id: look) {
            for face in look.avatars.values where CardPictures.shared.cached(face) == nil {
                if await CardPictures.shared.picture(face) != nil { arrived += 1 }
            }
        }
    }

    /// Its content as tall as the note's start at the width it gets.
    private struct AsTallAsDrawn: Layout {
        let look: NoteLook

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let width = proposal.replacingUnspecifiedDimensions().width
            guard width > 0, width.isFinite else { return .zero }
            return CGSize(width: width, height: MainActor.assumeIsolated { CardDrawing.words(of: look, width: width).height })
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            for view in subviews { view.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
        }
    }
}
