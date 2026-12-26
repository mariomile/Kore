import SwiftUI
import UIKit

/// One of Kore's own icons: the Solar linear glyphs the Tauri app draws
/// (`Resources/Icons.xcassets`, written by `scripts/generate-icons.mjs`),
/// tinted by the foreground style. SF Symbols stay only where the system
/// draws its own control (the search tab, Shortcuts).
struct KoreIcon: View {
    let name: String
    var size: CGFloat = 22

    var body: some View {
        Image(Self.asset(name, size: size))
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    /// The variant whose grid stroke draws near 1.5 pt at `size`.
    static func asset(_ name: String, size: CGFloat) -> String {
        size < 20 ? "\(name)-s" : size > 30 ? "\(name)-l" : name
    }
}

extension UIImage {
    /// A Kore icon for UIKit and the editor's drawing, `size` points square,
    /// as a template image so the tint colours it.
    /// Drawn once per name and size: the editor asks for a checkbox on
    /// every line it draws.
    static func kore(_ name: String, size: CGFloat) -> UIImage? {
        let key = "\(name)@\(size)" as NSString
        if let cached = koreCache.object(forKey: key) { return cached }
        // A brand's logo has one drawing for every size.
        guard let vector = UIImage(named: KoreIcon.asset(name, size: size)) ?? UIImage(named: name) else { return nil }
        let box = CGSize(width: size, height: size)
        let image = UIGraphicsImageRenderer(size: box, format: .preferred())
            .image { _ in vector.draw(in: CGRect(origin: .zero, size: box)) }
            .withRenderingMode(.alwaysTemplate)
        koreCache.setObject(image, forKey: key)
        return image
    }
}

private let koreCache = NSCache<NSString, UIImage>()
