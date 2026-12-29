import CoreGraphics

/// The room the chat keeps free around its pieces, by the width of its pane:
/// a narrow pane gives it to the words.
struct ChatMargins: Equatable {
    /// Beside the composer.
    let composer: CGFloat
    /// Before the person's bubble, which stays on the right.
    let bubble: CGFloat

    init(pane width: CGFloat) {
        composer = min(MacTokens.space6, max(MacTokens.space3, width / 20))
        bubble = min(96, width / 6)
    }

    static let roomy = ChatMargins(pane: .infinity)
}
