import XCTest
@testable import Kore_Native

/// A vault of a few made-up notes in a folder of its own, and its index.
final class PageVault {
    let root: URL
    let index: VaultIndex

    init(_ files: [String: String]) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("page-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        index = VaultIndex(root: root, file: root.appendingPathComponent(".index.sqlite"))
        for (path, text) in files { try write(path, text) }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func write(_ path: String, _ text: String) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
        index.wrote([path])
    }

    func door(types: [String] = ["person", "meeting"], folders: [String] = [], daily: Bool = true) -> LivePageDoor {
        LivePageDoor(root: root, index: index, reads: .init(types: types, folders: folders, daily: daily))
    }

    static func person(_ name: String, _ more: String = "") -> String { "---\ntags: [type/person]\n\(more)---\n# \(name)\n" }
    static func meeting(_ day: String, _ title: String, _ body: String, _ more: String = "") -> String {
        "---\ndate: \(day)\ntags: [type/meeting]\n\(more)---\n# \(title)\n\n\(body)\n"
    }
}

/// The skill agents write pages by, as it is in the repo.
enum LivePageGuide {
    static func read(_ file: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../skills/kore-pages/\(file)"), encoding: .utf8)
    }

    /// The whole page the guide ends with.
    static func example() throws -> String { try XCTUnwrap(LivePageFile.example(in: read("SKILL.md"))) }
}

final class LivePageFileTests: XCTestCase {
    private func read(_ html: String) -> LivePageFile { LivePageFile(html: html) }

    func testAMarkedFileIsALivePage() {
        let page = read(##"<!doctype html><head><meta charset=utf-8><META Content='{"name":" People\n to call ","icon":"users","author":"Claude","reads":{"types":["#type/Person"],"folders":["/Work/Clients/"],"daily":true}}' name="kore:page"></head>"##)
        guard case .live(let manifest) = page else { return XCTFail("\(page)") }
        XCTAssertEqual(manifest.name, "People to call")
        XCTAssertEqual(manifest.icon, "users")
        XCTAssertEqual(manifest.author, "Claude")
        XCTAssertEqual(manifest.reads, .init(types: ["type/person"], folders: ["Work/Clients"], daily: true))
        XCTAssertEqual(manifest.readsInWords, "person notes, everything in Work/Clients, daily notes")
    }

    func testAListReadsOnlyTheHeadOfAFile() throws {
        let vault = try PageVault([
            "Pages/People.html": ##"<meta name="kore:page" content='{"name":"People","icon":"users-two","reads":{"daily":true}}'>"## + String(repeating: "è", count: LivePageFile.head),
            "Pages/Report.html": "<h1>Report</h1>",
        ])
        let entry = LivePageEntry(path: "Pages/People.html", in: vault.root)
        XCTAssertEqual(entry?.name, "People")
        XCTAssertEqual(entry?.symbol, "Sym-users-two")
        XCTAssertNil(LivePageEntry(path: "Pages/Report.html", in: vault.root))
        XCTAssertNil(LivePageEntry(path: "Pages/Gone.html", in: vault.root))
    }

    func testAPageInTheTrashKeepsItsKind() throws {
        let vault = try PageVault(["Pages/People.html": "one", "Work/People.html": "two"])
        XCTAssertEqual(try Vault(root: vault.root).trash("Pages/People.html"), ".trash/People.html")
        XCTAssertEqual(try Vault(root: vault.root).trash("Work/People.html"), ".trash/People 2.html")
    }

    func testAMarkInEntitiesReads() {
        guard case .live(let manifest) = read(#"<meta name=kore:page content="{&quot;name&quot;:&quot;A &amp; B&quot;,&quot;reads&quot;:{&quot;daily&quot;:true}}">"#) else { return XCTFail() }
        XCTAssertEqual(manifest.name, "A & B")
    }

    func testOnlyARealMarkCounts() {
        let mark = #"<meta name="kore:page" content='{"name":"X","reads":{"daily":true}}'>"#
        for html in ["", "<p>Hello", "<!-- \(mark) -->", "<script>const s = `\(mark)`</script>", "<title>\(mark)</title>", "<body>\(mark)</body>",
                     String(repeating: " ", count: LivePageFile.head) + mark, "<meta name=\"kore:page\"", "<!-- \(mark)"] {
            XCTAssertEqual(read(html), .sealed, html.prefix(60).description)
        }
    }

    func testAMarkThatDoesNotReadSaysWhy() {
        for (content, why) in [("{", "JSON"), (#"{"reads":{"daily":true}}"#, "name"), (#"{"name":"X"}"#, "reads"), (#"{"name":"X","reads":{}}"#, "reads"),
                               (#"{"name":"X","reads":{"types":"person"}}"#, "types"), (#"{"name":"X","reads":{"folders":["../Other"]}}"#, "folder"),
                               (#"{"name":"X","reads":{"folders":["/"]}}"#, "folder"), (#"{"name":"X","reads":{"folders":[".obsidian"]}}"#, "folder")] {
            guard case .broken(let words) = read("<meta name=kore:page content='\(content)'>") else { XCTFail(content); continue }
            XCTAssertTrue(words.contains(why), "\(content): \(words)")
        }
    }
}

final class NameFinderTests: XCTestCase {
    private func found(_ names: [String], in text: String) -> [Int] {
        var finder = NameFinder()
        for (i, name) in names.enumerated() { finder.learn(name, owner: i) }
        return finder.owners(in: NameFinder.words(text))
    }

    func testFullNamesWithoutCaseOrAccents() {
        XCTAssertEqual(found(["Nicolò D'Angelo", "Ada Ferri"], in: "Pranzo con ADA FERRI e Nicolo D’Angelo."), [1, 0])
        XCTAssertEqual(found(["Zoë Łukasz-Kern"], in: "Zoe\u{308} Łukasz Kern called"), [0])
    }

    func testAFirstNameAloneIsNobody() {
        XCTAssertEqual(found(["Ada", "Ada Ferri"], in: "Ada called."), [])
    }

    func testTheLongestNameWins() {
        XCTAssertEqual(found(["Ada Ferri", "Ada Ferri Rossi"], in: "Ada Ferri Rossi came."), [1])
        XCTAssertEqual(found(["Ada Ferri", "Ada Ferri Rossi"], in: "Ada Ferri came, then Ada Ferri Rossi."), [0, 1])
        XCTAssertEqual(found(["Ada Ferri"], in: "Ada Ferrini came."), [])
    }

    func testANameAcrossAPauseIsTwoWords() {
        XCTAssertEqual(found(["Ada Ferri"], in: "With Ada, Ferri and Conti."), [])
        XCTAssertEqual(found(["Ada Ferri"], in: "With **Ada Ferri**, Conti."), [0])
    }

    func testANameOfTwoNotesIsNeither() {
        XCTAssertEqual(found(["Marco Rossi", "Marco Rossi", "Ada Ferri"], in: "Marco Rossi and Ada Ferri"), [2])
    }
}

final class NoteSentencesTests: XCTestCase {
    private func texts(_ note: String) -> [String] { NoteSentences.read(Array(note.utf16), from: 0).map(\.text) }

    func testSentencesAsAReaderSeesThem() {
        XCTAssertEqual(texts("# Call\n\nAda is going **freelance**. She wrote to [[Studio Nord|the studio]]! Ready?\n\n- [ ] Send the plan\n- Dr. Conti, at 3.5 km. Then J. Smith\n"),
                       ["Call", "Ada is going freelance.", "She wrote to the studio!", "Ready?", "Send the plan", "Dr. Conti, at 3.5 km.", "Then J. Smith"])
    }

    func testWhatIsNoSentenceIsLeftOut() {
        XCTAssertEqual(texts("```\nAda Ferri. Code\n```\n\n![[photo.png]]\n\n<!-- Ada Ferri -->\n\nOne line ^abc123\n"), ["One line"])
    }

    func testALinkIsNeverCut() {
        XCTAssertEqual(texts("See [[Q. A. Notes]] and [the. Big one](https://a.example/x). Done."), ["See Q. A. Notes and the. Big one.", "Done."])
    }

    func testLinesStandAloneUnlessWrapped() {
        XCTAssertEqual(texts("Role: Designer\nCompany: Nord"), ["Role: Designer", "Company: Nord"])
        XCTAssertEqual(texts("Ada is going freelance in January and she would really like\nto talk about working together."),
                       ["Ada is going freelance in January and she would really like to talk about working together."])
    }

    func testOffsetsPointIntoTheFile() {
        let note = "---\na: 1\n---\nPerché no? 🙂 Sì, **Ada** viene."
        let start = NoteFrontmatter(note).bodyOffset
        let last = NoteSentences.read(Array(note.utf16), from: start).last!
        XCTAssertEqual((note as NSString).substring(with: NSRange(location: last.from, length: last.to - last.from)), "🙂 Sì, **Ada** viene.")
    }
}

final class LivePageFrameTests: XCTestCase {
    func testAThemeSetsEveryColourOnThePage() {
        let theme = LivePageFrame.Theme(isDark: true, size: 15) { $0 == .textMuted ? (1, 0.5, 0, 0.25) : (0, 0, 0, 1) }
        XCTAssertTrue(theme.script.hasPrefix("(()=>{const s=document.documentElement.style;s.colorScheme='dark';s.setProperty('--kore-accent','rgb(0 0 0 / 1.0)');"), theme.script)
        XCTAssertTrue(theme.script.contains("s.setProperty('--kore-text-muted','rgb(255 128 0 / 0.25)')"), theme.script)
    }

    func testAPageOutOfTheAppHasTheSameColoursAndNothingOverItsTop() {
        let css = LivePageFrame.Theme(isDark: true, size: 15, top: 98) { $0 == .surface ? (1, 1, 1, 1) : (0, 0, 0, 1) }.declarations
        XCTAssertTrue(css.hasPrefix("color-scheme:dark;--kore-accent:rgb(0 0 0 / 1.0);"), css)
        XCTAssertTrue(css.contains("--kore-surface:rgb(255 255 255 / 1.0);"), css)
        XCTAssertTrue(css.contains("--kore-top:0px;"), css)
    }

    func testTheBlockListIsJSON() throws {
        let rules = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(LivePageFrame.blockList.utf8)) as? [[String: Any]])
        XCTAssertEqual(rules.count, 2)
    }
}

final class LivePageShareTests: XCTestCase {
    func testTheFootOfTheMenuPromisesOnlyWhatIsTrue() throws {
        let reads = #""reads":{"types":["project"]}"#
        let reader = try LivePageManifest(json: #"{"name":"Desk","author":"Claude",\#(reads)}"#)
        XCTAssertEqual(reader.about(acts: false), ["Made by Claude", "Reads project notes. It can’t change them, and sends nothing on its own."])
        let desk = try LivePageManifest(json: #"{"name":"Desk",\#(reads),"changes":{"tasks":true}}"#)
        XCTAssertEqual(desk.about(acts: true), ["Reads project notes. When you \(LivePageActs.press), it can tick tasks. It sends nothing on its own."])
    }

    func testTheLineUnderAPageSaysWhen() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Europe/Rome")), moment = Date(timeIntervalSince1970: 1_798_313_400)
        XCTAssertEqual(LivePageFormat.line(at: moment, hours: .zeroToTwentyThree, in: zone), "Snapshot from Kore, December 26, 2026 at 20:30")
        let twelve = LivePageFormat.line(at: moment, hours: .oneToTwelve, in: zone)
        XCTAssertTrue(twelve.hasSuffix("at 8:30\u{202F}PM") || twelve.hasSuffix("at 8:30 PM"), twelve)
    }

    func testAPageGivesItsNameToItsFiles() {
        XCTAssertEqual(LivePageFormat.allCases.map { $0.fileName(of: "Q1/Q2: plan") }, ["Q1-Q2- plan.pdf", "Q1-Q2- plan.html", "Q1-Q2- plan.png"])
    }

    func testWhatAPageCanBeSentAs() {
        func refused(_ sharing: LivePageSharing) -> [LivePageRefusal?] { LivePageFormat.allCases.map { sharing.refusal(of: $0) } }
        XCTAssertEqual(refused(.ready(isTooLong: false)), [nil, nil, nil])
        XCTAssertEqual(refused(.ready(isTooLong: true)), [nil, nil, .tooLong])
        XCTAssertNil(LivePageSharing.ready(isTooLong: true).refusal(), "it still goes as the other two")
        XCTAssertEqual(refused(.reading), [.reading, .reading, .reading])
    }

    func testAFileToSendIsGoneOnceItsTimeIsOver() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sent-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try SentFile.write(Data("one".utf8), named: "Desk.html", in: folder)
        let second = try SentFile.write(Data("two".utf8), named: "Desk.html", in: folder)
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "one", "the one before may still be on its way")
        SentFile.remove(first)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [second.deletingLastPathComponent().lastPathComponent])
        let brief = try SentFile.write(Data("three".utf8), named: "Desk.html", in: folder, lasting: .milliseconds(20))
        // Its folder goes right after it: clearing in between would collide with that.
        let home = brief.deletingLastPathComponent().path
        for _ in 0..<1000 where FileManager.default.fileExists(atPath: home) { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: home))
        SentFile.clear(folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }
}

final class LivePageDoorTests: XCTestCase {
    private typealias Door = LivePageDoor

    private func mentions(_ vault: PageVault, _ door: LivePageDoor? = nil, days: Int = 1, since: String = "2026-01-01") throws -> [String: [Door.Mention]] {
        let page = try (door ?? vault.door()).mentions(.init(of: .type("person"), since: since, until: "2026-12-22", days: days))
        return Dictionary(uniqueKeysWithValues: page.items.map { ($0.note.title, $0.mentions) })
    }

    private func refusal(_ ask: () throws -> Void) -> Door.Refusal? {
        do { try ask(); return nil } catch { return error as? Door.Refusal }
    }

    func testNotesOfATypeWithTheirProperties() throws {
        let vault = try PageVault([
            "People/Ada Ferri.md": PageVault.person("Ada Ferri", "role: Designer\ncompany: \"[[Studio Nord]]\"\nscore: 4\nlangs: [it, en]\nsecret: no one asked\n"),
            "People/Leo Conti.md": PageVault.person("Leo Conti"),
            "Notes/About.md": "# About\n\n#type/person is only mentioned here, inside a sentence.\n",
        ])
        let page = try vault.door().notes(.init(which: .type("person"), properties: ["role", "company", "score", "langs", "birthday"]))
        XCTAssertEqual(page.items.map(\.title), ["Ada Ferri", "Leo Conti"])
        XCTAssertEqual(page.items[0].properties, ["role": .text("Designer"), "company": .text("Studio Nord"), "score": .number(4), "langs": .list(["it", "en"])])
        XCTAssertEqual(page.missing, ["birthday"])
        XCTAssertEqual(page.total, 2)
    }

    func testAnswersComeInPagesAndSayHowMany() throws {
        let vault = try PageVault(Dictionary(uniqueKeysWithValues: (10..<35).map { ("People/P\($0).md", PageVault.person("P\($0)")) }))
        let door = vault.door()
        let first = try door.notes(.init(which: .type("person"), limit: 10))
        XCTAssertEqual([first.items.count, first.total, first.next], [10, 25, 10])
        let last = try door.notes(.init(which: .type("person"), limit: 10, after: 20))
        XCTAssertEqual(last.items.count, 5)
        XCTAssertNil(last.next)
    }

    func testOnlyWhatTheMarkNames() throws {
        let vault = try PageVault([
            "People/Ada Ferri.md": PageVault.person("Ada Ferri"),
            "Clients/One.md": "# One\n", "Clients/Old/Two.md": "# Two\n", "ClientsX/Three.md": "# Three\n",
            "Diary/Secret.md": "---\ndate: 2026-12-01\n---\nAda Ferri told me something.\n",
        ])
        let door = vault.door(types: ["person"], folders: ["Clients"], daily: true)
        XCTAssertEqual(refusal { _ = try door.notes(.init(which: .type("company"))) }, .outside("the type “company”"))
        XCTAssertEqual(refusal { _ = try door.notes(.init(which: .folder("Diary"))) }, .outside("the folder “Diary”"))
        XCTAssertEqual(refusal { _ = try door.notes(.init(which: .folder("ClientsX"))) }, .outside("the folder “ClientsX”"))
        XCTAssertEqual(refusal { _ = try door.notes(.init(which: .folder("Clients/../Diary"))) }, .malformed("“Clients/../Diary” is not a folder inside the vault"))
        XCTAssertEqual(try door.notes(.init(which: .folder("clients"))).items.map(\.title), ["One", "Two"])
        XCTAssertEqual(try door.notes(.init(which: .folder("Clients/Old"))).items.map(\.title), ["Two"])
        XCTAssertEqual(try mentions(vault, door), [:])
        XCTAssertEqual(refusal { _ = try door.opens("Diary/Secret.md") }, .outside("this note"))
        XCTAssertEqual(refusal { _ = try door.opens("../../etc/passwd") }, .outside("this note"))
        XCTAssertEqual(try door.opens("People/Ada Ferri.md"), "People/Ada Ferri.md")
    }

    func testAPrivateNoteLeavesNoTrace() throws {
        let vault = try PageVault([
            "People/Ada Ferri.md": PageVault.person("Ada Ferri"),
            "People/Leo Conti.md": PageVault.person("Leo Conti", "private: true\nrole: Spy\n"),
            "daily/2026-12-01.md": "Leo Conti met Ada Ferri.\n",
            "daily/2026-12-02.md": "---\nprivate: true\n---\nAda Ferri again.\n",
        ])
        let door = vault.door()
        let page = try door.notes(.init(which: .type("person"), properties: ["role"]))
        XCTAssertEqual(page.items.map(\.title), ["Ada Ferri"])
        XCTAssertEqual(page.total, 1)
        XCTAssertEqual(page.missing, ["role"], "as if no person had it")
        XCTAssertEqual(try mentions(vault, door).mapValues { $0.map(\.day) }, ["Ada Ferri": ["2026-12-01"]])
        XCTAssertEqual(refusal { _ = try door.opens("People/Leo Conti.md") }, .outside("this note"))

        // Its name is still known, so another's is not taken for it.
        try vault.write("People/Ada Conti.md", PageVault.person("Ada Conti", "private: true\n"))
        try vault.write("Meetings/Call.md", PageVault.meeting("2026-12-03", "Call with Ada Ferri and Ada Conti", "Ada will write the plan."))
        XCTAssertEqual(try mentions(vault, door)["Ada Ferri"]?.map(\.place), [.sentence, .heading])
        try vault.write("People/Zoe Vela.md", PageVault.person("Zoe Vela"))
        try vault.write("daily/2026-12-04.md", "Zoe Vela called.\n")
        XCTAssertEqual(try mentions(vault, door).keys.sorted(), ["Ada Ferri", "Zoe Vela"])
        try vault.write("People/Zoe Vela.md", PageVault.person("Zoe Vela", "private: true\n"))
        XCTAssertEqual(try mentions(vault, door).keys.sorted(), ["Ada Ferri"])
        try FileManager.default.removeItem(at: vault.root.appendingPathComponent("Meetings/Call.md"))
        vault.index.wrote(["Meetings/Call.md"])

        // Made private while the page is open.
        try vault.write("daily/2026-12-01.md", "---\nprivate: true\n---\nLeo Conti met Ada Ferri.\n")
        XCTAssertEqual(try mentions(vault, door), [:])
    }

    /// The words Kore keeps beside a photo or a PDF say what is in it, and a
    /// private note may be the one that uses it.
    func testTheWordsKeptBesideAFileAreNoNote() throws {
        let vault = try PageVault([
            "Clients/One.md": "# One\n",
            "Clients/Files/scan.pdf.kore.md": "---\nkoreAsset: true\n---\nAda Ferri signed the lease.\n",
            "Clients/Secret.md": "---\nprivate: true\n---\n![[scan.pdf]]\n",
        ])
        let door = vault.door(types: ["person"], folders: ["Clients"], daily: false)
        XCTAssertEqual(try door.notes(.init(which: .folder("Clients"))).items.map(\.title), ["One"])
        XCTAssertEqual(refusal { _ = try door.opens("Clients/Files/scan.pdf.kore.md") }, .outside("this note"))
    }

    func testAMissingTypeOrFolderIsNamed() throws {
        let vault = try PageVault(["People/Ada Ferri.md": PageVault.person("Ada Ferri"), "tags/type/client.md": "---\nkore: tag\n---\n"])
        let door = vault.door(types: ["person", "customer", "client"], folders: ["Gone"], daily: false)
        XCTAssertEqual(refusal { _ = try door.notes(.init(which: .type("customer"))) }, .missing(.type, "customer"))
        XCTAssertEqual(refusal { _ = try door.notes(.init(which: .folder("Gone"))) }, .missing(.folder, "Gone"))
        XCTAssertEqual(try door.notes(.init(which: .type("client"))).total, 0, "defined, with no notes yet")
        let people = try door.notes(.init(which: .type("type/person")))
        XCTAssertEqual(people.total, 1, "the rest of what it reads still answers")
        XCTAssertEqual(people.absent, ["type “customer”", "folder “Gone”"])
    }

    func testMentionsByNameByLinkAndByAttendee() throws {
        let vault = try PageVault([
            "People/Ada Ferri.md": PageVault.person("Ada Ferri", "aliases: [Adina Ferri]\n"),
            "People/Leo.md": PageVault.person("Leo"),
            "daily/2026-11-03.md": "Lunch with Ada Ferri. She may leave the studio.\n\n- Asked [[Leo]] for a price\n",
            "daily/2026-11-09.md": "Adina Ferri sent the files.\n",
            "daily/2026-11-10.md": "Leo called, and Ada too.\n",
            "Meetings/Call.md": PageVault.meeting("2026-11-20", "Call with Ada Ferri", "Half an hour, on video.\n\n- Ada is going freelance in January."),
            "Meetings/Sync.md": PageVault.meeting("2026-11-25", "Weekly sync", "Shipped it.", "attendees:\n  - Ada Ferri\n  - bob@example.com\n"),
        ])
        let found = try mentions(vault)
        XCTAssertEqual(found["Ada Ferri"]?.map { "\($0.day) \($0.place.rawValue): \($0.text)" }, [
            "2026-11-03 sentence: Lunch with Ada Ferri.", "2026-11-09 sentence: Adina Ferri sent the files.",
            "2026-11-20 sentence: Ada is going freelance in January.", "2026-11-25 property: ",
        ])
        XCTAssertEqual(found["Leo"]?.map(\.text), ["Asked Leo for a price"])
    }

    func testAFirstNameIsNotTrustedWhenTwoShareIt() throws {
        let vault = try PageVault([
            "People/Ada Ferri.md": PageVault.person("Ada Ferri"), "People/Ada Conti.md": PageVault.person("Ada Conti"),
            "Meetings/Call.md": PageVault.meeting("2026-11-20", "Call with Ada Ferri and Ada Conti", "Ada will write the plan."),
        ])
        let found = try mentions(vault)
        XCTAssertEqual(found["Ada Ferri"]?.map(\.place), [.heading])
        XCTAssertEqual(found["Ada Conti"]?.map(\.place), [.heading])
    }

    func testAFirstNameBeforeAnotherSurnameIsSomeoneElse() throws {
        let vault = try PageVault([
            "People/Ada Ferri.md": PageVault.person("Ada Ferri"),
            "Meetings/One.md": PageVault.meeting("2026-11-20", "Call with Ada Ferri", "Ada Marino will write the plan."),
            "Meetings/Two.md": PageVault.meeting("2026-11-21", "Call with Ada Ferri", "Ada Marino came too. Then Ada left."),
        ])
        XCTAssertEqual(try mentions(vault)["Ada Ferri"]?.map(\.text), ["Call with Ada Ferri", "Then Ada left."])
    }

    func testOneMentionADayAndOnlyTheDaysAskedFor() throws {
        let vault = try PageVault([
            "People/Ada Ferri.md": PageVault.person("Ada Ferri"), "People/Leo Conti.md": PageVault.person("Leo Conti"),
            "daily/2025-06-01.md": "Ada Ferri, long ago.\n", "daily/2026-11-20.md": "Ada Ferri and Leo Conti came.\n", "daily/2026-12-31.md": "Call Ada Ferri.\n",
            "Meetings/Call.md": PageVault.meeting("2026-11-20", "Call", "Ada Ferri will write."),
            "Meetings/Two.md": PageVault.meeting("\"[[2026-11-21]]\"", "Two", "Ada Ferri wrote."),
        ])
        XCTAssertEqual(try mentions(vault)["Ada Ferri"]?.map(\.text), ["Ada Ferri will write.", "Ada Ferri wrote."])
        XCTAssertEqual(try mentions(vault, days: 2).keys.sorted(), ["Ada Ferri"])
    }

    func testAnEditShowsInTheNextAnswer() throws {
        let vault = try PageVault(["People/Ada Ferri.md": PageVault.person("Ada Ferri"), "daily/2026-12-01.md": "Ada Ferri called.\n"])
        let door = vault.door()
        XCTAssertEqual(try mentions(vault, door)["Ada Ferri"]?.map(\.text), ["Ada Ferri called."])
        try vault.write("daily/2026-12-01.md", "We should write. Ada Ferri wrote first.\n")
        XCTAssertEqual(try mentions(vault, door)["Ada Ferri"]?.map(\.text), ["Ada Ferri wrote first."])
        try vault.write("People/Ada Conti.md", PageVault.person("Ada Conti"))
        try vault.write("daily/2026-12-02.md", "Ada Conti called.\n")
        XCTAssertEqual(try mentions(vault, door).mapValues { $0.map(\.text) }, ["Ada Ferri": ["Ada Ferri wrote first."], "Ada Conti": ["Ada Conti called."]])
    }

    /// Kore marks a note as written more than once for one save: an answer in
    /// between is given again, or its row would be missing with nothing left
    /// to bring it back.
    func testANoteBeingSavedIsNeverMissing() throws {
        let vault = try PageVault(["People/Ada.md": PageVault.person("Ada") + "\n- [ ] Call Ada\n"])
        let door = vault.door(), saving = DispatchGroup(), saved = NSLock()
        XCTAssertTrue(saved.try())
        DispatchQueue.global().async(group: saving) {
            while !saved.try() { vault.index.wrote(["People/Ada.md"]); usleep(3000) }
        }
        defer { saved.unlock(); saving.wait() }
        for _ in 0..<300 {
            XCTAssertEqual(try door.notes(.init(which: .type("person"))).items.count, 1)
            XCTAssertEqual(try door.tasks(.init(which: .type("person"))).items.count, 1)
            XCTAssertNoThrow(try door.opens("People/Ada.md"))
        }
    }

    func testStampsFollowOnlyTheNotesInReach() throws {
        let vault = try PageVault(["People/Ada Ferri.md": PageVault.person("Ada Ferri"), "Other/A.md": "# A\n"])
        let door = vault.door(types: ["person"], daily: false)
        let stamp = try door.stamp(), privacy = try door.privacy()
        try vault.write("Other/A.md", "# A, longer\n")
        XCTAssertEqual(try door.stamp(), stamp)
        try vault.write("People/Leo Conti.md", PageVault.person("Leo Conti"))
        XCTAssertNotEqual(try door.stamp(), stamp)
        XCTAssertEqual(try door.privacy(), privacy)
        try vault.write("Other/A.md", "---\nprivate: true\n---\n")
        XCTAssertNotEqual(try door.privacy(), privacy)
    }

    func testAnEmptyVaultAnswersNothing() throws {
        let vault = try PageVault(["tags/type/person.md": "---\nkore: tag\n---\n"])
        XCTAssertEqual(try mentions(vault), [:])
    }

    func testQuestionsAndRefusalsAsJSON() throws {
        let vault = try PageVault(["People/Ada Ferri.md": PageVault.person("Ada Ferri"), "daily/2026-12-01.md": "Ada <b>Ferri</b>: \"Ada Ferri & co\"\n"])
        let door = vault.door()
        func reply(_ json: String) -> [String: Any] {
            switch door.reply(to: json, today: "2026-12-22") {
            case .data(let text), .refused(let text): (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
            case .open, .failed, .summary, .act: [:]
            }
        }
        func code(_ json: String) -> String? { (reply(json)["error"] as? [String: Any])?["code"] as? String }
        XCTAssertEqual(reply(#"{"ask":"notes","type":"person"}"#)["total"] as? Int, 1)
        XCTAssertEqual((reply(#"{"ask":"mentions","type":"person","since":"2026-01-01"}"#)["items"] as? [Any])?.count, 1)
        XCTAssertEqual(code(#"{"ask":"notes","type":"company"}"#), "outside")
        for wrong in ["", "[]", "{}", #"{"ask":"write"}"#, #"{"ask":"notes"}"#, #"{"ask":"notes","type":"person","folder":"X"}"#, #"{"ask":"notes","type":"person","sql":"x"}"#,
                      #"{"ask":"mentions","type":"person","since":"yesterday"}"#, #"{"ask":"notes","type":"person","limit":-1}"#,
                      "{\"ask\":\"notes\",\"type\":\"\(String(repeating: "x", count: LivePageAsk.sizeLimit))\"}"] {
            XCTAssertEqual(code(wrong), "malformed", wrong.prefix(80).description)
        }
        XCTAssertEqual(door.reply(to: #"{"ask":"open","id":"People/Ada Ferri.md","at":7}"#, today: "2026-12-22"), .open(path: "People/Ada Ferri.md", at: 7, follow: false))
        XCTAssertEqual(door.reply(to: #"{"ask":"failed","message":"x is not defined","line":12}"#, today: "2026-12-22"),
                       .failed(.init(message: "x is not defined", isRefusal: false, line: 12)))
    }
}

final class LivePageMemoryTests: XCTestCase {
    private let base = FileManager.default.temporaryDirectory.appendingPathComponent("live-\(UUID().uuidString)", isDirectory: true)
    override func tearDown() { try? FileManager.default.removeItem(at: base) }

    func testConsentCoversLessButNotMore() {
        let memory = LivePageMemory(page: "People.html", in: base)
        XCTAssertFalse(memory.allows(.init(daily: true)))
        memory.allow(.init(types: ["person"], daily: true))
        XCTAssertTrue(memory.allows(.init(types: ["person"])))
        XCTAssertFalse(memory.allows(.init(types: ["person", "client"], daily: true)))
        XCTAssertFalse(LivePageMemory(page: "Other.html", in: base).allows(.init(daily: true)))
    }

    func testThePreviousVersionComesBackAsItWasWritten() {
        func page(_ body: String) -> String { #"<meta name="kore:page" content='{"reads": {"daily":true}, "name":"Quiet"}'>"# + body }
        let memory = LivePageMemory(page: "Quiet.html", in: base)
        memory.opened(page("good"))
        XCTAssertEqual(memory.version(before: page("broken")), page("good"), "its mark is not laid out again")
    }

    func testThePreviousVersionIsTheLastOneThatOpened() {
        let memory = LivePageMemory(page: "People.html", in: base)
        XCTAssertNil(memory.version(before: "one"))
        memory.opened("one")
        XCTAssertNil(memory.version(before: "one"))
        XCTAssertEqual(memory.version(before: "broken"), "one")
        memory.opened("two")
        XCTAssertEqual(memory.version(before: "two"), "one")
        // Going back is a version too, so it can be undone.
        memory.opened("one")
        XCTAssertEqual(memory.version(before: "one"), "two")
    }

    func testAPageThatIsGoneIsForgotten() {
        let here = LivePageMemory(page: "People.html", in: base), gone = LivePageMemory(page: "Old.html", in: base)
        for memory in [here, gone] { memory.allow(.init(daily: true)) }
        LivePageMemory.prune(in: base, keeping: ["people.html"])
        XCTAssertTrue(here.allows(.init(daily: true)))
        XCTAssertFalse(gone.allows(.init(daily: true)))
    }

    func testAPictureShowsOnlyInItsOwnFrame() {
        let memory = LivePageMemory(page: "People.html", in: base), frame = LivePageMemory.Frame(isDark: false, width: 390, privacy: "0")
        memory.keep(picture: Data([1]), frame)
        XCTAssertEqual(memory.picture(frame), Data([1]))
        XCTAssertNil(memory.picture(.init(isDark: true, width: 390, privacy: "0")))
        XCTAssertNil(memory.picture(.init(isDark: false, width: 390, privacy: "1")), "a note was made private since")
        memory.forget()
        XCTAssertNil(memory.picture(frame))
    }
}
