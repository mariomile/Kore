import Foundation

/// The sizes and inks the engine draws with, from the design tokens. Made
/// once per body size, never per line drawn.
struct EditorTheme {
    let bodySize: CGFloat
    let body: PFont
    /// A body line, the empty last one too.
    let lineHeight: CGFloat
    let xHeight: CGFloat
    /// The list marker's column, one line (`1lh`) wide, left of the text.
    let markerColumn: CGFloat
    let box: CGFloat = 17
    let dot: CGFloat = 5
    let muted = Tokens.textMuted
    let ticked = Tokens.accentFill
    let onTicked = Tokens.textOnAccent

    init() {
        bodySize = Tokens.bodySize
        body = Tokens.prose(bodySize)
        lineHeight = Tokens.lineHeight(Tokens.leadingRelaxed) * body.pointSize
        xHeight = body.xHeight
        markerColumn = (Tokens.leadingRelaxed * bodySize).rounded()
    }
}
