import AppKit
import SwiftUI
import XCTest
@testable import Kore_Native

/// A long note used at random, as a person does: scrolled, clicked, written in,
/// changed by an agent. Every row of the text in sight is drawn, read off the
/// page's picture: TextKit can move its lines and leave the page empty. Note 3
/// did, when an agent wrote in it. More notes: `TEST_RUNNER_KORE_BLANK_SEEDS=14`.
@MainActor final class BlankPageTests: XCTestCase {
    private var root: URL!
    private var session: MacSession?

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-blank-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        session = MacSession()
        MacSession.current = session
    }

    override func tearDown() async throws {
        MacSession.current = nil
        session = nil
        try? FileManager.default.removeItem(at: root)
    }

    /// Numbers that look random and are the same in every run.
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    private func note(_ dice: inout Dice) -> String {
        (1...Int.random(in: 40...140, using: &dice)).map { index in
            let answer = "Answer \(index)." + String(repeating: " The *old* sea wall holds the [tide](https://example.com/tide) back, and `boats` wait for the water.", count: Int.random(in: 1...7, using: &dice))
            switch Int.random(in: 0..<6, using: &dice) {
            case 0: return "## Question \(index)\n\n" + answer
            case 1: return "- Pier \(index)\n- **Harbour** and [quay](https://example.com)\n\n" + answer
            case 2: return "> " + answer
            default: return "**Question \(index): how do the tides of the harbour turn?**\n\n" + answer
            }
        }.joined(separator: "\n\n")
    }

    /// The tallest stretch of the page in sight, in points, with nothing drawn
    /// where rows start. The page over the text and under it is left out.
    private func tallestGap(in view: MacNoteTextView) throws -> (gap: CGFloat, picture: NSBitmapImageRep) {
        let page = try XCTUnwrap(view.window?.contentView), picture = try XCTUnwrap(page.bitmapImageRepForCachingDisplay(in: page.bounds))
        page.cacheDisplay(in: page.bounds, to: picture)
        let scale = CGFloat(picture.pixelsWide) / page.bounds.width, left = view.textContainerOrigin.x
        let seen = view.visibleRect, end = view.textContainerOrigin.y + (view.textLayoutManager?.usageBoundsForTextContainer.maxY ?? 0)
        func color(_ x: CGFloat, _ y: CGFloat) -> NSColor? {
            let point = view.convert(NSPoint(x: x, y: y), to: page), top = page.isFlipped ? point.y : page.bounds.height - point.y
            return picture.colorAt(x: Int(point.x * scale), y: Int(top * scale))?.usingColorSpace(.sRGB)
        }
        let paper = try XCTUnwrap(color(left - 20, seen.midY))
        // Under the text only the backlinks' room: more, and its height is wrong.
        var gap: CGFloat = 0, tallest = seen.maxY - end > 200 ? seen.maxY - end : 0
        for y in stride(from: max(seen.minY, view.textContainerOrigin.y) + 1, to: min(seen.maxY, end) - 1, by: 2) {
            let isInked = stride(from: left, to: left + 60, by: 1).contains { x in
                guard let ink = color(x, y) else { return false }
                return abs(ink.redComponent - paper.redComponent) + abs(ink.greenComponent - paper.greenComponent) + abs(ink.blueComponent - paper.blueComponent)
                    + abs(ink.alphaComponent - paper.alphaComponent) > 0.3
            }
            gap = isInked ? 0 : gap + 2
            tallest = max(tallest, gap)
        }
        return (tallest, picture)
    }

    private func wheel(_ view: MacNoteTextView, _ points: Int) throws {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(points), wheel2: 0, wheel3: 0))
        try view.enclosingScrollView?.scrollWheel(with: XCTUnwrap(NSEvent(cgEvent: event)))
    }

    func testEveryRowInSightIsDrawn() async throws {
        for seed in UInt64(1)...(ProcessInfo.processInfo.environment["KORE_BLANK_SEEDS"].flatMap(UInt64.init) ?? 3) {
            var dice = Dice(state: seed &* 7_919)
            let vault = Vault(root: root), path = "\(seed).md", url = vault.url(for: path)
            try note(&dice).write(to: url, atomically: true, encoding: .utf8)
            let window = LiveWindow.make(MacEditor(path: path, vault: vault, header: Color.clear.frame(height: 24), footer: AnyView(Color.clear.frame(height: 84))),
                                         size: NSSize(width: 860, height: 780), isAlwaysKey: true, in: self)
            try await LiveWindow.live(0.5)
            let view = try XCTUnwrap(MacSession.descendants(of: XCTUnwrap(window.contentView)).compactMap { $0 as? MacNoteTextView }.first)
            let editor = try XCTUnwrap(view.delegate as? EditorSession)
            window.makeFirstResponder(view)
            var story: [String] = [], faults = 0
            for step in 0..<60 where faults < 2 {
                switch Int.random(in: 0..<12, using: &dice) {
                case 0...3:
                    let points = Int.random(in: -260...260, using: &dice), times = Int.random(in: 1...14, using: &dice)
                    for _ in 0..<times { try wheel(view, points); try await LiveWindow.live(0.01) }
                    story.append("wheel \(points) x\(times)")
                case 4...6:
                    let seen = view.visibleRect, point = NSPoint(x: view.textContainerOrigin.x + .random(in: 20...500, using: &dice), y: .random(in: seen.minY + 10...seen.maxY - 10, using: &dice))
                    let place = view.characterIndexForInsertion(at: point)
                    view.setSelectedRange(NSRange(location: place, length: 0))
                    story.append("caret \(place)")
                case 7:
                    let words = [" sea", "\n\n", "**", "- "].randomElement(using: &dice) ?? ""
                    view.insertText(words, replacementRange: NSRange(location: NSNotFound, length: 0))
                    story.append("type \(words.debugDescription)")
                case 8:
                    let key = [#selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)), #selector(NSResponder.deleteBackward(_:)), #selector(NSResponder.pageDown(_:)), #selector(NSResponder.moveToEndOfDocument(_:)), #selector(NSResponder.moveToBeginningOfDocument(_:))].randomElement(using: &dice)!
                    view.doCommand(by: key)
                    story.append("\(key)")
                case 9:
                    let clip = try XCTUnwrap(view.enclosingScrollView?.contentView), to = CGFloat.random(in: 0...max(1, view.frame.height - clip.bounds.height), using: &dice)
                    clip.setBoundsOrigin(NSPoint(x: 0, y: to))
                    view.enclosingScrollView?.reflectScrolledClipView(clip)
                    story.append("scroller to \(Int(to))")
                case 10:
                    editor.flush()
                    let isSaved = await NoteWrites.shared.settled(url)
                    XCTAssertTrue(isSaved, "seed \(seed), step \(step): saved")
                    var lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n\n")
                    let at = Int.random(in: 0..<lines.count, using: &dice)
                    lines[at] += " Written by an agent, one more sentence that makes this paragraph longer than it was."
                    if Bool.random(using: &dice) { lines.insert("A paragraph an agent added.", at: at) }
                    try lines.joined(separator: "\n\n").write(to: url, atomically: true, encoding: .utf8)
                    editor.checkDisk()
                    XCTAssertEqual(view.string, lines.joined(separator: "\n\n"), "seed \(seed), step \(step): the page has the agent's words")
                    story.append("agent at \(at)")
                default:
                    editor.agentMarks.history = LineWriters(view.string) { index, _ in index % 5 == 2 ? LineWriter(agent: "ChatGPT", atMs: 1_700_000_000_000, source: .history) : nil }
                    story.append("who wrote it")
                }
                try await LiveWindow.live(0.12)
                let found = try tallestGap(in: view)
                if found.gap > 90 {
                    try await LiveWindow.live(0.5)
                    print("Executed blank seed \(seed) step \(step): \(found.gap) pt with no words, then \(try tallestGap(in: view).gap), at \(view.visibleRect) of \(view.frame.height), after \(story.suffix(6))")
                    faults += 1
                    let file = FileManager.default.temporaryDirectory.appendingPathComponent("kore-blank-\(seed)-\(step).png")
                    try found.picture.representation(using: .png, properties: [:])?.write(to: file)
                    print("Executed blank picture \(file.path)")
                    XCTFail("seed \(seed), step \(step): \(found.gap) points of the page with no words, after \(story.suffix(3))")
                }
            }
            print("Executed blank seed \(seed): \(story.count) steps, \(faults) faults, a note of \(view.string.count)")
            window.orderOut(nil)
            window.contentView = NSView()
        }
    }

    /// An agent adds to paragraphs far over the one being read, near the end:
    /// the page keeps its line. It stood empty, scrolled past the text's end,
    /// or was cut where it ended before.
    func testAnAgentsWordsLeaveTheLineBeingRead() async throws {
        for paragraphs in [40, 90, 140] {
            var dice = Dice(state: UInt64(paragraphs))
            let vault = Vault(root: root), path = "Read \(paragraphs).md", url = vault.url(for: path)
            var lines = (1...paragraphs).map { "Tide \($0) turns." + String(repeating: " The *old* sea wall holds the water back.", count: Int.random(in: 1...9, using: &dice)) }
            try lines.joined(separator: "\n\n").write(to: url, atomically: true, encoding: .utf8)
            let window = LiveWindow.make(MacEditor(path: path, vault: vault, header: Color.clear.frame(height: 24), footer: AnyView(Color.clear.frame(height: 84))),
                                         size: NSSize(width: 860, height: 780), isAlwaysKey: true, in: self)
            try await LiveWindow.live(0.5)
            let view = try XCTUnwrap(MacSession.descendants(of: XCTUnwrap(window.contentView)).compactMap { $0 as? MacNoteTextView }.first)
            let editor = try XCTUnwrap(view.delegate as? EditorSession)
            view.doCommand(by: #selector(NSResponder.moveToEndOfDocument(_:)))
            try await LiveWindow.live(0.4)
            func top(of line: Int) throws -> CGFloat {
                let place = (view.string as NSString).range(of: "Tide \(line) turns.")
                return try XCTUnwrap(view.firstRectForLine(place)).minY - view.visibleRect.minY
            }
            let read = paragraphs - 2, before = try top(of: read)
            let agent = " Written by an agent.", more = String(repeating: " One more sentence by an agent.", count: 12)
            // Far over the line, in the first one, a new block, and over and under it at once.
            for writes in [[(4, agent)], [(0, more)], [(2, "\n\n```\ncode by an agent\n```")], [(6, more), (lines.count + 2, agent)]] {
                for (at, words) in writes { lines[at] += words }
                lines.insert("A paragraph an agent added.", at: writes[0].0 + 1)
                try lines.joined(separator: "\n\n").write(to: url, atomically: true, encoding: .utf8)
                editor.checkDisk()
                XCTAssertEqual(view.string, lines.joined(separator: "\n\n"), "\(paragraphs) paragraphs: the page has the agent's words")
                try await LiveWindow.live(0.3)
                XCTAssertLessThan(try tallestGap(in: view).gap, 90, "\(paragraphs) paragraphs, written at \(writes.map(\.0)): the page has words")
                XCTAssertEqual(try top(of: read), before, accuracy: 1, "\(paragraphs) paragraphs, written at \(writes.map(\.0)): the line being read")
            }
            window.orderOut(nil)
            window.contentView = NSView()
        }
    }
}
