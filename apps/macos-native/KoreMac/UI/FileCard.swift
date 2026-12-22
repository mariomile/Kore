import SwiftUI

/// A file in the grid, by what is in it. A picture shows its name on hover
/// or keyboard focus.
struct FileCard: View {
    let file: VaultFile
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var hovering = false
    @FocusState private var focused: Bool

    private var day: String { RelativeDay.recency(file.modified) }

    var body: some View {
        FileLookReader(file: file) { card, look in
            Button { session.openPath(file.path) } label: {
                FileCardContent(file: file, card: card, look: look, day: day)
                    .overlay(alignment: .bottom) { if look.isPicture { caption } }
                    .modifier(GridCardSurface(hovering: hovering))
            }
            .buttonStyle(KorePress(scale: 0.99))
            .focused($focused)
            .onHover { hovering = $0 }
            .contextMenu { MenuItems(items: FileMenu.actions(file.path, store: store, session: session)) }
            .accessibilityLabel("\(file.kindName), \(file.title), \(day)")
            .accessibilityIdentifier("file.card")
        }
    }

    /// A picture's name, on hover or keyboard focus.
    private var caption: some View {
        HStack(spacing: MacTokens.space2) {
            Text(file.title).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Text(day).monospacedDigit().fixedSize()
        }
        .font(MacTokens.font(MacTokens.text2xs, .medium))
        .foregroundStyle(MacTokens.onScrim)
        .padding(.horizontal, MacTokens.space3)
        .padding(.top, MacTokens.space8)
        .padding(.bottom, 10)
        .background(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: MacTokens.scrim.opacity(0.55), location: 0.45), .init(color: MacTokens.scrim.opacity(0.72), location: 1)],
                                   startPoint: .top, endPoint: .bottom))
        .opacity(hovering || focused ? 1 : 0)
        .animation(.easeOut(duration: 0.12), value: hovering || focused)
        .allowsHitTesting(false)
    }
}
