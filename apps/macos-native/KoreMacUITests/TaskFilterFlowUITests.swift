import XCTest

/// The Tasks page's filter menu on the real app: it opens with a click, a
/// pick turns a filter on, and Clear filters takes it off.
final class TaskFilterFlowUITests: KoreFlowTestCase {
    func testTheFilterMenuPicksAFilterAndClearsIt() {
        let app = launch()
        menu(app, "Tasks")
        let filters = named(app, "Task filters")
        XCTAssertTrue(filters.waitForExistence(timeout: 15), "Tasks has its filter menu")
        pick(app, "Show archived tasks", from: filters)
        // Clear filters is offered only while a filter is on.
        pick(app, "Clear filters", from: filters)
        shot(app, "task-filters-cleared")
    }
}
