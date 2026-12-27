import XCTest

/// The Tauri retirement gate's UI flows (scripts/tauri-retirement on master,
/// tauri-retirement.yml): each flow names the map.json capability it proves
/// and prints one `[retire-ui] {"capability","probe","ok","detail"}` line when
/// it ends, passed or failed, which clean-mac.py reads. A capability with no
/// flow counts as not proven. The flows that move a vault over from Tauri live in
/// BackupRestoreFlowUITests and TauriImportFlowUITests.
class RetirementFlowTestCase: KoreFlowTestCase {
    /// What this flow proves, set at its start.
    var proves: (capability: String, probe: String)?
    /// Further capabilities the same flow proves: a failure fails them all.
    var alsoProves: [(capability: String, probe: String)] = []
    var detail = ""
    /// Set when the runner lacks what the flow needs: the test skips (the
    /// everyday E2E run stays green) and the gate still reads it as not proven.
    var unproven = false

    override func tearDown() {
        for proven in [proves].compactMap({ $0 }) + alsoProves {
            let ok = !unproven && (testRun?.totalFailureCount ?? 1) == 0
            let line: [String: Any] = ["capability": proven.capability, "probe": proven.probe, "ok": ok,
                                       "detail": ok || unproven ? detail : "failed: \(name) \(detail)"]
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
    /// Granola from Settings > Connected apps, answered by the recorded
    /// replies (bench/connector-fixtures): Connect, Sync now, and the
    /// meeting's note lands in the vault. Readwise runs on Kore Cloud, so
    /// ReadwiseFlowUITests covers it.
    func testAConnectorRunWritesItsNote() {
        proves = ("connectors", "a connector run writes its note")
        let fixtures = ProcessInfo.processInfo.environment["KORE_FIXTURES"] ?? ""
        XCTAssertFalse(fixtures.isEmpty, "KORE_FIXTURES names the recorded connector replies")
        let app = launch(["-KoreConnectorFixtures", fixtures])
        menu(app, "Settings…")
        let apps = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Connected apps' OR value == 'Connected apps'")).firstMatch
        XCTAssertTrue(apps.waitForExistence(timeout: 10), "Settings has Connected apps")
        apps.click()
        let granola = element(app, "settings.app.granola")
        XCTAssertTrue(granola.waitForExistence(timeout: 10), "Connected apps lists Granola")
        granola.click()
        let field = app.secureTextFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Granola asks for its token")
        field.click()
        field.typeText("fixture-token")
        // The recorded meetings are from before today.
        let box = app.checkBoxes["Import past items"].firstMatch
        let past = box.exists ? box : app.switches["Import past items"].firstMatch
        XCTAssertTrue(past.exists, "it offers the past meetings")
        past.click()
        app.buttons.matching(NSPredicate(format: "label == 'Connect'")).firstMatch.click()
        let sync = app.buttons.matching(NSPredicate(format: "label == 'Sync now'")).firstMatch
        if sync.waitForExistence(timeout: 15), sync.isEnabled { sync.click() }
        shot(app, "retire-connector")
        let note = waitForNote(in: "", containing: "Move the review to Monday")
        detail = note.map { "wrote \($0.lastPathComponent)" } ?? ""
        print("[e2e] granola note: \(note?.path ?? "none")")
        XCTAssertNotNil(note, "the run wrote the meeting's note")
    }

    /// Kore Cloud both ways against the local Worker tauri-retirement.yml
    /// starts (`wrangler dev` of apps/cloud, KORE_CLOUD_URL, its owner key in
    /// KORE_CLOUD_TOKEN): a note another device pushed lands in the vault
    /// after the pairing link is pasted in Settings > Sync, and words typed
    /// into it reach Kore Cloud.
    func testKoreCloudSyncsTwoEditsBothWays() throws {
        proves = ("kore-cloud-sync", "syncs two edits through a local Kore Cloud Worker")
        let cloud = try localCloud()
        let stamp = String(Int(Date().timeIntervalSince1970))
        let path = "Cloudflow/From cloud \(stamp).md"
        let incoming = "cloudflow-in-\(stamp)", outgoing = "cloudflow-out-\(stamp)"
        // Edit 1: another device writes the note.
        try cloud.push(path, "# From cloud \(stamp)\n\n\(incoming)\n")
        let app = launch()
        try connect(app, to: cloud)
        let landed = waitForNote(in: "Cloudflow", containing: incoming, timeout: 60)
        shot(app, "retire-cloud-connected")
        XCTAssertNotNil(landed, "the note from Kore Cloud landed in the vault")
        app.typeKey(.escape, modifierFlags: [])

        // Edit 2: typed on this Mac, read back from Kore Cloud.
        add(app, outgoing, to: "From cloud \(stamp)")
        let reached = wait { try cloud.live(path).contains { $0.source.contains(outgoing) } }
        shot(app, "retire-cloud-edited")
        detail = "in \(landed != nil), out \(reached)"
        XCTAssertTrue(reached, "the words typed on this Mac reached Kore Cloud")
    }

    /// A name with an accent, on Apple's own file system: an edit stays one
    /// note in Kore Cloud, and a second copy an older app made under the other
    /// Unicode spelling comes and goes without taking the file with it.
    func testKoreCloudWithAnAccentedNameKeepsOneNote() throws {
        proves = ("kore-cloud-sync", "keeps an accented note one note, and its file")
        let cloud = try localCloud()
        let stamp = String(Int(Date().timeIntervalSince1970)), title = "Nota \(stamp) Longevit"
        let note = "Cloudflow/\(title)\u{00E0}.md", copy = "Cloudflow/\(title)a\u{0300}.md"
        let incoming = "accent-in-\(stamp)", outgoing = "accent-out-\(stamp)", older = "accent-older-\(stamp)"
        let file = vault.appendingPathComponent(note)
        func onDisk(_ words: String) -> Bool { (try? String(contentsOf: file, encoding: .utf8))?.contains(words) == true }

        try cloud.push(note, "# Accent \(stamp)\n\n\(incoming)\n")
        let app = launch()
        try connect(app, to: cloud)
        XCTAssertTrue(wait { onDisk(incoming) }, "the note landed in the vault")
        app.typeKey(.escape, modifierFlags: [])

        // Search reads a note by its heading, not by its file's name.
        add(app, outgoing, to: "Accent \(stamp)")
        XCTAssertTrue(wait { try cloud.live(note).contains { $0.source.contains(outgoing) } }, "the edit reached Kore Cloud")
        // Restarted, the app lists every file again, as macOS names it.
        app.terminate()
        app.launch()
        try cloud.push("Cloudflow/After \(stamp).md", "listed-\(stamp)\n")
        XCTAssertNotNil(waitForNote(in: "Cloudflow", containing: "listed-\(stamp)", timeout: 60), "the restarted app synced")
        sleep(10) // its uploads follow the download
        let rows = try cloud.live(note)
        XCTAssertEqual(rows.map { Array($0.path.utf8) }, [Array(note.utf8)], "one note in Kore Cloud, spelled as it was")

        // An older app sends the second copy. A Kore Cloud that converts names makes none.
        try cloud.push(copy, "# Accent \(stamp)\n\n\(incoming)\n\(outgoing)\n\(older)\n")
        if let second = try cloud.live(note).first(where: { !$0.path.utf8.elementsEqual(note.utf8) }) {
            XCTAssertTrue(wait { onDisk(older) }, "what the copy says joins the note")
            try cloud.push(copy, nil, over: second.version)
            try cloud.push("Cloudflow/Deleted \(stamp).md", "gone-\(stamp)\n")
            XCTAssertNotNil(waitForNote(in: "Cloudflow", containing: "gone-\(stamp)", timeout: 60), "the deletion was synced")
            sleep(5)
        }
        shot(app, "retire-cloud-accent")
        XCTAssertTrue(onDisk(incoming) && onDisk(outgoing), "the file is still there, with its edit")
        XCTAssertEqual(try cloud.live(note).map { Array($0.path.utf8) }, [Array(note.utf8)], "and one note in Kore Cloud")
        detail = "one note, copy \(onDisk(older) ? "merged and deleted" : "refused")"
    }

    private func localCloud() throws -> OwnerCloud {
        let env = ProcessInfo.processInfo.environment
        let base = env["KORE_CLOUD_URL"] ?? "", key = env["KORE_CLOUD_TOKEN"] ?? ""
        guard !base.isEmpty, !key.isEmpty else {
            unproven = true
            detail = "KORE_CLOUD_URL and KORE_CLOUD_TOKEN are unset: no local Worker on this runner"
            throw XCTSkip(detail)
        }
        return OwnerCloud(base: base, key: key)
    }

    private func openSync(_ app: XCUIApplication) {
        menu(app, "Settings…")
        let sync = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Sync' OR value == 'Sync'")).firstMatch
        XCTAssertTrue(sync.waitForExistence(timeout: 10), "Settings opens")
        sync.click()
    }

    /// Pastes a pairing link in Settings > Sync, and disconnects when the flow
    /// ends: the key kept in the keychain would stop the next build of Kore on
    /// this Mac at a password prompt.
    private func connect(_ app: XCUIApplication, to cloud: OwnerCloud) throws {
        openSync(app)
        let pair = app.buttons["Use a pairing link"].firstMatch
        XCTAssertTrue(pair.waitForExistence(timeout: 10), "Settings offers a pairing link")
        // Under the card's edge a click lands outside Settings and closes it.
        reveal(app, pair)
        pair.click()
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'kore://pair'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the field for the link opens")
        reveal(app, field)
        field.click()
        app.typeText(try cloud.pairingLink())
        shot(app, "retire-cloud-link")
        let connect = app.buttons.matching(NSPredicate(format: "label == 'Connect'")).firstMatch
        XCTAssertTrue(connect.waitForExistence(timeout: 5), "Settings is still open, with Connect beside the link")
        connect.click()
        addTeardownBlock { @MainActor in
            app.terminate()
            app.launch()
            self.openSync(app)
            let leave = app.buttons["Disconnect"].firstMatch
            XCTAssertTrue(leave.waitForExistence(timeout: 10), "Settings has Disconnect")
            self.reveal(app, leave)
            leave.click()
            XCTAssertTrue(pair.waitForExistence(timeout: 10), "and offers a pairing link again")
            app.terminate()
        }
    }

    /// Opens the note Quick Open finds for `query` and types `words` at its end.
    private func add(_ app: XCUIApplication, _ words: String, to query: String) {
        quickOpen(app, query)
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15), "the note opens")
        editor.click()
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("\n\(words)")
    }

    private func wait(_ happened: () throws -> Bool) -> Bool {
        let end = Date().addingTimeInterval(60)
        repeat {
            if (try? happened()) == true { return true }
            sleep(2)
        } while Date() < end
        return false
    }
}

/// Kore Cloud as its owner sees it (owner key): the test's other device.
private struct OwnerCloud {
    let base: String
    let key: String

    private func call(_ method: String, _ path: String, _ body: [String: Any]? = nil) throws -> Data {
        var request = URLRequest(url: URL(string: base + path)!, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue("Bearer \(key)", forHTTPHeaderField: "authorization")
        request.setValue("retirement-flow", forHTTPHeaderField: "x-kore-client")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "content-type")
        }
        var out: Result<Data, Error> = .failure(URLError(.timedOut))
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let error { out = .failure(error) } else if (200..<300).contains(status) { out = .success(data ?? Data()) } else {
                out = .failure(NSError(domain: "kore-cloud", code: status, userInfo: [NSLocalizedDescriptionKey: "\(method) \(path): \(status) \(String(decoding: data ?? Data(), as: UTF8.self))"]))
            }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 25)
        return try out.get()
    }

    /// Writes `path` over `version`; a nil `source` deletes it.
    func push(_ path: String, _ source: String?, over version: Int = 0) throws {
        _ = try call("POST", "/sync/push", ["writes": [["path": path, "source": source ?? NSNull(), "baseVersion": version] as [String: Any]]])
    }

    /// `kore://pair?url=…&code=…`, as Settings > Sync takes it.
    func pairingLink() throws -> String {
        let answer = try JSONSerialization.jsonObject(with: try call("POST", "/devices/pair")) as? [String: Any]
        let code = try XCTUnwrap(answer?["code"] as? String, "a pairing code")
        var link = URLComponents()
        link.scheme = "kore"
        link.host = "pair"
        link.queryItems = [URLQueryItem(name: "url", value: base), URLQueryItem(name: "code", value: code)]
        return try XCTUnwrap(link.string)
    }

    /// The live notes Kore Cloud holds for the file at `path`: two when both
    /// Unicode spellings of its name have one, which Swift's == takes for equal.
    func live(_ path: String) throws -> [(path: String, source: String, version: Int)] {
        var since = 0, found: [[UInt8]: (path: String, source: String, version: Int)] = [:]
        while true {
            let page = try JSONSerialization.jsonObject(with: try call("GET", "/sync/changes?since=\(since)&limit=200")) as? [String: Any]
            for change in page?["changes"] as? [[String: Any]] ?? [] {
                guard let name = change["path"] as? String, name == path else { continue }
                found[Array(name.utf8)] = (change["source"] as? String).map { (name, $0, change["version"] as? Int ?? 0) }
            }
            guard page?["more"] as? Bool == true, let cursor = page?["cursor"] as? Int else { return Array(found.values) }
            since = cursor
        }
    }
}
