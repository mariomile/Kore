import AppKit
import QuartzCore
import SwiftUI
import XCTest
@testable import Kore_Native

/// What a note's properties add to opening it: the panel made, laid out and
/// drawn for the first time, all in one turn of the main thread.
@MainActor final class PropertyPanelSpeedTests: XCTestCase {
    func testTenTextPropertiesOpenWithinANotesOpening() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let fields = (1...10).map { "berth\($0): North quay, beside crane \($0)\n" }.joined()
        let text = "---\n\(fields)---\n"
        try text.write(to: root.appendingPathComponent("Log.md"), atomically: true, encoding: .utf8)
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.loadOrganization()
        let session = MacSession.current ?? MacSession()

        var times: [Double] = []
        for _ in 0..<12 {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 672, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSView()
            window.orderFrontRegardless()
            let start = CACurrentMediaTime()
            let host = NSHostingView(rootView: NoteProperties(path: "Log.md", text: text).environment(store).environment(session))
            host.frame = NSRect(x: 0, y: 0, width: 672, height: 400)
            window.contentView?.addSubview(host)
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
            times.append((CACurrentMediaTime() - start) * 1000)
            window.close()
            try await Task.sleep(for: .milliseconds(50))
        }
        // The first one loads the fonts and the frameworks; after it, the
        // fastest: a pause from elsewhere on the machine only ever adds.
        let rest = times.dropFirst().sorted()
        print("Executed rows open: first \(times[0]) ms, fastest \(rest[0]) ms, median \(rest[rest.count / 2]) ms")
        // A Debug build on a shared Mac: this catches a panel that costs a
        // whole opening. The budgets are held on the release build (ci/frame-gate.mjs).
        XCTAssertLessThan(rest[0], 100)
    }
}
