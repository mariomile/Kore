import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// The one way anything moves in Kore's native apps: three springs and a fade,
// from design-system/tokens/spacing.css through KoreTokens.gen.swift. Springs
// are interruptible: a new target picks up the current position and speed.

extension Animation {
    /// Presses, rows, chips, tab and segment changes.
    static var koreSnappy: Animation { kore(KoreTokensGen.Motion.snappy) }
    /// Larger surfaces: panels, pages, cards changing size.
    static var koreSmooth: Animation { kore(KoreTokensGen.Motion.smooth) }
    /// A small reward: a check, a pin, a tick.
    static var koreBouncy: Animation { kore(KoreTokensGen.Motion.bouncy) }
    /// A panel coming from where it lives: a side column, a card out of its button.
    static var koreArrive: Animation { kore(KoreTokensGen.Motion.arrive) }
    /// The same panel going back: quicker, no overshoot.
    static var koreLeave: Animation { kore(KoreTokensGen.Motion.leave) }
    /// A side column and the page beside it moving as one piece: quick, plain, the same both ways.
    static var koreGlide: Animation { kore(KoreTokensGen.Motion.glide) }
    /// Opacity only, and what every spring becomes under Reduce Motion.
    static let koreFade = Animation.easeOut(duration: KoreTokensGen.Motion.fade)

    /// A token's spring, or the fade when Reduce Motion is on: no caller has
    /// to ask. What moves far should also stand still (a plain `.opacity`
    /// transition): `ReduceMotion.isOn`.
    static func kore(_ spring: KoreTokensGen.Motion.Spring, reduceMotion: Bool = ReduceMotion.isOn) -> Animation {
        Animation(spring).reduced(reduceMotion)
    }

    init(_ spring: KoreTokensGen.Motion.Spring) {
        self = .spring(duration: spring.duration, bounce: 1 - spring.damping)
    }

    /// This spring, or the fade when Reduce Motion is on.
    func reduced(_ reduceMotion: Bool) -> Animation { reduceMotion ? .koreFade : self }
}

/// The system's Reduce Motion setting, for what is not a view.
enum ReduceMotion {
    /// `-KoreFullMotion YES` plays the full motion regardless: a test machine
    /// can have the setting on, and the motion tests have to see what people do.
    static var isOn: Bool { system && !UserDefaults.standard.bool(forKey: "KoreFullMotion") }

    private static var system: Bool {
        #if canImport(UIKit)
        // Animations are asked for on the main thread; elsewhere nothing shows.
        Thread.isMainThread && MainActor.assumeIsolated { UIAccessibility.isReduceMotionEnabled }
        #else
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #endif
    }
}

#if canImport(UIKit)
extension UIView {
    /// UIKit's side of `reduced`: this spring, or the fade's short ease when
    /// Reduce Motion is on.
    static func koreAnimate(springDuration: TimeInterval, bounce: CGFloat, options: UIView.AnimationOptions = [],
                            animations: @escaping () -> Void, completion: ((Bool) -> Void)? = nil) {
        guard ReduceMotion.isOn else {
            return animate(springDuration: springDuration, bounce: bounce, options: options, animations: animations, completion: completion)
        }
        animate(withDuration: KoreTokensGen.Motion.fade, delay: 0, options: options.union(.curveEaseOut), animations: animations, completion: completion)
    }
}
#endif
