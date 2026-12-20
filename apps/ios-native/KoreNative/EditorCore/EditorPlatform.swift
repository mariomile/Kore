#if canImport(UIKit)
import UIKit

typealias PFont = UIFont
typealias PColor = UIColor
typealias PImage = UIImage
#else
import AppKit

typealias PFont = NSFont
typealias PColor = NSColor
typealias PImage = NSImage
#endif

/// The one place in EditorCore that calls UIKit (the Mac's half comes with
/// its host): the rest is TextKit 1 and Core Graphics, the same on both.
enum EditorPlatform {
    #if canImport(UIKit)
    /// What the text view is drawing into.
    static var context: CGContext? { UIGraphicsGetCurrentContext() }

    /// `color` as the theme being drawn in has it.
    static func resolved(_ color: PColor) -> PColor { color.resolvedColor(with: .current) }

    /// A Kore icon in one ink.
    static func icon(_ name: String, size: CGFloat, ink: PColor) -> PImage? {
        UIImage.kore(name, size: size)?.withTintColor(ink, renderingMode: .alwaysOriginal)
    }
    #endif
}

extension PFont {
    /// From the top of the face to its foot, as tall as a caret in it.
    var textHeight: CGFloat { ascender - descender }
}
