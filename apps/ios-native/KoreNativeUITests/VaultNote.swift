import XCTest

extension XCTestCase {
    /// Writes a file of the vault for this test alone, or takes it away with nil:
    /// the next test finds what was there before.
    func put(_ text: String?, at path: String) {
        let files = FileManager.default
        func set(_ data: Data?) {
            guard let data else { try? files.removeItem(atPath: path); return }
            try? files.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            XCTAssertTrue(files.createFile(atPath: path, contents: data), "wrote \(path)")
        }
        let before = files.contents(atPath: path)
        // A failed check skips `defer`, never a teardown block. The app goes
        // first: it saves what it holds a moment after a key.
        addTeardownBlock {
            XCUIApplication().terminate()
            set(before)
        }
        set(text.map { Data($0.utf8) })
    }
}
