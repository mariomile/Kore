import SwiftUI
import XCTest
@testable import Kore_Native

@MainActor final class TaskFaceTests: XCTestCase {
    private func task(_ raw: String, depth: Int = 0, update: String? = nil) -> TaskItem {
        TaskItem(notePath: "Harbor.md", offset: 0, raw: raw, text: String(raw.dropFirst(4)), noteTitle: "Harbor", noteModified: Date(), depth: depth, update: update)
    }

    private func look(_ task: TaskItem, room: TaskRow.Room = .wide, person: Bool = false, state: NoteMarks.TaskState? = nil, priority: Int? = nil) -> TaskLook {
        let state = state ?? task.state
        return TaskLook(words: task.words, embeds: task.embeds, state: state, priority: priority ?? task.priority, due: task.due.map { TaskLook.Due($0, done: state == .done) },
                        time: task.dueTime, person: person ? TaskLook.Person(nil) : nil, update: task.update, origin: room == .narrow ? nil : "Harbor",
                        room: room, depth: task.depth, inks: 0)
    }

    /// A row keeps its height when it is drawn instead of built: it does not
    /// jump as a click turns it into the SwiftUI row that holds the field.
    func testARowIsAsTallAsTheOneSwiftUIBuilds() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("task-face-" + UUID().uuidString)
        let store = VaultStore(vault: Vault(root: folder), id: "task-face"), session = MacSession.current ?? MacSession(), desk = TaskDesk()
        let long = "[ ] The ferry leaves the north pier at seven and every other boat waits for the tide before it follows it out of the harbor."
        let tasks = [task("[ ] Call the pier"), task(long), task(long + " [[2026-01-09]] @15:00", depth: 1), task("[ ] Call the pier", update: "The pier is closed on Monday.")]
        for shown in tasks {
            for (room, width) in [(TaskRow.Room.wide, 780), (.wide, 640), (.narrow, 420), (.card, 256)] as [(TaskRow.Room, CGFloat)] {
                for agents in [[], ["claude"]] {
                    let row = LiveTaskRow(task: shown, done: false, selected: false, editing: false, opened: false,
                                          context: TaskRow.Context(agents: agents, showsDay: true, room: room), desk: desk, source: "Harbor")
                    let host = NSHostingView(rootView: row.environment(session).environment(store).fixedSize(horizontal: false, vertical: true).frame(width: width))
                    let drawn = look(shown, room: room, person: !agents.isEmpty).drawing(width: width).height
                    XCTAssertEqual(drawn, host.fittingSize.height, accuracy: 1, "\(shown.words.prefix(20)) in \(room) at \(width), agents \(agents)")
                }
            }
        }
    }

    func testNothingInARowOverlapsOrLeavesIt() throws {
        let busy = task("[ ] The ferry leaves the north pier at seven and every other boat waits [[2026-01-09]] @15:00", update: "The pier is closed on Monday.")
        for (room, width) in [(TaskRow.Room.wide, 780), (.narrow, 420), (.card, 256)] as [(TaskRow.Room, CGFloat)] {
            let drawing = look(busy, room: room, person: true, priority: 2).drawing(width: width)
            for (index, part) in drawing.parts.enumerated() {
                XCTAssertTrue(CGRect(x: 0, y: 0, width: width, height: drawing.height).insetBy(dx: -1, dy: -1).contains(part.rect), "\(part) leaves \(room)")
                for other in drawing.parts.dropFirst(index + 1) {
                    XCTAssertFalse(part.rect.insetBy(dx: 1, dy: 1).intersects(other.rect.insetBy(dx: 1, dy: 1)), "\(part) is over \(other) in \(room)")
                }
            }
        }
    }

    /// The line through a done task runs through each line of its words, never past them.
    func testADoneTasksLineGoesThroughEachLineOfItsWords() throws {
        let long = task("[x] The ferry leaves the north pier at seven and every other boat waits for the tide before it follows it out of the harbor.")
        XCTAssertNil(look(task("[ ] Call the pier")).drawing(width: 700).strike)
        for (shown, width, lines) in [(task("[x] Call the pier"), 700, 1), (long, 420, 0)] as [(TaskItem, CGFloat, Int)] {
            let drawing = look(shown, room: .narrow).drawing(width: width), words = try XCTUnwrap(drawing.rect(of: .words))
            let strike = try XCTUnwrap(drawing.strike)
            var starts: [CGPoint] = []
            strike.applyWithBlock { if $0.pointee.type == .moveToPoint { starts.append($0.pointee.points[0]) } }
            XCTAssertEqual(starts.count, lines > 0 ? lines : Int((words.height / CardDrawing.lineHeight(MacTokens.textXs)).rounded()), shown.words)
            XCTAssertTrue(words.insetBy(dx: -1, dy: 0).contains(strike.boundingBox), "\(strike.boundingBox) in \(words)")
        }
    }

    /// Ticked, its tick and its line are whole at rest; opened again they are drawn to nothing.
    func testTheTickAndTheLineFollowTheTask() throws {
        let (view, _) = try shown(look(task("[ ] Call the pier")))
        func lines() -> [CGFloat] {
            let all = (view.layer?.sublayers ?? []).flatMap { [$0] + ($0.sublayers ?? []) }
            return all.compactMap { ($0 as? CAShapeLayer)?.strokeEnd }
        }
        XCTAssertEqual(lines(), [0, 0])
        for (raw, end) in [("[x] Call the pier", 1), ("[ ] Call the pier", 0)] as [(String, CGFloat)] {
            view.show(look(task(raw)), selected: false)
            view.layoutSubtreeIfNeeded()
            XCTAssertEqual(lines(), [end, end], raw)
        }
    }

    /// Opened again, a task is open at the click, though its line is still the ticked one until the reload.
    func testAReopenedTaskIsDrawnOpen() {
        var ticked = task("[x] Call the pier")
        ticked.checked = true
        XCTAssertEqual(TaskRow.state(of: ticked, done: true), .done)
        XCTAssertEqual(TaskRow.state(of: ticked, done: false), .todo)
        XCTAssertEqual(TaskRow.state(of: task("[/] Call the pier"), done: false), .progress)
        XCTAssertEqual(TaskRow.state(of: task("[ ] Call the pier"), done: true), .done)
    }

    func testATickInANoteEndsAsTheIcon() {
        XCTAssertEqual([TaskTick.drawn(0), TaskTick.drawn(1), TaskTick.drawn(nil)], [0, 1, 1])
        XCTAssertEqual(TaskTick.scale(0), 0.7, accuracy: 0.001)
        XCTAssertEqual(TaskTick.scale(TaskTick.duration), 1, accuracy: 0.01)
    }

    private func shown(_ look: TaskLook) throws -> (TaskFaceView, NSWindow) {
        let height = look.drawing(width: 700).height
        let view = TaskFaceView(frame: NSRect(x: 0, y: 0, width: 700, height: height))
        let window = LiveWindow.make(Color.clear, size: NSSize(width: 800, height: 300), in: self)
        window.contentView?.addSubview(view)
        view.show(look, selected: false)
        view.layoutSubtreeIfNeeded()
        return (view, window)
    }

    func testAClickTicksOpensTheNoteOrSelects() throws {
        let (view, window) = try shown(look(task("[ ] Call the pier")))
        var said: [String] = []
        view.act = TaskFace.Actions(tick: { said.append("tick") }, click: { _ in said.append("click") }, open: { said.append("open") })
        func click(_ kind: TaskDrawing.Part.Kind, release: NSPoint? = nil) throws {
            let rect = try XCTUnwrap(view.drawing?.rect(of: kind)), press = NSPoint(x: rect.midX, y: rect.midY)
            for (type, point) in [(NSEvent.EventType.leftMouseDown, press), (.leftMouseUp, release ?? press)] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                type == .leftMouseDown ? view.mouseDown(with: event) : view.mouseUp(with: event)
            }
        }
        try click(.mark); try click(.origin); try click(.words)
        XCTAssertEqual(said, ["tick", "open", "click"])
        try click(.mark, release: NSPoint(x: 400, y: 10))
        XCTAssertEqual(said.count, 3, "a press let go elsewhere does nothing")
    }

    func testVoiceOverFindsEachPartAndCanPressIt() throws {
        let (view, _) = try shown(look(task("[ ] Call the pier"), person: true))
        var ticked = false
        view.act = TaskFace.Actions(tick: { ticked = true })
        let parts = (view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        XCTAssertTrue(parts.contains { $0.accessibilityRole() == .staticText && $0.accessibilityValue() as? String == "Call the pier" })
        let box = try XCTUnwrap(parts.first { $0.accessibilityLabel() == "Complete" })
        XCTAssertTrue(box.accessibilityPerformPress() && ticked)
        XCTAssertFalse(box.accessibilityFrame().isEmpty)
    }
}
