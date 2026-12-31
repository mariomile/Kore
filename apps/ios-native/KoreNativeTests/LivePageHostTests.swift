import Network
import PDFKit
import WebKit
import XCTest
@testable import Kore_Native

/// The live page's web view as the app opens it, with every lock on. The same
/// tests run in the Mac app and in the iPhone's (macos-native/project.yml).
@MainActor final class LivePageHostTests: XCTestCase {
    private var stage: Stage!

    override func setUp() async throws { stage = try Stage() }
    override func tearDown() async throws { stage.close(); stage = nil }

    private let people = ["People/Ada.md": PageVault.person("Ada"), "People/Leo.md": PageVault.person("Leo")]
    private func page(_ script: String, reads: String = #"{"types":["person"]}"#, changes: String = "{}") -> String {
        #"<!doctype html><meta name="kore:page" content='{"name":"Test","reads":\#(reads),"changes":\#(changes)}'><title>none</title><h1>Test</h1><script>\#(script)</script>"#
    }
    private let titles = "const draw = async () => { document.title = (await kore.notes({ type: 'person' })).items.map((note) => note.title).join(' ') }; kore.onchange = draw; draw()"

    // MARK: What it reads

    func testAPageDrawsItsNotesAndFollowsThem() async throws {
        let vault = try PageVault(people), host = try stage.open(page(titles), in: vault)
        await until("the page shows both people") { await host.title == "Ada Leo" && host.phase == .shown }

        try vault.write("People/Zoe.md", PageVault.person("Zoe"))
        host.notesChanged()
        await until("a new person arrives by itself") { await host.title == "Ada Leo Zoe" }

        try vault.write("People/Leo.md", PageVault.person("Leo", "private: true\n"))
        await until("one made private leaves") { host.notesChanged(); return await host.title == "Ada Zoe" }
        XCTAssertNil(host.failure)
    }

    func testAPageThatFailsSaysSoAndIsNotKeptAsAGoodVersion() async throws {
        let vault = try PageVault(people), good = page(titles), bad = page("kore.notes({ type: 'nothing-like-it' })", reads: #"{"types":["nothing-like-it"]}"#)
        let host = try stage.open(good, in: vault)
        await until("a page that works is kept", every: 1) { host.beat(); return stage.memory.version(before: bad) == good }

        let broken = try stage.open(bad, in: vault)
        await until("its error shows") { broken.failure != nil }
        XCTAssertEqual(broken.failure?.isRefusal, true)
        for _ in 0..<3 { broken.beat(); try await Task.sleep(for: .milliseconds(200)) }
        XCTAssertEqual(stage.memory.version(before: bad), good)
        XCTAssertNil(stage.memory.version(before: good), "the broken one is nothing to go back to")
    }

    func testAnErrorIsToldInItsOwnWordsAndWithItsLine() async throws {
        let host = try stage.open("<!doctype html>\n" + page("\ndrawTheRest()", reads: #"{"daily":true}"#), in: try PageVault([:]))
        await until("its error shows") { host.failure != nil }
        XCTAssertEqual(host.failure?.message.contains("drawTheRest"), true, "\(String(describing: host.failure))")
        XCTAssertEqual(host.failure?.line, 3)
    }

    // MARK: What it cannot do

    func testANoteOpensOnlyFromARealHand() async throws {
        let vault = try PageVault(people)
        let host = try stage.open(page("""
            const go = () => kore.open('People/Ada.md').then(() => document.title = 'opened', (error) => document.title = 'refused')
            addEventListener('click', go); document.querySelector('h1').click(); dispatchEvent(new KeyboardEvent('keydown', { key: 'a' }))
            """), in: vault)
        var shown: [String] = []
        host.show = { path, _, _ in shown.append(path); return true }
        await until("the page's own click is refused") { await host.title == "refused" }
        XCTAssertEqual(shown, [])
        XCTAssertNil(host.failure)
    }

    /// It draws its buttons once it may act; then one press makes one change,
    /// and a script by itself none.
    func testANoteChangesOnlyFromARealHandOncePerPress() async throws {
        let vault = try PageVault(["People/Ada.md": PageVault.person("Ada") + "\n- [ ] Call Ada\n"])
        let html = page("""
            const press = async () => {
              const { items: [task] } = await kore.tasks({ type: 'person' })
              document.title = (await Promise.all([1, 2].map(() => kore.tick(task.id).catch(() => 'refused')))).join(' ')
            }
            const draw = () => { document.querySelector('h1').textContent = kore.acts ? 'acts' : 'reads' }
            kore.onchange = draw; draw(); addEventListener('press', press)
            """, changes: #"{"tasks":true}"#)
        let host = try stage.open(html, in: vault)
        await until("it reads") { await host.heading == "reads" && host.phase == .shown }
        // What a real tap sends, from where the page cannot.
        func press(byHand: Bool) {
            let hand = "webkit.messageHandlers.hand.postMessage({ begins: true, isTouch: true, box: [10, 20, 30, 40] });"
            host.measure((byHand ? hand : "") + "dispatchEvent(new Event('press'))") { _ in }
        }
        var acts: [LivePageAct] = []
        press(byHand: true)
        await until("nothing changes before the person says so") { await host.title == "false false" }

        host.act = { acts.append($0); return true }
        await until("the page hears that it may act") { await host.heading == "acts" }
        press(byHand: true)
        await until("one press, one change") { await host.title == "true refused" }
        XCTAssertEqual(acts.count, 1)
        XCTAssertEqual(host.touchedBox, CGRect(x: 10, y: 20, width: 30, height: 40))
        try await Task.sleep(for: .seconds(1.1))
        press(byHand: false)
        await until("the page's own press is refused") { await host.title == "refused refused" }
        XCTAssertEqual(acts.count, 1)
        host.act = nil
        await until("and that it no longer may") { await host.heading == "reads" }
        XCTAssertNil(host.failure)
    }

    /// Every way out we know, against a listener on this machine: first a web
    /// view with no locks, which must be heard, then the page as Kore opens
    /// it, against a listener of its own (WebRTC goes on calling for a while).
    func testNothingLeavesThePage() async throws {
        let probe = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../ci/live-page-network/probe.html"), encoding: .utf8)
        let leaving = try XCTUnwrap(probe.range(of: "const leaving = {")).upperBound
        let ways = ["all"] + probe[leaving...].matches(of: #/\n *'?([\w-]+)'?: \(\) =>/#).map { String($0.1) }
        XCTAssertEqual(ways.count, 11, "\(ways)")
        func pages(_ ear: Ear) -> [String] {
            ways.map { probe.replacingOccurrences(of: "{{PORT}}", with: "\(ear.port)").replacingOccurrences(of: "{{WAY}}", with: $0) }
        }

        let ear = try await Ear()
        var open = pages(ear).map { html in
            let view = WKWebView(frame: stage.frame, configuration: { $0.websiteDataStore = .nonPersistent(); return $0 }(WKWebViewConfiguration()))
            stage.add(view)
            view.loadHTMLString(html, baseURL: URL(string: "http://127.0.0.1:\(ear.port)/"))
            return view
        }
        // A runner's simulator can take its time.
        await until("the probe and the listener work", within: 60) { ear.heard.count > 25 }
        let heard = ear.heard
        print("[live-page] no locks: \(heard.count) ways reach the listener: \(heard.sorted().joined(separator: ", "))")
        open.forEach { $0.stopLoading(); $0.removeFromSuperview() }
        open = []

        let vault = try PageVault(people), quiet = try await Ear()
        let hosts = try pages(quiet).map { try stage.open($0, in: vault) }
        await until("the page tried every way", within: 60) { await hosts[0].text.hasPrefix("Tried 5") }
        try await Task.sleep(for: .seconds(6))
        XCTAssertEqual(quiet.heard, [], "nothing reached the listener")
        let peers = await hosts[0].peers
        XCTAssertEqual(peers, "undefined undefined", "WebRTC is off, in a frame of the page too")
        // `#x` is a place in the page, not a way out of it.
        for host in hosts { XCTAssertEqual(host.view.url?.absoluteString.prefix { $0 != "#" }, host.url.absoluteString[...], "the page went nowhere") }
        stage.clear()
        await nothingRunsOn()
    }

    // MARK: Tried before it is kept

    private func trial(_ html: String, _ vault: PageVault) async throws -> LivePageFindings {
        guard case .live(let manifest) = LivePageFile(html: html) else { throw XCTSkip("not a page") }
        return await LivePageTrial.run(html, manifest, root: vault.root, index: vault.index)
    }

    /// Out of any window, as in the chat, over the vault and over nothing.
    func testAPageIsTriedOutOfSight() async throws {
        let ago = { (days: Double) in NoteTemplates.isoDay(Date(timeIntervalSinceNow: -days * 86_400)) }
        let vault = try PageVault([
            "Projects/Booking flow.md": "---\ntags: [type/project]\n---\n# Booking flow\n\n- [ ] Tell Leo the price\n",
            "Meetings/One.md": PageVault.meeting(ago(60), "One", "Booking flow moves."),
            "Meetings/Two.md": PageVault.meeting(ago(40), "Two", "Booking flow waits."),
        ])
        let start = Date(), found = try await trial(LivePageGuide.example(), vault)
        print("[live-page] a trial takes \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        XCTAssertEqual(found.problems, [])
        XCTAssertTrue(found.shown.contains("Next: Tell Leo the price"), found.shown)
        XCTAssertEqual(found.full.summary?.rows.map(\.title), ["Booking flow"])
        XCTAssertTrue(found.empty.lines.contains("You are up to date with every project."), "\(found.empty.lines)")
    }

    func testATrialSaysWhatIsWrong() async throws {
        let vault = try PageVault(people)
        async let fails = trial(page("drawTheRest()"), vault).problems
        async let loops = trial(page("setTimeout(() => { for (;;) {} }, 20)"), vault).problems
        async let wide = trial(page("kore.notes({ type: 'person' }).then(() => kore.summary('Two'))").replacingOccurrences(of: "<h1>", with: "<h1 style='width:900px'>"), vault).problems
        let (failing, looping, overflowing) = try await (fails, loops, wide)
        XCTAssertTrue(failing.contains { $0.contains("drawTheRest") }, "\(failing)")
        XCTAssertTrue(looping.contains { $0.contains("never") }, "\(looping)")
        XCTAssertTrue(overflowing.contains { $0.contains("points past the side") }, "\(overflowing)")
        await nothingRunsOn()
    }

    // MARK: When it goes wrong

    func testAPageStuckInALoopIsLetGo() async throws {
        let vault = try PageVault(people), seat = stage.seat(page("setTimeout(() => { for (;;) {} }, 50)"), in: vault)
        seat.resume()
        weak let view = seat.host?.view
        XCTAssertNotNil(view)
        if let view { stage.add(view) }
        await until("Kore stops it", within: 40, every: 1) { seat.host?.beat(); return seat.isStopped }
        XCTAssertNil(seat.host)
        stage.clear()
        await until("its web view is gone, and the loop with it", within: 40) { view == nil }
        await nothingRunsOn()

        seat.change(html: page(titles), manifest: seat.manifest)
        XCTAssertFalse(seat.isStopped, "a corrected page gets its chance")
    }

    /// Looked at before it began, as on a device with much else to do.
    func testAPageSlowToOpenIsNotTakenForStuck() async throws {
        let vault = try PageVault(people), host = try stage.open(page(titles), in: vault)
        for _ in 0..<8 { host.beat() }
        XCTAssertFalse(host.hasBegun)
        XCTAssertEqual(host.phase, .opening)
        await until("it opens all the same") { await host.title == "Ada Leo" && host.phase == .shown }
    }

    func testAPageThatNeverStopsAskingIsLetGo() async throws {
        let vault = try PageVault(people)
        // More at once than Kore takes, so that some are always turned down
        // and some always wait for their answer.
        let seat = stage.seat(page("const go = () => kore.notes({ type: 'person' }).then(go, go); for (let one = 0; one < 40; one++) go()"), in: vault)
        seat.resume()
        weak let view = seat.host?.view
        XCTAssertNotNil(view)
        if let view { stage.add(view) }
        await until("Kore stops it", within: 40, every: 1) { seat.host?.beat(); return seat.isStopped }
        stage.clear()
        await until("its web view is gone, and its questions with it", within: 40) { view == nil }
        await nothingRunsOn()
    }

    func testAPageWhoseProcessEndsWaitsToBeOpenedAgain() async throws {
        let vault = try PageVault(people), seat = stage.seat(page(titles), in: vault)
        seat.resume()
        let host = try XCTUnwrap(seat.host)
        host.webViewWebContentProcessDidTerminate(host.view)
        XCTAssertTrue(seat.isStopped)
        XCTAssertNil(seat.host)
        seat.resume()
        XCTAssertFalse(seat.isStopped)
        XCTAssertNotNil(seat.host)
    }

    /// Its web process never comes: no turn of the main thread passes here.
    func testAPageThatNeverBeginsIsWaitedForAndThenSaysSo() async throws {
        let vault = try PageVault(people), seat = stage.seat(page(titles), in: vault)
        seat.resume()
        let first = try XCTUnwrap(seat.host)
        for _ in 0..<14 { seat.look() }
        XCTAssertTrue(seat.host === first, "a slow start is waited for, not started over")
        XCTAssertNil(seat.pause)
        seat.look()
        XCTAssertTrue(seat.isStopped)
        XCTAssertEqual(seat.pause?.action, "Reload", "and in the end the person can")

        seat.resume()
        let last = try XCTUnwrap(seat.host)
        stage.add(last.view)
        for _ in 0..<14 { seat.look() }
        await until("it opens after all") { await last.title == "Ada Leo" && last.phase == .shown }
        for _ in 0..<2 { seat.look() }
        XCTAssertTrue(seat.host === last, "one that began is left alone")
    }

    // MARK: Its place in the app

    func testAPageAsksBeforeItReadsAndAgainWhenItWantsMore() async throws {
        let vault = try PageVault(people), seat = stage.seat(page(titles), in: vault)
        seat.seen(true, width: 400)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNil(seat.host, "no page runs before the person says so")
        seat.resume()
        XCTAssertNotNil(seat.host)
        XCTAssertTrue(stage.seat(page(titles), in: vault).isAllowed, "asked once on a device")

        let wider = page(titles, reads: #"{"types":["person"],"daily":true}"#)
        guard case .live(let manifest) = LivePageFile(html: wider) else { return XCTFail() }
        seat.change(html: wider, manifest: manifest)
        XCTAssertFalse(seat.isAllowed)
        XCTAssertNil(seat.host)
    }

    func testAChangeMadeOutOfSightIsThereOnTheWayBack() async throws {
        let vault = try PageVault(people), seat = stage.seat(page(titles), in: vault)
        seat.resume()
        let host = try XCTUnwrap(seat.host)
        stage.add(host.view)
        seat.seen(true, width: 400)
        await until("the page shows both people") { await host.title == "Ada Leo" && host.phase == .shown }
        seat.seen(false, width: 0)
        // A look at the notes begun while it was seen may still be under way,
        // and would find Zoe: it lasts a second.
        try await Task.sleep(for: .milliseconds(1_500))
        try vault.write("People/Zoe.md", PageVault.person("Zoe"))
        seat.notesChanged()
        try await Task.sleep(for: .seconds(1))
        let hidden = await host.title
        XCTAssertEqual(hidden, "Ada Leo", "out of sight it is left alone")
        seat.seen(true, width: 400)
        await until("Zoe is there") { await host.title == "Ada Leo Zoe" }
    }

    func testItsPictureShowsNextTimeUnlessANoteWasMadePrivate() async throws {
        let vault = try PageVault(people), host = try stage.open(page(titles), in: vault)
        let width = Int(stage.frame.width)
        await until("a picture is kept", within: 30, every: 1) { host.beat(); return await host.lastPicture(width: width) != nil }
        let another = await host.lastPicture(width: width + 1)
        XCTAssertNil(another, "drawn at another width")
        try vault.write("People/Leo.md", PageVault.person("Leo", "private: true\n"))
        let after = await host.lastPicture(width: width)
        XCTAssertNil(after, "Leo may be in it")
    }

    // MARK: Its files

    /// Taller than any screen, with a row for each person, a part that is
    /// closed, a box that scrolls and a red picture at the very end.
    private func long(rows: Int = 90) -> String {
        page("""
            const canvas = document.createElement('canvas')
            canvas.width = canvas.height = 60
            Object.assign(canvas.getContext('2d'), { fillStyle: '#f00' }).fillRect(0, 0, 60, 60)
            const draw = async () => {
              const { items } = await kore.notes({ type: 'person' })
              document.querySelector('main').innerHTML = items.map((note) => `<p data-id="${note.id}">${note.title}</p>`).join('') + '<p style="height:40px">Row</p>'.repeat(\(rows))
                + '<details><summary>More</summary>Closed words</details><div style="height:50px;overflow:auto"><p style="height:400px">Top</p>Scrolled words</div><p>Last words</p><img width="60" height="60" src="' + canvas.toDataURL() + '">'
            }
            kore.onchange = draw
            draw()
            """).replacingOccurrences(of: "<h1>Test</h1>", with: "<h1>Test</h1><main></main>")
    }

    private func file(_ format: LivePageFormat, of seat: LivePageSeat) async throws -> URL {
        let ink: (LivePageFrame.Theme.Ink) -> LivePageFrame.Theme.Parts = { $0 == .surface ? (1, 1, 1, 1) : (0, 0, 0, 1) }
        let began = Date()
        defer { print("[live-page] a file as \(format) took \(String(format: "%.2f", Date().timeIntervalSince(began))) s") }
        return try await seat.file(format, light: .init(isDark: false, size: 15, color: ink), dark: .init(isDark: true, size: 15, color: ink))
    }

    private func open(_ seat: LivePageSeat) async throws -> LivePageHost {
        seat.resume()
        seat.seen(true, width: 400)
        let host = try XCTUnwrap(seat.host)
        stage.add(host.view)
        await until("the page can be sent") { seat.sharing == .ready(isTooLong: false) }
        return host
    }

    func testAPageIsSentWholeInEachOfItsForms() async throws {
        let seat = stage.seat(long(), in: try PageVault(people))
        let host = try await open(seat)
        // Less than the view where the Mac always shows its scroll bars.
        let width = await withCheckedContinuation { (done: CheckedContinuation<Double, Never>) in host.measure("document.documentElement.clientWidth") { done.resume(returning: $0 as? Double ?? 0) } }
        XCTAssertEqual(width, 400, accuracy: 20)

        let sheet = try await file(.pdf, of: seat), paper = try XCTUnwrap(PDFDocument(url: sheet))
        XCTAssertEqual(sheet.lastPathComponent, "Test.pdf")
        XCTAssertEqual(paper.pageCount, 1, "one long sheet")
        let words = try XCTUnwrap(paper.string), box = try XCTUnwrap(paper.page(at: 0)).bounds(for: .mediaBox)
        for word in ["Ada", "Leo", "Scrolled words", "Last words", "Snapshot from Kore"] { XCTAssertTrue(words.contains(word), "\(word) in \(words.suffix(200))") }
        XCTAssertFalse(words.contains("Closed words"), "what is closed is not in the file")
        XCTAssertEqual(box.width, width, accuracy: 1, "as wide as it lay on the screen")
        XCTAssertGreaterThan(box.height, 4000, "below the screen too")

        let image = try await file(.image, of: seat), picture = try XCTUnwrap(LivePagePicture.image(Data(contentsOf: image)))
        XCTAssertEqual(CGFloat(picture.width), box.width * 3, accuracy: 2)
        XCTAssertEqual(CGFloat(picture.height), box.height * 3, accuracy: 3)
        XCTAssertGreaterThan(redRows(in: picture), 150, "its own pictures are drawn, down to the last")

        let web = try String(contentsOf: try await file(.web, of: seat), encoding: .utf8)
        XCTAssertEqual(LivePageFile(html: web), .sealed, "it knows nothing of any vault")
        for word in ["<script", "People/Ada", "data-id", "Closed words"] { XCTAssertFalse(web.contains(word), word) }
        XCTAssertTrue(web.contains("Last words"))
    }

    /// How many of a picture's rows have red in their first dots.
    private func redRows(in picture: CGImage) -> Int {
        let width = 200
        guard let context = CGContext(data: nil, width: width, height: picture.height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return 0 }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        guard let dots = context.data?.bindMemory(to: UInt8.self, capacity: width * picture.height * 4) else { return 0 }
        return (0..<picture.height).count { row in
            (0..<width).contains { column in
                let at = (row * width + column) * 4
                return dots[at] > 200 && dots[at + 1] < 60 && dots[at + 2] < 60
            }
        }
    }

    /// The page keeps what it once read and never asks again: only opened
    /// anew is it sure to hold nothing of the note.
    func testANoteMadePrivateIsInNoFile() async throws {
        let stubborn = long(rows: 1).replacingOccurrences(of: "kore.onchange = draw", with: "")
        let vault = try PageVault(people), seat = stage.seat(stubborn, in: vault), first = try await open(seat)
        try vault.write("People/Leo.md", PageVault.person("Leo", "private: true\n"))
        // The app puts the page that opens anew in its place.
        let place = Task {
            while !Task.isCancelled {
                if let host = seat.host, host !== first, host.view.window == nil { stage.add(host.view) }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        defer { place.cancel() }
        let web = try String(contentsOf: try await file(.web, of: seat), encoding: .utf8)
        XCTAssertTrue(web.contains("Ada"))
        XCTAssertFalse(web.contains("Leo"))
        XCTAssertFalse(seat.host === first)
    }

    func testAPageTooLongForAnImageSaysSoAndOneWithAProblemIsNotSent() async throws {
        let vault = try PageVault(people), seat = stage.seat(long(rows: 400), in: vault)
        seat.resume()
        seat.seen(true, width: 400)
        stage.add(try XCTUnwrap(seat.host).view)
        await until("it is too long", within: 20) { seat.sharing == .ready(isTooLong: true) }
        let sheet = try await file(.pdf, of: seat), paper = try XCTUnwrap(PDFDocument(url: sheet)), box = try XCTUnwrap(paper.page(at: 0)).bounds(for: .mediaBox)
        XCTAssertEqual(box.height, 14_400, accuracy: 1, "no longer than a reader of PDFs takes")
        XCTAssertEqual(paper.string?.contains("Last words"), true)

        stage.clear()
        let broken = stage.seat(page("drawTheRest()"), in: vault)
        broken.resume()
        broken.seen(true, width: 400)
        stage.add(try XCTUnwrap(broken.host).view)
        await until("its problem shows") { broken.failure != nil }
        XCTAssertEqual(broken.sharing, .no)
        do {
            _ = try await file(.web, of: broken)
            XCTFail("a page with a problem was sent")
        } catch {}
    }

    // MARK: Helpers

    /// A page that was let go leaves the processor to the rest of the app: to
    /// this process, and on the Mac to every web process too.
    private func nothingRunsOn(line: UInt = #line) async {
        var busy: [String] = []
        await until("what was let go is at rest", within: 40, every: 1, {
            let before = Self.seconds()
            try? await Task.sleep(for: .seconds(1))
            busy = Self.seconds().compactMap { name, used in
                let spent = used - (before[name] ?? used)
                return spent > 0.5 ? "\(name) \(Int(spent * 100))%" : nil
            }
            return busy.isEmpty
        }, line: line)
        if !busy.isEmpty { print("[live-page] still running: \(busy.sorted().joined(separator: ", "))") }
    }

    /// The processor time each process has had so far.
    private static func seconds() -> [String: Double] {
        var used = ["this process": Double(clock()) / Double(CLOCKS_PER_SEC)]
        #if os(macOS)
        let list = Process(), out = Pipe()
        list.executableURL = URL(fileURLWithPath: "/bin/ps")
        list.arguments = ["-Ao", "pid=,time=,comm="]
        list.standardOutput = out
        guard (try? list.run()) != nil else { return used }
        for line in String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n") where line.contains("com.apple.WebKit.") {
            let parts = line.split(separator: " ", maxSplits: 2)
            guard parts.count == 3 else { continue }
            // 1:02:03.45, from the right.
            let time = parts[1].split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
            used["\(parts[2].split(separator: "/").last ?? "") \(parts[0])"] = time
        }
        #endif
        return used
    }

    private func until(_ what: String, within seconds: Double = 15, every pause: Double = 0.1, _ isSo: () async -> Bool, line: UInt = #line) async {
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end {
            if await isSo() { return }
            try? await Task.sleep(for: .seconds(pause))
        }
        XCTFail("not in \(Int(seconds)) s: \(what)", line: line)
    }
}

private extension LivePageHost {
    var title: String { get async { await read("document.title") } }
    var heading: String { get async { await read("document.querySelector('h1').textContent") } }
    /// The words of the probe's one paragraph.
    var text: String { get async { await read("document.getElementById('done')?.textContent ?? ''") } }

    /// What the page and an empty frame in it can call out with.
    var peers: String {
        get async { await read("typeof RTCPeerConnection + ' ' + typeof document.body.appendChild(document.createElement('iframe')).contentWindow.RTCPeerConnection") }
    }

    private func read(_ script: String) async -> String { (try? await view.evaluateJavaScript(script)) as? String ?? "" }
}

/// A window on screen: a web view outside of one is asleep.
@MainActor private final class Stage {
    let frame = CGRect(x: 0, y: 0, width: 400, height: 600)
    let memory: LivePageMemory
    private let kept = FileManager.default.temporaryDirectory.appendingPathComponent("memory-\(UUID().uuidString)")
    private let theme = LivePageFrame.Theme(isDark: false, size: 15) { $0 == .surface ? (1, 1, 1, 1) : (0, 0, 0, 1) }
    #if os(macOS)
    private let window: NSWindow
    private var floor: NSView { window.contentView! }
    #else
    private let window: UIWindow
    private var floor: UIView { window }
    #endif

    init() throws {
        memory = LivePageMemory(page: "Pages/Test.html", in: kept)
        #if os(macOS)
        window = NSWindow(contentRect: frame.offsetBy(dx: 60, dy: 60), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.orderFrontRegardless()
        #else
        window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.frame = frame
        window.windowLevel = .alert
        window.isHidden = false
        #endif
    }

    deinit { try? FileManager.default.removeItem(at: kept) }

    #if os(macOS)
    func add(_ view: NSView) { view.frame = frame; floor.addSubview(view) }
    #else
    func add(_ view: UIView) { view.frame = frame; floor.addSubview(view) }
    #endif
    func clear() { floor.subviews.forEach { $0.removeFromSuperview() } }

    /// A window on screen outlives whoever made it, and its pages would run
    /// through every test after this one.
    func close() {
        clear()
        #if os(macOS)
        window.close()
        #else
        window.isHidden = true
        window.windowScene = nil
        #endif
    }

    func open(_ html: String, in vault: PageVault) throws -> LivePageHost {
        guard case .live(let manifest) = LivePageFile(html: html) else { throw URLError(.cannotParseResponse) }
        let host = LivePageHost(html: html, manifest: manifest, root: vault.root, index: vault.index, memory: memory, theme: theme)
        add(host.view)
        return host
    }

    func seat(_ html: String, in vault: PageVault) -> LivePageSeat {
        guard case .live(let manifest) = LivePageFile(html: html) else { fatalError("not a live page") }
        return LivePageSeat(path: "Pages/Test.html", html: html, manifest: manifest, root: vault.root, index: vault.index, memory: memory,
                            acts: LivePageActs(vault: Vault(root: vault.root)) { vault.index.wrote([$0]) }, theme: theme)
    }
}

/// Hears whatever reaches 127.0.0.1 on one port, by TCP or UDP: the first
/// word of each request's path, or that something knocked.
private final class Ear: @unchecked Sendable {
    let port: UInt16
    private let tcp: NWListener, udp: NWListener
    private let queue = DispatchQueue(label: "live-page-ear")
    private var words: Set<String> = []

    var heard: Set<String> { queue.sync { words } }

    init() async throws {
        tcp = try NWListener(using: .tcp)
        port = try await Self.start(tcp, queue)
        udp = try NWListener(using: .udp, on: NWEndpoint.Port(rawValue: port)!)
        _ = try await Self.start(udp, queue)
        tcp.newConnectionHandler = { [weak self] in self?.listen($0, "a connection") }
        udp.newConnectionHandler = { [weak self] in self?.listen($0, "webrtc") }
    }

    deinit { tcp.cancel(); udp.cancel() }

    private static func start(_ listener: NWListener, _ queue: DispatchQueue) async throws -> UInt16 {
        // One must be there before it starts.
        listener.newConnectionHandler = { $0.cancel() }
        return try await withCheckedThrowingContinuation { done in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: listener.stateUpdateHandler = nil; done.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error): listener.stateUpdateHandler = nil; done.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    private func listen(_ connection: NWConnection, _ knock: String) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, _, _ in
            let line = data.map { String(decoding: $0.prefix { $0 != 13 }, as: UTF8.self) } ?? ""
            let path = line.split(separator: " ").dropFirst().first { $0.hasPrefix("/") }
            self?.words.insert(path.map { String($0.dropFirst().prefix { $0 != "/" && $0 != "?" }) } ?? knock)
            connection.send(content: Data("HTTP/1.1 200 OK\r\nAccess-Control-Allow-Origin: *\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
