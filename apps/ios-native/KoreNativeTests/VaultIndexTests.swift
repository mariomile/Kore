import XCTest
@testable import Kore_Native

/// The index answers as Kore's own does. `Fixtures/vault-index.json` holds
/// four made-up vaults and what packages/core says of them, written by
/// `ci/index-fixture.ts`.
final class VaultIndexParityTests: XCTestCase {
    private struct Fixture: Decodable {
        let vaults: [Vault]
        let today: String
        let repeats: [Repeat]

        struct Repeat: Decodable { let before, after, expected: String }
        struct Vault: Decodable {
            let name: String
            let files: [String: String]
            let expected: Expected
        }
        struct Expected: Decodable {
            struct Daily: Decodable { let folder, format: String }
            struct Link: Decodable, Equatable { let path: String, mentions: Int }
            struct Tag: Decodable { let tag: String, count: Int }
            let daily: Daily
            let modified: [String: Int]
            let list: [String]
            let notes: [Note]
            let backlinks: [String: [Link]]
            let tags, publicTags: [Tag]
            let tagCounts: [String: Int]
            let members, search: [String: [String]]
            let resolved: [String: String?]
        }
        struct Note: Decodable, Equatable {
            struct Tag: Decodable, Equatable { let name: String, isMember: Bool }
            struct Property: Decodable, Equatable { let key, value, kind: String }
            struct Task: Decodable, Equatable { let offset: Int, raw: String, checked: Bool }
            let path, kind: String
            let day: String?
            let title, preview: String
            let isPrivate, isPinned: Bool
            let aliases: [String]
            let tags: [Tag]
            let properties: [Property]
            let tasks: [Task]

            /// The one place the native apps read more than core: `[/]`,
            /// `[>]` and `[-]` are tasks here (TaskMarks), words there.
            var native: Note {
                guard path == "notes/tasks.md" else { return self }
                return Note(path: path, kind: kind, day: day, title: title, preview: preview.replacingOccurrences(of: "- dash", with: "dash"),
                            isPrivate: isPrivate, isPinned: isPinned, aliases: aliases, tags: tags, properties: properties,
                            tasks: tasks + [Task(offset: 274, raw: "[-] dash", checked: true)])
            }
        }
    }

    private static let fixture = Result {
        let file = try XCTUnwrap(Bundle(for: VaultIndexParityTests.self).url(forResource: "vault-index", withExtension: "json"))
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: file))
    }

    /// Runs `check` on each vault, written to a folder of its own.
    private func eachVault(_ check: (Vault, Fixture.Expected) throws -> Void) throws {
        for made in try Self.fixture.get().vaults {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("index-\(made.name)-\(UUID().uuidString)", isDirectory: true)
            defer {
                VaultIndex.forget(root)
                try? FileManager.default.removeItem(at: root)
            }
            for (path, text) in made.files {
                let url = root.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: url)
                if let modified = made.expected.modified[path] {
                    try FileManager.default.setAttributes([.modificationDate: Date(milliseconds: Int64(modified))], ofItemAtPath: url.path)
                }
            }
            try XCTContext.runActivity(named: made.name) { _ in try check(Vault(root: root), made.expected) }
        }
    }

    func testEveryNoteReadsAsOnTheMac() throws {
        try eachVault { vault, expected in
            XCTAssertEqual(vault.listNotes().map(\.path).sorted(), expected.list)
            let daily = DailyLayout.load(root: vault.root)
            XCTAssertEqual(daily.folder, expected.daily.folder)
            XCTAssertEqual(daily.format, expected.daily.format)
            let index = try XCTUnwrap(vault.index)
            for note in expected.notes {
                let found = index.rows("SELECT kind, daily_date, title, preview, is_private, is_pinned FROM notes WHERE path = ?", [.text(note.path)]) { row in
                    Fixture.Note(
                        path: note.path, kind: row.text(0), day: row.optional(1), title: row.text(2), preview: row.text(3), isPrivate: row.bool(4), isPinned: row.bool(5),
                        aliases: index.rows("SELECT alias FROM aliases WHERE note_path = ? ORDER BY rowid", [.text(note.path)]) { $0.text(0) },
                        tags: index.rows("SELECT tag, member FROM tags WHERE note_path = ? ORDER BY rowid", [.text(note.path)]) { .init(name: $0.text(0), isMember: $0.bool(1)) },
                        properties: index.rows("SELECT key, value, value_type FROM note_properties WHERE note_path = ? ORDER BY rowid", [.text(note.path)]) { .init(key: $0.text(0), value: $0.text(1), kind: $0.text(2)) },
                        tasks: index.rows("SELECT marker_offset, raw, checked FROM tasks WHERE note_path = ? ORDER BY rowid", [.text(note.path)]) { .init(offset: Int($0.int(0)), raw: $0.text(1), checked: $0.bool(2)) })
                }
                XCTAssertEqual(found, [note.native])
            }
        }
    }

    func testBacklinks() throws {
        try eachVault { vault, expected in
            for note in expected.notes {
                let found = vault.backlinks(to: note.path).map { Fixture.Expected.Link(path: $0.note.path, mentions: $0.mentions) }
                XCTAssertEqual(found, expected.backlinks[note.path] ?? [], note.path)
            }
            for (target, path) in expected.resolved { XCTAssertEqual(vault.resolve(link: target), path, target) }
        }
    }

    /// The path-only query that graphs, counts and the "linked to" filter
    /// use names the same notes as the full backlinks, which also read a
    /// context line from each file (Astra report 03).
    func testLinkSourcesMatchBacklinks() throws {
        try eachVault { vault, expected in
            for note in expected.notes {
                let full = vault.backlinks(to: note.path).map(\.note.path)
                XCTAssertEqual(Set(vault.linkSources(of: note.path)), Set(full), note.path)
                XCTAssertEqual(vault.linkSources(of: note.path).count, full.count, "one row per source note: \(note.path)")
            }
        }
    }

    func testTagsAndTheirMembers() throws {
        try eachVault { vault, expected in
            func counts(_ tags: [Fixture.Expected.Tag]) -> [String: Int] { Dictionary(uniqueKeysWithValues: tags.map { ($0.tag, $0.count) }) }
            func counts(_ tags: [TagCount]) -> [String: Int] { Dictionary(uniqueKeysWithValues: tags.map { ($0.tag, $0.count) }) }
            XCTAssertEqual(counts(vault.tags()), counts(expected.tags))
            XCTAssertEqual(counts(vault.tags(excludingPrivate: true)), counts(expected.publicTags))
            for (tag, paths) in expected.members { XCTAssertEqual(vault.notes(tagged: tag).map(\.path).sorted(), paths, tag) }
        }
    }

    /// The Notes home counts a type's notes as the Mac's Types shelf does.
    @MainActor
    func testTypeCounts() async throws {
        var made: [(Vault, Fixture.Expected)] = []
        try eachVault { vault, expected in
            let copy = vault.root.appendingPathExtension("store")
            try FileManager.default.copyItem(at: vault.root, to: copy)
            made.append((Vault(root: copy), expected))
        }
        for (vault, expected) in made {
            defer {
                VaultIndex.forget(vault.root)
                try? FileManager.default.removeItem(at: vault.root)
            }
            let store = VaultStore(vault: vault, id: UUID().uuidString)
            await store.load()
            for (tag, count) in expected.tagCounts {
                XCTAssertEqual(store.noteCount(ofType: tag), count, tag)
                XCTAssertEqual(store.notes(ofType: tag).count, count, tag)
            }
        }
    }

    func testSearch() throws {
        try eachVault { vault, expected in
            for (query, paths) in expected.search {
                XCTAssertEqual(vault.search(query, limit: 1000).map(\.path), paths, query)
            }
        }
    }

    func testOpenTasks() throws {
        try eachVault { vault, expected in
            let wanted = expected.notes.filter { $0.kind != "template" }.flatMap { note in note.tasks.filter { !$0.checked }.map { "\(note.path)#\($0.offset)" } }
            XCTAssertEqual(vault.openTasks().map(\.id).sorted(), wanted.sorted())
        }
    }

    func testATickedRepeatLeavesTheNextOccurrence() throws {
        let fixture = try Self.fixture.get()
        for tick in fixture.repeats {
            let added = TaskRepeats.occurrences(from: tick.before, to: tick.after, today: fixture.today)
            let found = added.map { (tick.after as NSString).replacingCharacters(in: $0.range, with: $0.text) } ?? tick.after
            XCTAssertEqual(found, tick.expected)
        }
    }
}

/// The index follows the files, whoever wrote them.
final class VaultIndexTests: XCTestCase {
    private var root: URL!
    private var vault: Vault { Vault(root: root) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("index-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        VaultIndex.forget(root)
        try? FileManager.default.removeItem(at: root)
    }

    /// A write that tells nobody, as another app's is.
    private func put(_ path: String, _ text: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func testASaveIsFoundByTheNextQuestion() throws {
        try put("a.md", "# Alpha\n")
        XCTAssertEqual(vault.listNotes().map(\.title), ["Alpha"])
        let path = try vault.createNote(named: "Beta", body: "About [[Alpha]] and zebras #animals")
        XCTAssertEqual(vault.search("zebra").map(\.path), [path])
        XCTAssertEqual(vault.backlinks(to: "a.md").map(\.quotes), [[SourceQuote(offset: 8, pieces: [.words("About "), .here("Alpha"), .words(" and zebras #animals")])]])
        _ = try vault.save("# Beta\n\nNothing left.\n", to: path, base: try vault.read(path))
        XCTAssertEqual(vault.search("zebra"), [])
        XCTAssertEqual(vault.backlinks(to: "a.md"), [])
    }

    /// A listing of the vault held open once it started: what a sync that
    /// brings many notes is to a search. `letGo` lets it end.
    private func heldListing() async -> (letGo: () -> Void, listing: Task<Int, Never>) {
        let started = expectation(description: "the listing runs")
        started.assertForOverFulfill = false
        let hold = DispatchSemaphore(value: 0)
        let listing = Task.detached { [vault] in
            vault.listNotes { _ in
                started.fulfill()
                hold.wait()
                hold.signal()
            }.count
        }
        await fulfillment(of: [started], timeout: 10)
        return ({ hold.signal() }, listing)
    }

    /// A search on screen does not wait for notes being read; what an agent
    /// or a Shortcut asks does.
    func testASearchCanAnswerBeforeWhatIsBeingRead() async throws {
        try put("a.md", "# Alpha\n\nZebra.\n")
        _ = vault.listNotes()
        try put("b.md", "# Beta\n\nZebra.\n")
        let (letGo, listing) = await heldListing()
        let index = try XCTUnwrap(vault.index)
        XCTAssertTrue(index.isBehind)
        XCTAssertEqual(vault.search(.parse("zebra"), waits: false)?.map(\.path), ["a.md"])
        letGo()
        XCTAssertEqual(Set(vault.search("zebra").map(\.path)), ["a.md", "b.md"])
        let isSettled = await index.settled()
        XCTAssertTrue(isSettled)
        XCTAssertFalse(index.isBehind)
        _ = await listing.value
    }

    /// The page shows the first answer at once and the full one after it.
    @MainActor func testAPageSearchShowsTheRestOnceRead() async throws {
        try put("a.md", "# Alpha\n\nZebra.\n")
        _ = vault.listNotes()
        try put("b.md", "# Beta\n\nZebra.\n")
        let store = VaultStore(vault: vault, id: UUID().uuidString)
        let (letGo, listing) = await heldListing()
        var shown: [Set<String>] = []
        await store.lookup("zebra") { found in
            shown.append(Set(found.map(\.path)))
            letGo()
        }
        XCTAssertEqual(shown, [["a.md"], ["a.md", "b.md"]])
        await store.lookup("zebra") { shown.append(Set($0.map(\.path))) }
        XCTAssertEqual(shown.count, 3, "asked once when nothing is on its way")
        _ = await listing.value
    }

    /// A folder that cannot be read keeps the answer the page already has.
    @MainActor func testAPageKeepsItsAnswerWhenTheRestCannotBeRead() async throws {
        try put("a.md", "# Alpha\n\nZebra, [[Beta]].\n")
        try put("b.md", "# Beta\n")
        _ = vault.listNotes()
        let store = VaultStore(vault: vault, id: UUID().uuidString), beta = store.summary(at: "b.md")
        let away = root.appendingPathExtension("away")
        try FileManager.default.moveItem(at: root, to: away)
        defer { try? FileManager.default.moveItem(at: away, to: root) }
        vault.index?.wrote([".kore.json"])
        var shown: [[String]] = []
        await store.lookup("zebra") { shown.append($0.map(\.path)) }
        await store.backlinks(to: beta) { shown.append($0.map(\.note.path)) }
        XCTAssertEqual(shown, [["a.md"], ["a.md"]])
    }

    /// A search that hits only the note's H1 shows its first sentence, not
    /// the property line under the heading; a body hit shows its words.
    func testASearchRowSaysTheNotesWordsNeverItsPropertyLine() throws {
        try put("People/Ada Lovelace.md", "# Ada Lovelace\n\n- Type: #person\n\nLeads the design of Project Atlas. Likes short meetings.\n")
        XCTAssertEqual(vault.search("ada").first?.preview, "Leads the design of Project Atlas. Likes short meetings.")
        XCTAssertEqual(vault.search("meetings").first?.preview.contains("short meetings"), true)
    }

    /// A sentence copied from a long note finds that note first, ahead of
    /// short ones that hold the same common words apart; two notes with one
    /// title both show. Its row opens on the sentence.
    func testWordsAsTypedRankTheNoteThatSaysThemFirst() throws {
        let filler = (1...400).map { "- Highlight \($0) about wealth, leverage and judgment, and the long game. (Location \($0))" }.joined(separator: "\n")
        try put("Input/Readwise/Books/The Almanack.md", "# The Almanack\n\n\(filler)\n- Health, love, and your mission, in that order. Nothing else matters.\n")
        try put("Input/Books/The Almanack.md", "# The Almanack\n\nA summary of the book.\n")
        for n in 1...6 { try put("Journal/Day \(n).md", "# Day \(n)\n\nHealth first, and then your love. My mission today: ship. Nothing else? It matters.\n") }
        for (query, words) in [("Health, love, and your mission", "…Health, love, and your mission, in that order."),
                               ("Nothing else matters", "…Nothing else matters."), ("health, love", "…Health, love, and your mission")] {
            let first = vault.search(query, limit: 20).first
            XCTAssertEqual(first?.path, "Input/Readwise/Books/The Almanack.md", query)
            XCTAssertEqual(first?.preview.hasPrefix(words), true, first?.preview ?? "none")
        }
        XCTAssertEqual(Set(vault.search("almanack").map(\.path)), ["Input/Readwise/Books/The Almanack.md", "Input/Books/The Almanack.md"])
    }

    /// What full-text search cannot rank by itself: a word inside an
    /// unspaced title, a note kept out by a filter, and days from one
    /// template, which all score the same.
    func testRankingAsksTheNotesWhatTheWordsCannotSay() throws {
        try put("tokyo.md", "# 東京都の設計\n\nBuildings.\n")
        try put("other.md", "# Buildings\n\nAbout 設計.\n")
        XCTAssertEqual(vault.search("設計").map(\.path), ["tokyo.md", "other.md"], "a title before a body")
        XCTAssertEqual(vault.search("設計").map(\.preview), ["Buildings.", "About 設計."])
        XCTAssertEqual(vault.search("設計 -path:tokyo").map(\.path), ["other.md"])

        // More than any number of rows kept aside for equals.
        for day in 1...700 {
            let path = "Log \(day).md"
            try put(path, "# Log \(day)\n\nZebra seen.\n")
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(1_700_000_000 + day * 60))], ofItemAtPath: root.appendingPathComponent(path).path)
        }
        _ = vault.listNotes()
        XCTAssertEqual(vault.search("zebra", limit: 3).map(\.path), ["Log 700.md", "Log 699.md", "Log 698.md"], "the newest of equals")
        try put("Log 701.md", "# Log 701\n\nZebra seen.\n")
        vault.index?.wrote(["Log 701.md"])
        XCTAssertEqual(vault.search("zebra", limit: 2).map(\.path), ["Log 701.md", "Log 700.md"], "the one just written")
    }

    /// The index follows edits one by one and must end as if it had read the
    /// files once: every table, whatever the edits touched.
    func testManyEditsLeaveTheIndexARebuiltOneWouldBe() throws {
        var random = SeededRandom(seed: 20_261_222)
        func pick<T>(_ from: [T]) -> T { from.randomElement(using: &random)! }
        let names = (1...24).map { "Note \($0)" }
        func line() -> String {
            switch Int.random(in: 0..<9, using: &random) {
            case 0: "- [ ] Call \(pick(names)) #todo"
            case 1: "- [x] Done with [[\(pick(names))]]"
            case 2: "See [[\(pick(names))|them]] and [[Folder/\(pick(names))]]."
            case 3: "#\(pick(["work", "work/deep", "home"])) words"
            case 4: "![[assets/\(pick(["a", "b"])).png]]"
            case 5: "[link](\(pick(names)).md)"
            case 6: "## Heading"
            case 7: "Zebra crossing, perché no."
            default: ""
            }
        }
        func text(_ name: String) -> String {
            let properties = ["status: \(pick(["open", "done"]))", "aliases: [\(pick(names)) too]", "pinned: true", "private: true", "tags: [\(pick(["person", "work"]))]", "id: \(pick(names))"]
            let head = Bool.random(using: &random) ? "---\n" + properties.filter { _ in Int.random(in: 0..<3, using: &random) == 0 }.map { $0 + "\n" }.joined() + "---\n" : ""
            return head + "# \(name)\n\n" + (0..<Int.random(in: 0...8, using: &random)).map { _ in line() + "\n" }.joined()
        }
        let vault = vault
        _ = vault.listNotes()
        for _ in 0..<500 {
            let path = pick(["", "Folder/"]) + pick(names) + ".md", url = vault.url(for: path)
            let old = try? String(contentsOf: url, encoding: .utf8)
            switch Int.random(in: 0..<10, using: &random) {
            case 0: try? FileManager.default.removeItem(at: url)
            case 1...4 where old != nil: try put(path, old! + line() + "\n")
            case 5 where old != nil: try put(path, old!.replacingOccurrences(of: "- [ ]", with: "- [x]"))
            case 6: try put("assets/\(pick(["a", "b"])).png.kore.md", "---\nkoreAsset: true\n---\nA \(pick(["horse", "house"]))\n")
            default: try put(path, text((path as NSString).lastPathComponent.replacingOccurrences(of: ".md", with: "")))
            }
            Vault.wrote(url)
            for name in ["a", "b"] { Vault.wrote(vault.url(for: "assets/\(name).png.kore.md")) }
            // Mostly one edit at a time, now and then several read together.
            if Int.random(in: 0..<5, using: &random) > 0 { _ = vault.index?.rows("SELECT 1") { _ in } }
        }
        let followed = try contents(of: vault)
        VaultIndex.forget(root)
        XCTAssertEqual(followed, try contents(of: vault))
    }

    /// Every row of every table, and what full-text search finds, without
    /// the row numbers a rebuild gives out again.
    private func contents(of vault: Vault) throws -> [String: [String]] {
        let index = try XCTUnwrap(vault.index)
        var tables: [String: [String]] = [:]
        for table in ["descriptions", "note_claims", "aliases", "links", "tags", "note_properties", "attachments", "tasks"] {
            let columns = try index.current("SELECT name FROM pragma_table_info('\(table)')") { $0.text(0) }
            tables[table] = try index.current("SELECT \(columns.map { "quote(\($0))" }.joined(separator: " || '|' || ")) FROM \(table)") { $0.text(0) }.sorted()
        }
        let note = ["path", "path_key", "title", "title_key", "preview", "kind", "daily_date", "is_private", "is_pinned", "has_conflict", "mtime", "size", "note_id"]
        tables["notes"] = try index.current("""
            SELECT \(note.map { "quote(n.\($0))" }.joined(separator: " || '|' || ")) || quote(f.title) || quote(f.body)
            FROM notes n LEFT JOIN search_fts f ON f.rowid = n.id
            """) { $0.text(0) }.sorted()
        for word in ["zebra", "horse", "house", "open", "note", "call"] {
            tables["search " + word] = try index.current("SELECT n.path FROM search_fts JOIN notes n ON n.id = search_fts.rowid WHERE search_fts MATCH ?", [.text(word)]) { $0.text(0) }.sorted()
        }
        tables["orphans"] = try index.current("SELECT rowid FROM search_fts WHERE rowid NOT IN (SELECT id FROM notes)") { "\($0.int(0))" }
        return tables
    }

    /// Words remembered from a sentence, without the small ones between
    /// them, find the note that says them close together before short notes
    /// that hold them apart; as typed still comes before that.
    func testWordsCloseTogetherComeBeforeWordsApart() throws {
        let filler = (1...400).map { "- Highlight \($0) about wealth and the long game." }.joined(separator: "\n")
        let far = Array(repeating: "then", count: 12).joined(separator: " ")
        try put("Book.md", "# Book\n\n\(filler)\n- Health, love, and your mission, in that order.\n")
        try put("Apart.md", "# Apart\n\nHealth \(far) love \(far) mission.\n")
        try put("Title love.md", "# Mission of love and health\n\nNothing here.\n")
        for query in ["health love mission", "mission love health", "health love miss"] {
            let found = vault.search(query)
            XCTAssertEqual(found.map(\.path), ["Title love.md", "Book.md", "Apart.md"], query)
            XCTAssertEqual(found.dropFirst().first?.preview.hasPrefix("…Health, love, and your mission"), true, found.dropFirst().first?.preview ?? "none")
        }
        try put("Typed.md", "# Typed\n\n\(filler)\n- Say health love mission.\n")
        vault.index?.wrote(["Typed.md"])
        XCTAssertEqual(vault.search("health love mission").map(\.path), ["Title love.md", "Typed.md", "Book.md", "Apart.md"])
    }

    /// What full-text search cannot rank by itself: a word inside an
    /// unspaced title, a note kept out by a filter, and days from one
    /// template, which all score the same.
    func testRankingAsksTheNotesWhatTheWordsCannotSay() throws {
        try put("tokyo.md", "# 東京都の設計\n\nBuildings.\n")
        try put("other.md", "# Buildings\n\nAbout 設計.\n")
        XCTAssertEqual(vault.search("設計").map(\.path), ["tokyo.md", "other.md"], "a title before a body")
        XCTAssertEqual(vault.search("設計").map(\.preview), ["Buildings.", "About 設計."])
        XCTAssertEqual(vault.search("設計 -path:tokyo").map(\.path), ["other.md"])

        // More than any number of rows kept aside for equals.
        for day in 1...700 {
            let path = "Log \(day).md"
            try put(path, "# Log \(day)\n\nZebra seen.\n")
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(1_700_000_000 + day * 60))], ofItemAtPath: root.appendingPathComponent(path).path)
        }
        _ = vault.listNotes()
        XCTAssertEqual(vault.search("zebra", limit: 3).map(\.path), ["Log 700.md", "Log 699.md", "Log 698.md"], "the newest of equals")
        try put("Log 701.md", "# Log 701\n\nZebra seen.\n")
        vault.index?.wrote(["Log 701.md"])
        XCTAssertEqual(vault.search("zebra", limit: 2).map(\.path), ["Log 701.md", "Log 700.md"], "the one just written")
    }

    /// The index follows edits one by one and must end as if it had read the
    /// files once: every table, whatever the edits touched.
    func testManyEditsLeaveTheIndexARebuiltOneWouldBe() throws {
        var random = SeededRandom(seed: 20_261_222)
        func pick<T>(_ from: [T]) -> T { from.randomElement(using: &random)! }
        let names = (1...24).map { "Note \($0)" }
        func line() -> String {
            switch Int.random(in: 0..<9, using: &random) {
            case 0: "- [ ] Call \(pick(names)) #todo"
            case 1: "- [x] Done with [[\(pick(names))]]"
            case 2: "See [[\(pick(names))|them]] and [[Folder/\(pick(names))]]."
            case 3: "#\(pick(["work", "work/deep", "home"])) words"
            case 4: "![[assets/\(pick(["a", "b"])).png]]"
            case 5: "[link](\(pick(names)).md)"
            case 6: "## Heading"
            case 7: "Zebra crossing, perché no."
            default: ""
            }
        }
        func text(_ name: String) -> String {
            let properties = ["status: \(pick(["open", "done"]))", "aliases: [\(pick(names)) too]", "pinned: true", "private: true", "tags: [\(pick(["person", "work"]))]", "id: \(pick(names))"]
            let head = Bool.random(using: &random) ? "---\n" + properties.filter { _ in Int.random(in: 0..<3, using: &random) == 0 }.map { $0 + "\n" }.joined() + "---\n" : ""
            return head + "# \(name)\n\n" + (0..<Int.random(in: 0...8, using: &random)).map { _ in line() + "\n" }.joined()
        }
        let vault = vault
        _ = vault.listNotes()
        for _ in 0..<500 {
            let path = pick(["", "Folder/"]) + pick(names) + ".md", url = vault.url(for: path)
            let old = try? String(contentsOf: url, encoding: .utf8)
            switch Int.random(in: 0..<10, using: &random) {
            case 0: try? FileManager.default.removeItem(at: url)
            case 1...4 where old != nil: try put(path, old! + line() + "\n")
            case 5 where old != nil: try put(path, old!.replacingOccurrences(of: "- [ ]", with: "- [x]"))
            case 6: try put("assets/\(pick(["a", "b"])).png.kore.md", "---\nkoreAsset: true\n---\nA \(pick(["horse", "house"]))\n")
            default: try put(path, text((path as NSString).lastPathComponent.replacingOccurrences(of: ".md", with: "")))
            }
            Vault.wrote(url)
            for name in ["a", "b"] { Vault.wrote(vault.url(for: "assets/\(name).png.kore.md")) }
            // Mostly one edit at a time, now and then several read together.
            if Int.random(in: 0..<5, using: &random) > 0 { _ = vault.index?.rows("SELECT 1") { _ in } }
        }
        let followed = try contents(of: vault)
        VaultIndex.forget(root)
        XCTAssertEqual(followed, try contents(of: vault))
    }

    /// Every row of every table, and what full-text search finds, without
    /// the row numbers a rebuild gives out again.
    private func contents(of vault: Vault) throws -> [String: [String]] {
        let index = try XCTUnwrap(vault.index)
        var tables: [String: [String]] = [:]
        for table in ["descriptions", "note_claims", "aliases", "links", "tags", "note_properties", "attachments", "tasks"] {
            let columns = try index.current("SELECT name FROM pragma_table_info('\(table)')") { $0.text(0) }
            tables[table] = try index.current("SELECT \(columns.map { "quote(\($0))" }.joined(separator: " || '|' || ")) FROM \(table)") { $0.text(0) }.sorted()
        }
        let note = ["path", "path_key", "title", "title_key", "preview", "kind", "daily_date", "is_private", "is_pinned", "has_conflict", "mtime", "size", "note_id"]
        tables["notes"] = try index.current("""
            SELECT \(note.map { "quote(n.\($0))" }.joined(separator: " || '|' || ")) || quote(f.title) || quote(f.body)
            FROM notes n LEFT JOIN search_fts f ON f.rowid = n.id
            """) { $0.text(0) }.sorted()
        for word in ["zebra", "horse", "house", "open", "note", "call"] {
            tables["search " + word] = try index.current("SELECT n.path FROM search_fts JOIN notes n ON n.id = search_fts.rowid WHERE search_fts MATCH ?", [.text(word)]) { $0.text(0) }.sorted()
        }
        tables["orphans"] = try index.current("SELECT rowid FROM search_fts WHERE rowid NOT IN (SELECT id FROM notes)") { "\($0.int(0))" }
        return tables
    }

    /// A folder's filter hears of every note under it whose text says the
    /// words, however many, the best hundred with the sentence. What it asks
    /// is plain words, never a search operator.
    @MainActor func testAFolderFilterFindsEveryNoteThatSaysTheWords() async throws {
        let filler = Array(repeating: "Wealth and the long game.", count: 80).joined(separator: " ")
        for number in 1...120 { try put("Books/Note \(number).md", "# Note \(number)\n\n\(filler)\n\nNothing else matters.\n") }
        try put("Books/Deep/Inner.md", "# Inner\n\nNothing else matters.\n")
        try put("Other.md", "# Other\n\nNothing else matters.\n")
        let store = VaultStore(vault: vault, id: "test-folder-filter")
        let found = await store.words(saying: "nothing else", under: "Books")
        XCTAssertEqual(found.count, 121)
        XCTAssertNil(found["Other.md"])
        XCTAssertEqual(found.values.filter { $0.hasSuffix("Nothing else matters.") }.count, 100)
        let literal = await store.words(saying: "-nothing", under: "Books")
        XCTAssertEqual(literal.count, 121)
        let everywhere = await store.words(saying: "nothing else", under: "")
        XCTAssertEqual(everywhere.count, 122)
    }

    func testWhatSyncWritesIsReadWhenItSaysSo() throws {
        XCTAssertEqual(vault.listNotes(), [])
        try put("new.md", "# From the Mac\n\nzebra\n")
        vault.index?.wrote(["new.md"])
        XCTAssertEqual(vault.search("zebra").map(\.title), ["From the Mac"])
        try FileManager.default.removeItem(at: root.appendingPathComponent("new.md"))
        vault.index?.wrote(["new.md"])
        XCTAssertEqual(vault.search("zebra"), [])
    }

    /// A note renamed differently on two devices is two files with one `id`
    /// (Tauri's sync fork): both are listed, a lone id is not.
    func testFilesThatClaimOneIdAreListedForReview() throws {
        try put("Plan.md", "---\nid: n-42\n---\n# Plan\n")
        try put("Projects/Plan v2.md", "---\nid: n-42\n---\n# Plan v2\n")
        try put("Other.md", "---\nid: n-7\n---\n# Other\n")
        XCTAssertEqual(vault.duplicateNoteIds(), [DuplicateNoteID(id: "n-42", paths: ["Plan.md", "Projects/Plan v2.md"])])
    }

    private static let clash = "# Plan\n\n<<<<<<< Mac\nMonday\n=======\nTuesday\n>>>>>>> iPhone\n"

    /// Any kind of note with a sync's markers needs review; markers shown
    /// inside a code block are an example, not a clash.
    func testNotesWithConflictMarkersNeedReview() throws {
        try put("plan.md", Self.clash)
        try put("daily/2026-12-18.md", Self.clash.replacingOccurrences(of: "# Plan\n\n", with: ""))
        try put("how-git-works.md", "```\n" + Self.clash + "```\n")
        XCTAssertEqual(vault.conflictedNotes().map(\.path), ["daily/2026-12-18.md", "plan.md"])
        _ = try vault.save(ConflictMarkers.resolve(Self.clash, keep: .ours), to: "plan.md", base: Self.clash)
        XCTAssertEqual(vault.conflictedNotes().map(\.path), ["daily/2026-12-18.md"])
    }

    /// The store's list follows what sync brings, a resolved note, a folder
    /// that moves and a note that goes.
    @MainActor func testTheReviewListFollowsTheNotes() async throws {
        try put("work/plan.md", Self.clash)
        let store = VaultStore(vault: vault, id: "review")
        await store.load()
        XCTAssertEqual(store.conflicts, [ConflictedNote(path: "work/plan.md", title: "Plan")])
        try put("b.md", Self.clash)
        await store.notesChangedOnDisk(["b.md"], removed: [])
        XCTAssertEqual(store.conflicts.map(\.path), ["b.md", "work/plan.md"])
        try await store.moveFolder("work", to: "home")
        XCTAssertEqual(store.conflicts.map(\.path), ["b.md", "home/plan.md"])
        store.didSave(path: "home/plan.md", text: "# Plan\n\nMonday\n")
        XCTAssertEqual(store.conflicts.map(\.path), ["b.md"])
        let b = try XCTUnwrap(store.note(at: "b.md"))
        let moved = try await store.move(b, toFolder: "home")
        let deadline = Date().addingTimeInterval(5)
        while store.conflicts.map(\.path) != [moved.path], Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(store.conflicts.map(\.path), ["home/b.md"], "one entry, at its new place")
        store.noteRemovedOnDisk(moved.path)
        XCTAssertEqual(store.conflicts, [])
    }

    func testEditsMadeOutsideAreFoundOnTheNextListing() throws {
        try put("a.md", "# One\n")
        XCTAssertEqual(vault.listNotes().map(\.title), ["One"])
        try put("a.md", "# Another\n")
        try put("b.md", "# Two\n")
        XCTAssertEqual(Set(vault.listNotes().map(\.title)), ["Another", "Two"])
    }

    func testAFolderMoveAndTrash() throws {
        try put("Work/Plan.md", "# Plan\n\nzebra\n")
        try put("link.md", "[[Work/Plan]]\n")
        _ = vault.listNotes()
        XCTAssertEqual(try vault.moveFolder("Work", to: "Archive"), ["link.md"])
        XCTAssertEqual(vault.search("zebra").map(\.path), ["Archive/Plan.md"])
        XCTAssertEqual(vault.backlinks(to: "Archive/Plan.md").map(\.note.path), ["link.md"])
        _ = try vault.trashFolder("Archive")
        XCTAssertEqual(vault.search("zebra"), [])
        _ = try vault.trash("link.md")
        XCTAssertEqual(vault.listNotes(), [])
    }

    /// A folder with a dot in its name is still a folder.
    func testAFolderNamedLikeAFileLeavesTheIndexWithItsNotes() throws {
        try put("Kore 2.0/Plan.md", "# Plan\n\nzebra\n")
        _ = vault.listNotes()
        _ = try vault.moveFolder("Kore 2.0", to: "Kore 3.0")
        XCTAssertEqual(vault.search("zebra").map(\.path), ["Kore 3.0/Plan.md"])
        _ = try vault.trashFolder("Kore 3.0")
        XCTAssertEqual(vault.search("zebra"), [])
    }

    /// iOS spells its folders with `/private` in front, and Foundation drops
    /// it only from files still there: a deleted one must be recognised too.
    func testADeletedFileIsTheSameVaultsWithOrWithoutPrivate() throws {
        let long = URL(fileURLWithPath: "/private/tmp/kore-index-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: long, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: long); VaultIndex.forget(long) }
        let vault = Vault(root: long)
        try "# Plan\n\nzebra\n".write(to: long.appendingPathComponent("Plan.md"), atomically: true, encoding: .utf8)
        XCTAssertEqual(vault.search("zebra").map(\.path), ["Plan.md"])
        try FileManager.default.removeItem(at: long.appendingPathComponent("Plan.md"))
        Vault.wrote(long.appendingPathComponent("Plan.md"))
        XCTAssertEqual(vault.search("zebra"), [])
    }

    /// A note nested beyond reason is read as far as it makes sense; it used
    /// to fill the stack, and the app with it, on every launch.
    func testNestingWithoutEndIsPlainText() throws {
        let deep = [
            String(repeating: "> ", count: 3000) + "zebra", String(repeating: "- ", count: 3000) + "zebra",
            (0..<1000).map { String(repeating: "  ", count: $0) + "- zebra" }.joined(separator: "\n"),
            "---\na: " + String(repeating: "[", count: 3000) + "\n---\nzebra",
            String(repeating: "![", count: 3000) + "zebra" + String(repeating: "](b)", count: 3000),
            String(repeating: "*a _b ", count: 1500) + "zebra" + String(repeating: "_ *", count: 1500),
        ]
        for (n, text) in deep.enumerated() { try put("\(n).md", text + "\n") }
        XCTAssertEqual(vault.search("zebra").count, deep.count)
    }

    /// The note with a mistake in its properties is as private as it says.
    func testAMistakeInThePropertiesKeepsANotePrivate() throws {
        for (n, yaml) in ["title: Plan: v2\nprivate: true", "private: yes # here\ntags: [a", "sensitivity: private\nfoo: [x", "private: false\nprivate: true"].enumerated() {
            try put("\(n).md", "---\n\(yaml)\n---\n#secret\n")
        }
        XCTAssertEqual(vault.tags().map(\.count), [4])
        XCTAssertEqual(vault.tags(excludingPrivate: true), [])
        XCTAssertFalse(NoteFrontmatter("---\ntitle: Plan: v2\n  private: true\n---\n").isPrivate)
    }

    /// Another daily folder makes other notes the daily ones.
    func testADailyFolderChangeReadsTheVaultAgain() throws {
        try put("Log/2026-01-05.md", "#work\n")
        XCTAssertEqual(vault.listNotes().count, 1)
        XCTAssertEqual(vault.tags().map(\.count), [1])
        try put(".kore.json", #"{"daily": {"folder": "Log", "format": "YYYY-MM-DD"}}"#)
        Vault.wrote(root.appendingPathComponent(".kore.json"))
        XCTAssertEqual(vault.tags(), [])
        XCTAssertEqual(vault.listNotes(), [])
    }

    func testADamagedFileIsBuiltAgain() throws {
        try put("a.md", "# Alpha\n")
        _ = vault.listNotes()
        let file = root.appendingPathComponent(".index-test.sqlite")
        try Data("not a database, long enough to be read as one".utf8).write(to: file)
        let index = VaultIndex(root: root, file: file)
        XCTAssertEqual(index.rows("SELECT title FROM notes", [], { $0.text(0) }), ["Alpha"])
    }

    /// Damage past the first page shows only once something reads it.
    func testAFileDamagedInsideIsBuiltAgain() throws {
        for n in 0..<50 { try put("\(n).md", "# Note \(n)\n\nzebra \(n)\n") }
        let file = root.appendingPathComponent(".index-test.sqlite")
        func titles(_ index: VaultIndex) -> Int { index.rows("SELECT title FROM notes", [], { $0.text(0) }).count }
        autoreleasepool { XCTAssertEqual(titles(VaultIndex(root: root, file: file)), 50) }
        let handle = try FileHandle(forUpdating: file)
        let size = try handle.seekToEnd()
        try handle.seek(toOffset: 4096)
        try handle.write(contentsOf: Data(repeating: 0xA5, count: Int(size) - 4096))
        try handle.close()
        let index = VaultIndex(root: root, file: file)
        XCTAssertEqual(titles(index), 50)
    }

    /// An index that cannot be made says so: "no tasks" would drop every reminder.
    func testAnIndexThatFailsIsNotAnEmptyVault() throws {
        try put("a.md", "- [ ] Call Ada\n")
        try put("taken", "a file where the index wants its folder")
        let index = VaultIndex(root: root, file: root.appendingPathComponent("taken/index.sqlite"))
        XCTAssertThrowsError(try index.current("SELECT 1 FROM tasks", [], { _ in }))
    }

    /// `"foo\` with nothing after it: the note is listed, not the end of the app.
    func testAnUnclosedQuoteInThePropertiesIsAMistake() throws {
        try put("a.md", "---\ntitle: \"foo\\\n---\nBody\n")
        XCTAssertEqual(vault.listNotes().map(\.path), ["a.md"])
    }

    /// Settings that cannot be read now are not settings that say nothing.
    func testSettingsThatCannotBeReadAreLeftAlone() throws {
        for day in ["2026-01-05", "2026-01-06"] { try put("Log/\(day).md", "# Day\n") }
        let settings = root.appendingPathComponent(".kore.json"), standIn = root.appendingPathComponent("..kore.json.icloud")
        try Data().write(to: standIn)
        _ = vault.listNotes()
        XCTAssertFalse(FileManager.default.fileExists(atPath: settings.path))
        try FileManager.default.removeItem(at: standIn)
        _ = vault.listNotes()
        XCTAssertTrue(try String(contentsOf: settings, encoding: .utf8).contains("Log"), "found once it can be")
    }

    func testADateThatIsNoneIsNoDay() throws {
        for folder in ["A", "B"] { try put("\(folder)/0000-00-10 Monday.md", "# No day\n") }
        XCTAssertEqual(vault.listNotes().count, 2)
    }

    /// A Mac's disk finds the note by its old name too; the index has one.
    func testANameThatOnlyChangesItsCapitals() throws {
        try put("Plan.md", "zebra #work\n")
        _ = vault.listNotes()
        _ = try vault.rename("Plan.md", to: "plan")
        XCTAssertEqual(vault.search("zebra").map(\.path), ["plan.md"])
        XCTAssertEqual(vault.tags(members: false).map(\.count), [1])
    }

    /// A cloud model cannot ask what a private note names.
    func testAPrivateNotesLinksStayPrivate() throws {
        try put("Secret.md", "---\nprivate: true\n---\n[[Ada]]\n")
        try put("Ada.md", "# Ada\n")
        let query = "linked-from:Secret"
        XCTAssertEqual(VaultTools(vault: vault, allowPrivate: true).search(query, limit: 5).activity.paths, ["Ada.md"])
        XCTAssertEqual(VaultTools(vault: vault, allowPrivate: false).search(query, limit: 5).activity.paths, [])
    }

    /// The first build and one note's update on a big vault (`KORE_PERF_VAULT`).
    func testTimings() throws {
        guard let path = ProcessInfo.processInfo.environment["KORE_PERF_VAULT"] else { throw XCTSkip("set KORE_PERF_VAULT to time the index") }
        let vault = Vault(root: URL(fileURLWithPath: path))
        VaultIndex.forget(vault.root)
        func ms(_ body: () throws -> Void) rethrows -> Double {
            let start = ContinuousClock.now
            try body()
            return Double((ContinuousClock.now - start) / .microseconds(1)) / 1000
        }
        var notes: [NoteSummary] = []
        let build = ms { notes = vault.listNotes() }
        let again = ms { _ = vault.listNotes() }
        let note = try XCTUnwrap(notes.first { $0.path.hasPrefix("Projects/") }).path
        let text = try vault.read(note)
        defer { try? text.write(to: vault.url(for: note), atomically: true, encoding: .utf8) }
        let updates = try (0..<20).map { i in
            try (text + "\nEdit \(i).\n").write(to: vault.url(for: note), atomically: true, encoding: .utf8)
            return ms { Vault.wrote(vault.url(for: note)); _ = vault.index?.rows("SELECT 1", [], { _ in }) }
        }.sorted()
        let searches = ["a", "an", "project", "weekly review", "#work"].map { query in "\(query) \(Int(ms { _ = vault.search(query, limit: 100) }))" }
        print("[index-perf] notes \(notes.count), first build \(Int(build)) ms, listing again \(Int(again)) ms, one note \(updates[10]) ms, search (ms): \(searches.joined(separator: ", "))")
    }
}

/// The same numbers on every run, so a failure can be run again.
private struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return (state ^ (state >> 29)) &* 0xBF58_476D_1CE4_E5B9
    }
}

final class UnitPatternTests: XCTestCase {
    /// Only a match right at the index counts, and none reads as nil.
    func testALengthIsOfAMatchAtTheIndex() {
        let tag = UnitPattern("<[a-z]+>")
        XCTAssertEqual(tag.length(in: "<b> <i>", at: 0), 3)
        XCTAssertEqual(tag.length(in: "<b> <i>", at: 4), 3)
        XCTAssertNil(tag.length(in: "<b> <i>", at: 1))
        XCTAssertNil(tag.length(in: "y< 6\"", at: 0))
        XCTAssertNil(tag.length(in: "y< 6\"", at: 1))
        XCTAssertFalse(tag.matches("y< 6\""))
        XCTAssertTrue(tag.matches("a <b>"))
    }

    func testALoneAngleBracketIsWords() {
        XCTAssertEqual(IndexedNote(path: "a.md", source: "# y< 6\"\n\ny< 6\"\n", layout: .standard).title, "y< 6\"")
    }
}
