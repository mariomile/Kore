import XCTest

/// The Tauri retirement gate's UI flows (scripts/tauri-retirement on master,
/// tauri-retirement.yml): each flow names the map.json capability it proves
/// and prints one `[retire-ui] {"capability","probe","ok","detail"}` line when
/// it ends, passed or failed, which clean-mac.py reads. A capability with no
/// flow here counts as not proven. Backup restore, settings import and chat
/// history import join as their threads land on the Mac owner branch;
/// Kore Cloud sync needs a local Worker on the runner first.
class RetirementFlowTestCase: KoreFlowTestCase {
    /// What this flow proves, set at its start.
    var proves: (capability: String, probe: String)?
    var detail = ""

    override func tearDown() {
        if let proves {
            let ok = (testRun?.totalFailureCount ?? 1) == 0
            let line: [String: Any] = ["capability": proves.capability, "probe": proves.probe, "ok": ok,
                                       "detail": ok ? detail : "failed: \(name) \(detail)"]
            if let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]),
               let json = String(data: data, encoding: .utf8) {
                print("[retire-ui] \(json)")
            }
        }
        super.tearDown()
    }

    var vault: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "") }

    /// The first note under `folder` whose text holds `words`, within `timeout`.
    func waitForNote(in folder: String, containing words: String, timeout: TimeInterval = 30) -> URL? {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            let root = vault.appendingPathComponent(folder)
            let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
            while let url = walker?.nextObject() as? URL {
                if url.pathExtension == "md", let text = try? String(contentsOf: url, encoding: .utf8), text.contains(words) { return url }
            }
            usleep(500_000)
        } while Date() < end
        return nil
    }
}

final class RetirementFlowUITests: RetirementFlowTestCase {
    /// Readwise from Settings > Connected apps, answered by the recorded
    /// replies (bench/connector-fixtures): Connect, Sync now, and the book's
    /// note lands in the vault's Readwise folder.
    func testAConnectorRunWritesItsNote() {
        proves = ("connectors", "a connector run writes its note")
        let fixtures = ProcessInfo.processInfo.environment["KORE_FIXTURES"] ?? ""
        XCTAssertFalse(fixtures.isEmpty, "KORE_FIXTURES names the recorded connector replies")
        let app = launch(["-KoreConnectorFixtures", fixtures])
        menu(app, "Settings…")
        let apps = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Connected apps' OR value == 'Connected apps'")).firstMatch
        XCTAssertTrue(apps.waitForExistence(timeout: 10), "Settings has Connected apps")
        apps.click()
        let readwise = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Readwise'")).firstMatch
        XCTAssertTrue(readwise.waitForExistence(timeout: 10), "Connected apps lists Readwise")
        readwise.click()
        let field = app.secureTextFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Readwise asks for its token")
        field.click()
        field.typeText("fixture-token")
        app.buttons.matching(NSPredicate(format: "label == 'Connect'")).firstMatch.click()
        let sync = app.buttons.matching(NSPredicate(format: "label == 'Sync now'")).firstMatch
        if sync.waitForExistence(timeout: 15) { sync.click() }
        shot(app, "retire-connector")
        let note = waitForNote(in: "Readwise", containing: "Atomic Habits")
        detail = note.map { "wrote \($0.lastPathComponent)" } ?? ""
        print("[e2e] readwise note: \(note?.path ?? "none")")
        XCTAssertNotNil(note, "the run wrote the book's note under Readwise/")
    }
}
