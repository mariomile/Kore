import XCTest

/// Linux's XCTest names no steps: the step runs all the same.
enum XCTContext {
    static func runActivity<Result>(named name: String, block: (Void) throws -> Result) rethrows -> Result {
        try block(())
    }
}
