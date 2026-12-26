import SwiftUI
import XCTest
@testable import Kore_Native

/// Every row of a note's properties stands on one grid: the same height for
/// any kind of value, the first line of a value level with its name.
@MainActor
final class PropertyRowsTests: XCTestCase {
    private static let width: CGFloat = 340

    private func field(_ kind: NoteField.Kind, _ value: FrontmatterValue?) -> NoteField {
        NoteField(key: "field", name: "Empty", kind: kind, options: [], target: nil, value: value)
    }

    private func row(_ field: NoteField) -> some View {
        NotePropertyRow(field: field, model: NoteChromeModel(), renaming: .constant(nil))
    }

    private func height(_ field: NoteField) -> CGFloat {
        UIHostingController(rootView: row(field)).sizeThatFits(in: CGSize(width: Self.width, height: .greatestFiniteMagnitude)).height
    }

    func testEveryKindOfValueHasARowOf44() {
        let filled: [(NoteField.Kind, FrontmatterValue)] = [
            (.text, .string("Quay")), (.number, .string("4")), (.checkbox, .bool(true)), (.date, .string("2026-12-12")),
            (.select, .string("Moored")), (.multiselect, .list(["North", "South"])), (.rating, .string("3")),
            (.relation, .string("[[Harbur log]]")), (.relations, .list(["[[Harbur log]]"])),
        ]
        for (kind, value) in filled {
            XCTAssertEqual(height(field(kind, value)), 44, accuracy: 0.01, "\(kind), filled")
            XCTAssertEqual(height(field(kind, nil)), 44, accuracy: 0.01, "\(kind), empty")
        }
    }

    /// The ink of the word "Empty" starts on the same pixel in the name, in an
    /// empty value and in the first line of one that wraps.
    func testAWrappedValueStartsOnTheNamesLine() throws {
        let one = try inkTop(field(.text, .string("Empty")))
        let wrapped = field(.text, .string(Array(repeating: "Empty", count: 20).joined(separator: " ")))
        let many = try inkTop(wrapped)
        XCTAssertGreaterThan(height(wrapped), 44)
        XCTAssertEqual(one.value, one.name, "a value and its name")
        XCTAssertEqual(many.value, many.name, "a wrapped value and its name")
    }

    /// The first inked pixel row of the name and of the value, at 3x.
    private func inkTop(_ field: NoteField) throws -> (name: Int, value: Int) {
        let host = UIHostingController(rootView: row(field).background(Color.white).ignoresSafeArea())
        host.overrideUserInterfaceStyle = .light
        let size = CGSize(width: Self.width, height: height(field))
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let drawn = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
        }
        let image = try XCTUnwrap(drawn.cgImage)
        let columns = image.width, rows = image.height
        var pixels = [UInt8](repeating: 255, count: columns * rows)
        let context = try XCTUnwrap(CGContext(data: &pixels, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: rows))
        // Half of the darkest ink in the span, as the name is grey and the value is not.
        func top(_ span: Range<Int>) -> Int? {
            let darkest = (0..<rows).flatMap { line in span.map { pixels[line * columns + $0] } }.min() ?? 255
            guard darkest < 200 else { return nil }
            let limit = 255 - (255 - darkest) / 2
            return (0..<rows).first { line in span.contains { pixels[line * columns + $0] < limit } }
        }
        // The name's text starts after its 16 pt glyph and an 8 pt gap; the value after 112 + 12.
        return (try XCTUnwrap(top(24 * 3..<112 * 3)), try XCTUnwrap(top(124 * 3..<columns)))
    }
}
