import AppKit
import SwiftUI

/// Kore's motion on the Mac (docs/design.md, Native apps): the shared springs
/// and a fade from Design/KoreMotion.swift, never constants of the
/// Mac's own. Springs are interruptible, and only transform and opacity move.
/// Under Reduce Motion every spring becomes the fade. Motion runs beside the
/// change, never in front of it: a page is on screen the moment it is asked
/// for, and the chrome around it catches up.
extension MacTokens {
    /// Presses, rows, chips, hovers turning into a selection, tab changes.
    static var snappy: Animation { Animation.koreSnappy.reduced(reduceMotion) }
    /// Larger surfaces: panels, sheets, pages, the month zoom.
    static var smooth: Animation { Animation.koreSmooth.reduced(reduceMotion) }
    /// A small reward only: a task checked, a pin set.
    static var bouncy: Animation { Animation.koreBouncy.reduced(reduceMotion) }
    /// A panel coming from where it lives: a side column out of its edge,
    /// Settings out of its button. It settles with a touch of life.
    static var arrive: Animation { Animation.koreArrive.reduced(reduceMotion) }
    /// The same panel going back: quicker, and no overshoot.
    static var leave: Animation { Animation.koreLeave.reduced(reduceMotion) }
    /// A side column opening or closing with the page beside it.
    /// `-KoreGlidePace 4` plays it that many times slower: the motion video
    /// records a dozen frames a second, and a glide lasts a quarter of one.
    static var glideSpring: KoreTokensGen.Motion.Spring {
        let pace = UserDefaults.standard.double(forKey: glidePaceKey)
        let spring = KoreTokensGen.Motion.glide
        return pace > 1 ? .init(duration: spring.duration * pace, damping: spring.damping) : spring
    }
    static let glidePaceKey = "KoreGlidePace"
    static var glide: Animation { Animation(glideSpring).reduced(reduceMotion) }
    /// Colour and opacity alone: hover tones, labels coming and going.
    static var fade: Animation { .koreFade }
    /// Tauri's `--ease-swift`, for the layers and scrolls Core Animation moves.
    static let easeSwift = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)

    /// The Mac's Reduce Motion setting. `-KoreFullMotion YES` plays the full
    /// motion regardless: CI runners have the setting on, and the motion
    /// video and the frame bench have to see what a Mac shows.
    static var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && !UserDefaults.standard.bool(forKey: "KoreFullMotion")
    }
}

extension NSScrollView {
    /// Scrolls until `y` is at the top, on Tauri's curve; a far jump, or any
    /// under Reduce Motion, lands at once.
    func glide(to y: CGFloat) {
        let clip = contentView
        var target = clip.bounds
        target.origin.y = y
        let origin = clip.constrainBoundsRect(target).origin
        if MacTokens.reduceMotion || abs(origin.y - clip.bounds.minY) > clip.bounds.height {
            clip.setBoundsOrigin(origin)
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.3
                context.timingFunction = MacTokens.easeSwift
                clip.animator().setBoundsOrigin(origin)
            }
        }
        reflectScrolledClipView(clip)
    }

    /// Ends a `glide` under way where the page is now.
    func stopGlide() {
        let clip = contentView, now = clip.bounds.origin
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            clip.animator().setBoundsOrigin(now)
        }
    }
}

/// A press: the control sinks a little while held and settles back on release.
struct KorePress: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(MacTokens.snappy, value: configuration.isPressed)
    }
}

/// The plain button of Kore's own controls (rows, chips, links, cards):
/// no chrome, and a press you can see, its content dimming while held and
/// coming back on the snappy spring. Icon buttons sink instead (KorePress).
struct KorePlain: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(configuration.isPressed ? nil : MacTokens.snappy, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == KorePlain {
    static var korePlain: KorePlain { KorePlain() }
}

extension View {
    /// A hover or selection tone that fades instead of snapping.
    func toneFade<V: Equatable>(_ value: V) -> some View {
        animation(MacTokens.fade, value: value)
    }
}
