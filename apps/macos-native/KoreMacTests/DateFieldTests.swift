import AppKit
import SwiftUI
import XCTest
@testable import Kore_Native

/// The calendar a date is picked on: its six weeks, and its keys.
@MainActor final class DateFieldTests: XCTestCase {
    private func day(_ text: String) throws -> Date { try XCTUnwrap(NoteProperties.isoDay.date(from: text)) }

    func testEveryMonthIsSixWholeWeeks() throws {
        for first in 1...7 {
            var calendar = Calendar(identifier: .gregorian)
            calendar.firstWeekday = first
            // February 2027 fills four weeks from a Monday, August 2026 six.
            for month in ["2027-02-10", "2026-08-31", "2026-12-23"] {
                let weeks = DateField.weeks(of: try day(month), calendar: calendar), days = weeks.flatMap { $0 }
                XCTAssertEqual(weeks.map(\.count), Array(repeating: 7, count: 6))
                XCTAssertEqual(calendar.component(.weekday, from: days[0]), first)
                XCTAssertTrue(days.contains(try day(month)))
                XCTAssertEqual(Set(days).count, 42, "no day twice")
            }
        }
    }

    /// December 2026 starts on a Tuesday, in Italy's weeks and in America's.
    func testEachColumnIsNamedAfterItsDays() throws {
        for (region, names) in [("it_IT", ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]), ("en_US", ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"])] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.locale = Locale(identifier: region)
            let weeks = DateField.weeks(of: try day("2026-12-23"), calendar: calendar)
            for week in weeks { XCTAssertEqual(week.map(DateField.weekday), names, region) }
            let column = try XCTUnwrap(weeks.flatMap { $0 }.firstIndex(of: try day("2026-12-23"))) % 7
            XCTAssertEqual(names[column], "We", region)
        }
    }

    func testTheArrowsWalkTheDaysAndReturnPicks() async throws {
        var picked: Date?, closed = 0
        let field = DateField(day: try day("2026-12-31"), pick: { picked = $0 }, clear: {}, close: { closed += 1 })
        let window = LiveWindow.make(field, size: NSSize(width: 280, height: 340), in: self)
        try await LiveWindow.live(0.4)
        // Into January, a week down, a day back.
        try LiveWindow.type(LiveWindow.right + LiveWindow.down + LiveWindow.left, in: window)
        try await LiveWindow.live(0.3)
        XCTAssertNil(picked, "walking picks nothing")
        try LiveWindow.type("\r", in: window)
        try await LiveWindow.live(0.3)
        XCTAssertEqual(picked.map(NoteProperties.isoDay.string), "2027-01-07")
        XCTAssertEqual(closed, 1)
    }

    /// Today is the one filled day, as on the Month page, whatever day the
    /// note holds. The pictures are kept with the run.
    func testTodayIsTheFilledDay() async throws {
        // The grey accent fills with the text's own ink, so every number would
        // count as filled: a hue tells the disc from the words.
        let accent = MacAppearance.accent
        MacAppearance.accent = .indigo
        addTeardownBlock { @MainActor in MacAppearance.accent = accent }
        let calendar = DateDisplay.calendar, today = calendar.startOfDay(for: .now)
        let near = [-3, 3].compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        let held = try XCTUnwrap(near.first { calendar.isDate($0, equalTo: today, toGranularity: .month) })
        for dark in [false, true] {
            let host = NSHostingView(rootView: DateField(day: held, pick: { _ in }, clear: {}, close: {}).background(MacTokens.surface))
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderFrontRegardless()
            addTeardownBlock { @MainActor in window.close() }
            try await Task.sleep(for: .milliseconds(400))
            let map = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: map)

            let picture = NSImage(size: host.bounds.size)
            picture.addRepresentation(map)
            let kept = XCTAttachment(image: picture)
            kept.name = "date-card-\(dark ? "dark" : "light")"
            kept.lifetime = .keepAlways
            add(kept)

            let area = try filled(map, in: host.effectiveAppearance) * host.bounds.width * host.bounds.height
            print("Executed rows calendar \(dark ? "dark" : "light"): size \(host.bounds.size), filled \(Int(area)) pt²")
            // A 28 pt disc is 616 pt², less its number.
            XCTAssertTrue((400...640).contains(area), "one day is filled, not \(area) pt²")
        }
    }

    /// The share of the picture in the accent's fill.
    private func filled(_ map: NSBitmapImageRep, in appearance: NSAppearance) throws -> CGFloat {
        var fill: NSColor?
        appearance.performAsCurrentDrawingAppearance { fill = MacTokens.ns(.accentFill).usingColorSpace(.sRGB) }
        let accent = try XCTUnwrap(fill)
        let wanted = [accent.redComponent, accent.greenComponent, accent.blueComponent].map { Int($0 * 255) }
        // Drawn again in sRGB, so its bytes are the accent's own numbers.
        let picture = try XCTUnwrap(map.cgImage), wide = picture.width, high = picture.height
        var bytes = [UInt8](repeating: 0, count: wide * high * 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide * 4,
                                    space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            try XCTUnwrap(context).draw(picture, in: CGRect(x: 0, y: 0, width: wide, height: high))
        }
        let count = stride(from: 0, to: bytes.count, by: 4).count { pixel in
            (0..<3).reduce(0) { $0 + abs(Int(bytes[pixel + $1]) - wanted[$1]) } < 24
        }
        return CGFloat(count) / CGFloat(wide * high)
    }
}
