import XCTest

/// The Tauri retirement gate's UI flows (scripts/tauri-retirement on master,
/// tauri-retirement.yml): each flow names the map.json capability it proves
/// and prints one `[retire-ui] {"capability","probe","ok","detail"}` line when
/// it ends, passed or failed, which clean-mac.py reads. A capability with no
/// flow here counts as not proven. Backup restore, settings import and chat
/// history import join as their threads land on the Mac owner branch.
class RetirementFlowTestCase: KoreFlowTestCase {
    /// What this flow proves, set at its start.
    var proves: (capability: String, probe: String)?
    var detail = ""
    /// Set when the runner lacks what the flow needs: the test skips (the
    /// everyday E2E run stays green) and the gate still reads it as not proven.
    var unproven = false

    override func tearDown() {
        if let proves {
            let ok = !unproven && (testRun?.totalFailureCount ?? 1) == 0
            let line: [String: Any] = ["capability": proves.capability, "probe": proves.probe, "ok": ok,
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

    /// Kore Cloud both ways against the local Worker tauri-retirement.yml
    /// starts (`wrangler dev` of apps/cloud, KORE_CLOUD_URL, its owner key in
    /// KORE_CLOUD_TOKEN): a note another device pushed lands in the vault
    /// after the pairing link is pasted in Settings > Sync, and words typed
    /// into it reach Kore Cloud.
    func testKoreCloudSyncsTwoEditsBothWays() throws {
        proves = ("kore-cloud-sync", "syncs two edits through a local Kore Cloud Worker")
        let env = ProcessInfo.processInfo.environment
        let base = env["KORE_CLOUD_URL"] ?? "", key = env["KORE_CLOUD_TOKEN"] ?? ""
        guard !base.isEmpty, !key.isEmpty else {
            unproven = true
            detail = "KORE_CLOUD_URL and KORE_CLOUD_TOKEN are unset: no local Worker on this runner"
            throw XCTSkip(detail)
        }
        let cloud = OwnerCloud(base: base, key: key)
        let stamp = String(Int(Date().timeIntervalSince1970))
        let path = "Cloudflow/From cloud \(stamp).md"
        let incoming = "cloudflow-in-\(stamp)", outgoing = "cloudflow-out-\(stamp)"
        // Edit 1: another device writes the note.
        try cloud.push(path, "# From cloud \(stamp)\n\n\(incoming)\n")
        let link = try cloud.pairingLink()

        let app = launch()
        menu(app, "Settings…")
        let sync = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Sync' OR value == 'Sync'")).firstMatch
        XCTAssertTrue(sync.waitForExistence(timeout: 10), "Settings opens")
        sync.click()
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'kore://pair'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Sync offers the pairing link field")
        field.click()
        field.typeText(link)
        app.buttons.matching(NSPredicate(format: "label == 'Connect'")).firstMatch.click()
        let landed = waitForNote(in: "Cloudflow", containing: incoming, timeout: 60)
        shot(app, "retire-cloud-connected")
        XCTAssertNotNil(landed, "the note from Kore Cloud landed in the vault")
        app.typeKey(.escape, modifierFlags: [])

        // Edit 2: typed on this Mac, read back from Kore Cloud.
        quickOpen(app, "From cloud \(stamp)")
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15), "the note opens")
        editor.click()
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("\n\(outgoing)")
        let end = Date().addingTimeInterval(60)
        var reached = false
        while !reached, Date() < end {
            reached = (try? cloud.source(of: path))??.contains(outgoing) == true
            if !reached { sleep(2) }
        }
        shot(app, "retire-cloud-edited")
        detail = "in \(landed != nil), out \(reached)"
        XCTAssertTrue(reached, "the words typed on this Mac reached Kore Cloud")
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

    func push(_ path: String, _ source: String) throws {
        _ = try call("POST", "/sync/push", ["writes": [["path": path, "source": source, "baseVersion": 0]]])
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

    /// The note's newest text on Kore Cloud, nil while it has none.
    func source(of path: String) throws -> String? {
        var since = 0, found: String?
        while true {
            let page = try JSONSerialization.jsonObject(with: try call("GET", "/sync/changes?since=\(since)&limit=200")) as? [String: Any]
            for change in page?["changes"] as? [[String: Any]] ?? [] where change["path"] as? String == path {
                found = change["source"] as? String
            }
            guard page?["more"] as? Bool == true, let cursor = page?["cursor"] as? Int else { return found }
            since = cursor
        }
    }
}
