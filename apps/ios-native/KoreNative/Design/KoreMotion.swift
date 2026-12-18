import SwiftUI

// The one way anything moves in Kore's native apps: three springs and a fade,
// from design-system/tokens/spacing.css through KoreTokens.gen.swift. Springs
// are interruptible: a new target picks up the current position and speed.

extension Animation {
    /// Presses, rows, chips, tab and segment changes.
    static let koreSnappy = Animation(KoreTokensGen.Motion.snappy)
    /// Larger surfaces: panels, pages, cards changing size.
    static let koreSmooth = Animation(KoreTokensGen.Motion.smooth)
    /// A small reward: a check, a pin, a tick.
    static let koreBouncy = Animation(KoreTokensGen.Motion.bouncy)
    /// A panel coming from where it lives: a side column, a card out of its button.
    static let koreArrive = Animation(KoreTokensGen.Motion.arrive)
    /// The same panel going back: quicker, no overshoot.
    static let koreLeave = Animation(KoreTokensGen.Motion.leave)
    /// A side column and the page beside it moving as one piece: quick, plain, the same both ways.
    static let koreGlide = Animation(KoreTokensGen.Motion.glide)
    /// Opacity only, and what every spring becomes under Reduce Motion.
    static let koreFade = Animation.easeOut(duration: KoreTokensGen.Motion.fade)

    init(_ spring: KoreTokensGen.Motion.Spring) {
        self = .spring(duration: spring.duration, bounce: 1 - spring.damping)
    }

    /// This spring, or the fade when Reduce Motion is on.
    func reduced(_ reduceMotion: Bool) -> Animation { reduceMotion ? .koreFade : self }
}
