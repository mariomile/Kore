import SwiftUI

/// The ground of a card under an answer. The chat's page is as white as a
/// card, so a hairline draws its edge; on a dark page a tone lifts it. A quiet
/// one has nothing to open.
struct AnswerCardSurface: ViewModifier {
    let quiet: Bool
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme

    static let radius: CGFloat = 16

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        let flat = quiet || scheme == .dark
        content
            .clipShape(shape)
            .background {
                if flat {
                    shape.fill(hovering && !quiet ? MacTokens.surfaceActive : MacTokens.surfaceHover)
                } else {
                    ZStack {
                        // Only an opacity moves, as on the grid's cards.
                        shape.fill(MacTokens.surface).shadow(color: .black.opacity(0.1), radius: 6, y: 3).opacity(hovering ? 1 : 0)
                        shape.fill(MacTokens.surface).shadow(color: .black.opacity(0.06), radius: 1.5, y: 1)
                    }
                }
            }
            .overlay { if !quiet { shape.strokeBorder(MacTokens.border).allowsHitTesting(false) } }
            .toneFade(hovering)
            .contentShape(shape)
            .onPointer { hovering = $0 }
    }
}

/// A round button at each end of a row of cards that goes on there, while the
/// pointer or the keyboard is in the row.
struct CardRowControls: ViewModifier {
    let place: CardRowPlace
    let focused: Bool
    /// One screenful back (-1) or on (1).
    let turn: (Int) -> Void
    @State private var hovering = false
    /// The keyboard is on one of the buttons.
    @FocusState private var here: Bool

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .leading) { if active, place.before { button(-1, "ChevronLeft", "Previous notes") } }
            .overlay(alignment: .trailing) { if active, place.after { button(1, "ChevronRight", "More notes") } }
            .onPointer { hovering = $0 }
            .toneFade(active)
    }

    private var active: Bool { hovering || focused || here }

    private func button(_ way: Int, _ icon: String, _ help: String) -> some View {
        FloatingRoundButton(icon: icon, help: help) { turn(way) }.focused($here).transition(.opacity)
    }
}

/// A round button that floats over what it moves: a row of cards, a chat.
struct FloatingRoundButton: View {
    static let size: CGFloat = 32
    let icon: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            KoreIcon(name: icon, size: 16)
                .foregroundStyle(hovering ? MacTokens.text : MacTokens.textSecondary)
                .frame(width: Self.size, height: Self.size)
                .background(Circle().fill(MacTokens.surface).shadow(color: .black.opacity(0.12), radius: 6, y: 3))
                .overlay(Circle().strokeBorder(MacTokens.borderStrong).allowsHitTesting(false))
                .contentShape(Circle())
        }
        .buttonStyle(KorePress())
        .onPointer { hovering = $0 }
        .iconHelp(help)
    }
}

extension View {
    /// A press on a card under an answer, and its keyboard ring.
    func answerCardButton() -> some View {
        buttonStyle(KorePress(scale: 0.985)).rowFocusRing(radius: AnswerCardSurface.radius)
    }
}
