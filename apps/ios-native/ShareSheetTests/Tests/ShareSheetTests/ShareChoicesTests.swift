import XCTest

@testable import ShareSheet

/// Pins the share sheet's choices: the looks `capture-envelope.ts` names, and
/// the note list the app publishes.
final class ShareChoicesTests: XCTestCase {
    func testContentKindTreatsXPostsAndYouTubeAsPlayersAndEverythingElseAsAPage() {
        XCTAssertEqual(ShareContentKind.of(url: "https://x.com/someone/status/123?s=20"), .post)
        XCTAssertEqual(ShareContentKind.of(url: "https://mobile.twitter.com/someone/status/1"), .post)
        XCTAssertEqual(ShareContentKind.of(url: "https://x.com/someone"), .page)
        XCTAssertEqual(ShareContentKind.of(url: "https://www.youtube.com/watch?v=abc"), .video)
        XCTAssertEqual(ShareContentKind.of(url: "https://youtu.be/abc"), .video)
        XCTAssertEqual(ShareContentKind.of(url: "https://example.com/x.com/a/status/1"), .page)
        XCTAssertEqual(ShareContentKind.xHandle(of: "https://x.com/someone/status/123"), "someone")
        XCTAssertEqual(ShareContentKind.post.defaultLook, .text)
        XCTAssertEqual(ShareContentKind.post.looks, [.link, .text, .embed])
        XCTAssertEqual(ShareLook.text.label(for: .post), "Post")
        XCTAssertEqual(ShareLook.embed.label(for: .post), "Embed")
        XCTAssertEqual(ShareContentKind.page.looks, [.link, .compact, .card, .large, .text])
    }

    func testLookRawValuesAreExactlyTheSchemaMembers() {
        XCTAssertEqual(
            Set(ShareLook.allCases.map(\.rawValue)),
            ["link", "card", "compact", "large", "embed", "text"])
    }

    func testTargetsDecodeTheAppSnapshotAndSearchTitlesStartingWithTheQueryFirst() throws {
        let snapshot = """
            {"version":1,"newNoteFolder":"notes",
             "notes":[{"path":"a/Weekly review.md","title":"Weekly review","mtime":3},
                      {"path":"Kore.md","title":"Kore","mtime":2},
                      {"path":"b/Città.md","title":"Città e review","mtime":1}],
             "folders":[{"path":"a","count":1}]}
            """
        let targets = try JSONDecoder().decode(ShareTargets.self, from: Data(snapshot.utf8))
        XCTAssertEqual(targets.search("").map(\.title), ["Weekly review", "Kore", "Città e review"])
        XCTAssertEqual(targets.search("REVIEW").map(\.title), ["Weekly review", "Città e review"])
        XCTAssertEqual(targets.search("citta").map(\.title), ["Città e review"])
        XCTAssertEqual(targets.notes.first?.folder, "a")
        XCTAssertEqual(targets.notes[1].folder, "")
    }

    func testPreferencesRememberTheLastChoicesAndDropANoteThatIsGone() throws {
        let suite = "share-choices-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = SharePreferences(defaults: defaults)
        let kore = ShareTargets.Note(path: "Kore.md", title: "Kore", mtime: 1)
        let targets = ShareTargets(version: 1, notes: [kore], folders: [], newNoteFolder: "notes")

        XCTAssertEqual(preferences.look(for: .page), .card)
        XCTAssertEqual(preferences.destination(pageTitle: "Page", targets: targets), .daily)

        preferences.remember(look: .large, for: .page)
        preferences.remember(destination: .note(path: "Kore.md", title: "Kore"))
        XCTAssertEqual(preferences.look(for: .page), .large)
        XCTAssertEqual(preferences.look(for: .post), .text)
        // The embed an older sheet remembered as its default is not a choice.
        defaults.set("embed", forKey: "share.look.post")
        XCTAssertEqual(preferences.look(for: .post), .text)
        preferences.remember(look: .embed, for: .post)
        XCTAssertEqual(preferences.look(for: .post), .embed)
        XCTAssertEqual(
            preferences.destination(pageTitle: "Page", targets: targets),
            .note(path: "Kore.md", title: "Kore"))
        XCTAssertEqual(preferences.destination(pageTitle: "Page", targets: .empty), .daily)

        preferences.remember(destination: .new(title: "Old", folder: "Input"))
        XCTAssertEqual(
            preferences.destination(pageTitle: "Page", targets: targets),
            .new(title: "Page", folder: "Input"))
    }

    func testFolderTreeListsOneLevelAtATimeWithSetAsideFoldersLast() {
        let targets = ShareTargets(
            version: 1,
            notes: [],
            folders: [
                .init(path: "Input", count: 5),
                .init(path: "Input/Videos", count: 3),
                .init(path: "Input/Videos/2026", count: 1),
                .init(path: "Input/Clippings", count: 2),
                .init(path: "_system", count: 9),
                .init(path: "Active", count: 4),
                .init(path: "Archive", count: 7),
            ],
            newNoteFolder: "inbox")
        XCTAssertEqual(targets.subfolders(of: "").map(\.path), ["Active", "Input", "_system", "Archive"])
        XCTAssertEqual(targets.subfolders(of: "Input").map(\.path), ["Input/Clippings", "Input/Videos"])
        XCTAssertEqual(targets.subfolderCount(of: "Input"), 2)
        XCTAssertEqual(targets.noteCount(in: "Input/Videos"), 3)
        XCTAssertEqual(ShareTargets.breadcrumb("Input/Videos"), "Input \u{203A} Videos")
        XCTAssertEqual(ShareTargets.breadcrumb(""), "Vault")
        XCTAssertEqual(targets.searchFolders("vid").map(\.path), ["Input/Videos", "Input/Videos/2026"])
        XCTAssertEqual(targets.searchFolders("input 2026").map(\.path), ["Input/Videos/2026"])
        XCTAssertEqual(targets.searchFolders("").map(\.path), [])
    }

    func testRecentFoldersPutTheLastUsedFirstAndDropFoldersThatAreGone() throws {
        let suite = "share-recent-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = SharePreferences(defaults: defaults)
        let targets = ShareTargets(
            version: 1, notes: [],
            folders: [.init(path: "Input/Videos", count: 1), .init(path: "inbox", count: 1)],
            newNoteFolder: "inbox")
        XCTAssertEqual(preferences.recentFolders(targets: targets), ["inbox"])
        preferences.remember(destination: .new(title: "A", folder: "Gone"))
        preferences.remember(destination: .new(title: "B", folder: "Input/Videos"))
        XCTAssertEqual(preferences.recentFolders(targets: targets), ["Input/Videos", "inbox"])
    }
}
