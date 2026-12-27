import XCTest
@testable import Kore_Native

/// The fold chevron stands level with the letters it follows. Measured on
/// what the paragraph draws: the ink of its last `H`, which fills the
/// capitals' height, against the ink of the chevron.
@MainActor
final class FoldArrowTests: XCTestCase {
    /// Each case has one `H`, on the line the chevron ends at every size: a
    /// no-break space keeps it beside a link that wraps.
    private static let cases: [(name: String, text: String)] = [
        ("a bullet", "- One H\n  - under"),
        ("a folded bullet", "+ One H\n  - under"),
        ("a bold bullet", "- **1. Agent H**\n  - under"),
        ("a wrapped bullet", "- \(String(repeating: "word ", count: 24))H\n  - under"),
        ("a nested bullet", "- top\n  - middle\n    - third H\n      - under"),
        ("a bullet that ends in a link", "- H [site](https://example.com/page)\n  - under"),
        ("a wrapped bullet that ends in a link", "- \(String(repeating: "word ", count: 24))H\u{a0}[site](https://example.com/page)\n  - under"),
        ("a bullet that ends in a tag", "- H #tag\n  - under"),
        ("a bullet that ends in code", "- H `code`\n  - under"),
        ("heading 2", "## One H\nunder"),
        ("heading 3", "### One H\nunder"),
        ("heading 6", "###### One H\nunder"),
        ("a bullet that is a heading", "- ## One H\n  - under"),
        ("a heading under a bullet", "- top\n  ## One H\n  under"),
        ("a callout", "> [!note]- One H\n> under"),
        ("a page", "- One H ^page-abc123\n  - under"),
        ("a wrapped page", "- \(String(repeating: "word ", count: 24))H ^page-abc123\n  - under"),
    ]

    func testTheChevronIsLevelWithTheLettersAtEveryTextSize() {
        let original = Tokens.bodySize
        defer { Tokens.bodySize = original }
        for category in [UIContentSizeCategory.extraSmall, .large, .extraExtraExtraLarge, .accessibilityExtraLarge] {
            Tokens.bodySize = Tokens.scaledBody(category)
            for (name, text) in Self.cases {
                let note = "# T\n\(text)\n\nlast"
                let h = EditorHarness(raw: note, selection: NSRange(location: (note as NSString).length, length: 0))
                defer { h.tearDown() }
                guard let off = chevronDrop(h) else { XCTFail("\(name) at \(Tokens.bodySize): no chevron or no letter drawn"); continue }
                XCTAssertEqual(off, 0, accuracy: 0.75, "\(name) at \(Tokens.bodySize): the chevron is off the letters' middle")
            }
        }
    }

    /// How far below the middle of the `H` the chevron's middle is drawn.
    private func chevronDrop(_ h: EditorHarness) -> CGFloat? {
        let offset = (h.text as NSString).range(of: "H").location
        guard let manager = h.view.textLayoutManager, let content = manager.textContentManager,
              let place = content.location(content.documentRange.location, offsetBy: offset) else { return nil }
        manager.ensureLayout(for: NSTextRange(location: place))
        guard let fragment = manager.textLayoutFragment(for: place) as? MarkerFragment, let chevron = fragment.foldFrame, let line = fragment.ownLines.last,
              let font = h.view.textStorage.attribute(.font, at: offset, effectiveRange: nil) as? UIFont else { return nil }
        let index = offset - content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
        guard NSLocationInRange(index, line.characterRange) else { return nil }
        let letter = CGRect(x: line.typographicBounds.minX + line.locationForCharacter(at: index).x, y: line.typographicBounds.minY,
                            width: ("H" as NSString).size(withAttributes: [.font: font]).width, height: line.typographicBounds.height)

        let margin: CGFloat = 40
        let size = CGSize(width: h.view.bounds.width + 2 * margin, height: fragment.layoutFragmentFrame.height + 2 * margin)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 4
        let drawn = UIGraphicsImageRenderer(size: size, format: format).image { fragment.draw(at: CGPoint(x: margin, y: margin), in: $0.cgContext) }
        guard let picture = drawn.cgImage, let letterMiddle = inkMiddle(picture, in: letter.offsetBy(dx: margin, dy: margin), scale: format.scale),
              let chevronMiddle = inkMiddle(picture, in: chevron.offsetBy(dx: margin, dy: margin), scale: format.scale) else { return nil }
        return chevronMiddle - letterMiddle
    }

    /// The middle of the rows that hold ink in `rect`: those that differ
    /// from its first row, which holds only what lies behind (a callout's wash).
    private func inkMiddle(_ picture: CGImage, in rect: CGRect, scale: CGFloat) -> CGFloat? {
        let box = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale).integral
        guard let part = picture.cropping(to: box) else { return nil }
        let width = part.width, height = part.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.draw(part, in: CGRect(x: 0, y: 0, width: width, height: height))
        let rows = (0..<height).filter { row in
            (0..<width * 4).contains { abs(Int(pixels[row * width * 4 + $0]) - Int(pixels[$0])) > 60 }
        }
        guard let first = rows.first, let last = rows.last else { return nil }
        return rect.minY + (CGFloat(first + last + 1) / 2) / scale
    }
}
