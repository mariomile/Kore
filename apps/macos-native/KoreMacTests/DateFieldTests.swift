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
        var count = 0
        for y in 0..<map.pixelsHigh {
            for x in 0..<map.pixelsWide {
                let color = try XCTUnwrap(map.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                let away = abs(color.redComponent - accent.redComponent) + abs(color.greenComponent - accent.greenComponent)
                    + abs(color.blueComponent - accent.blueComponent)
                if away < 0.1 { count += 1 }
            }
        }
        return CGFloat(count) / CGFloat(map.pixelsWide * map.pixelsHigh)
    }
}
