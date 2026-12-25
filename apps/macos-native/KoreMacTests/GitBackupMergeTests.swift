import XCTest
@testable import Kore_Native

/// Git backup never lets one device's writing win silently (gap G1, Tauri's
/// git/merge.rs): what both sides changed is merged when it can be, kept
/// with both versions marked for review when it can't, and an edit beats a
/// deletion. Each case is a real repository pair: this Mac and another
/// device, both pushing to one bare remote in a temporary folder.
final class GitBackupMergeTests: XCTestCase {
    private var base: URL!
    private var mac: URL { base.appending(path: "mac") }
    private var other: URL { base.appending(path: "other") }

    override func setUpWithError() throws {
        try XCTSkipUnless(NoteGit.available, "Git is needed for the backup")
        base = FileManager.default.temporaryDirectory.appending(path: "git-backup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        git(base, "init", "-q", "--bare", "-b", "main", "remote.git")
        git(base, "clone", "-q", base.appending(path: "remote.git").path, "mac")
        git(mac, "symbolic-ref", "HEAD", "refs/heads/main")
        write(mac, "Plan.md", "# Plan\n\nMonday\n\nNotes\n")
        write(mac, "photo.png", "png one")
        write(mac, "Old.md", "# Old\n\nkeep me\n")
        XCTAssertEqual(run(), .ok)
        git(base, "clone", "-q", base.appending(path: "remote.git").path, "other")
    }

    override func tearDownWithError() throws {
        if let base { try? FileManager.default.removeItem(at: base) }
    }

    // MARK: Cases

    /// Open from GitHub: the clone holds the notes and syncs with where it
    /// came from; a folder that has something in it is left alone.
    func testAVaultFromGitHubIsAClone() throws {
        let remote = base.appending(path: "remote.git").path, vault = base.appending(path: "Opened")
        try VaultFromGitHub.fetch(from: remote, to: vault)
        XCTAssertEqual(read(vault, "Plan.md"), read(mac, "Plan.md"))
        XCTAssertEqual(git(vault, "remote", "get-url", "origin"), remote)

        write(vault, "Plan.md", "# Mine\n")
        XCTAssertThrowsError(try VaultFromGitHub.fetch(from: remote, to: vault)) {
            XCTAssertEqual($0.localizedDescription, "A folder named “Opened” already exists there. Choose another location.")
        }
        XCTAssertEqual(read(vault, "Plan.md"), "# Mine\n")
        XCTAssertThrowsError(try VaultFromGitHub.fetch(from: remote + "-gone", to: base.appending(path: "Nowhere")))
    }

    /// Both changed the same line: the note keeps both, this Mac's first,
    /// as Kore merges it (Tauri's auto-merge after git/merge.rs), and both
    /// devices end on the same text.
    func testTheSameLineChangedOnBothKeepsBoth() throws {
        write(other, "Plan.md", "# Plan\n\nTuesday\n\nNotes\n")
        otherPushes()
        write(mac, "Plan.md", "# Plan\n\nWednesday\n\nNotes\n")
        XCTAssertEqual(run(), .ok)

        XCTAssertEqual(read(mac, "Plan.md"), "# Plan\n\nWednesday\nTuesday\n\nNotes\n")
        XCTAssertEqual(git(mac, "status", "--porcelain"), "", "the merge is committed, nothing left half-done")
        git(other, "pull", "-q")
        XCTAssertEqual(read(other, "Plan.md"), read(mac, "Plan.md"))
    }

    /// A note that Kore's merge can't take (one side already holds markers)
    /// keeps git's markers, labelled "this device" and "other device", is
    /// committed, and needs review.
    func testANoteTheMergeCantTakeIsMarkedForReview() throws {
        write(other, "Plan.md", "# Plan\n\n<<<<<<< Mac\nA\n=======\nB\n>>>>>>> iPhone\n\nNotes\n")
        otherPushes()
        write(mac, "Plan.md", "# Plan\n\nWednesday\n\nNotes\n")
        XCTAssertEqual(run(), .ok)

        let note = read(mac, "Plan.md")
        XCTAssertTrue(note.contains("<<<<<<< this device\n"), note)
        XCTAssertTrue(note.contains(">>>>>>> other device\n"), note)
        XCTAssertTrue(note.contains("Wednesday"), note)
        XCTAssertTrue(ConflictMarkers.present(in: note))
        XCTAssertEqual(git(mac, "status", "--porcelain"), "")
    }

    /// Different lines changed: one note with both edits, nothing to review.
    func testDifferentLinesChangedOnBothMergeQuietly() throws {
        write(other, "Plan.md", "# Plan\n\nTuesday\n\nNotes\n")
        otherPushes()
        write(mac, "Plan.md", "# Plan\n\nMonday\n\nNotes from the Mac\n")
        XCTAssertEqual(run(), .ok)
        XCTAssertEqual(read(mac, "Plan.md"), "# Plan\n\nTuesday\n\nNotes from the Mac\n")
    }

    /// Deleted on the other device, edited here: the edit stays.
    func testAnEditHereBeatsADeletionThere() throws {
        git(other, "rm", "-q", "Old.md")
        otherPushes()
        write(mac, "Old.md", "# Old\n\nkeep me, edited\n")
        XCTAssertEqual(run(), .ok)
        XCTAssertEqual(read(mac, "Old.md"), "# Old\n\nkeep me, edited\n")
        XCTAssertEqual(git(mac, "ls-files", "Old.md"), "Old.md")
    }

    /// Edited there, deleted here: their writing comes back.
    func testAnEditThereBeatsADeletionHere() throws {
        write(other, "Old.md", "# Old\n\nkeep me, from the phone\n")
        otherPushes()
        try FileManager.default.removeItem(at: mac.appending(path: "Old.md"))
        XCTAssertEqual(run(), .ok)
        XCTAssertEqual(read(mac, "Old.md"), "# Old\n\nkeep me, from the phone\n")
    }

    /// A picture changed on both: this Mac's stays, the other's sits beside it.
    func testAFileChangedOnBothKeepsTheOtherCopyBesideIt() throws {
        write(other, "photo.png", "png from the phone\u{0}")
        otherPushes()
        write(mac, "photo.png", "png from the mac\u{0}")
        XCTAssertEqual(run(), .ok)
        XCTAssertEqual(read(mac, "photo.png"), "png from the mac\u{0}")
        XCTAssertEqual(read(mac, "photo (conflict).png"), "png from the phone\u{0}")
        XCTAssertEqual(git(mac, "log", "-1", "--format=%s"), "Merge changes from other devices (conflicts to review)")

        // A second clash on the same file never writes over the first copy.
        git(other, "pull", "-q", "--no-rebase")
        write(other, "photo.png", "png from the phone, again\u{0}")
        otherPushes()
        write(mac, "photo.png", "png from the mac, again\u{0}")
        XCTAssertEqual(run(), .ok)
        XCTAssertEqual(read(mac, "photo (conflict).png"), "png from the phone\u{0}")
        XCTAssertEqual(read(mac, "photo (conflict 2).png"), "png from the phone, again\u{0}")
    }

    /// A note saved while GitHub's changes were on their way, in a sync that
    /// then pauses on a mass deletion: the pause touches no file.
    func testAPauseOnAMassDeletionKeepsWhatWasSavedMeanwhile() throws {
        for n in 1...30 { write(mac, "Note \(n).md", "# Note \(n)\n") }
        XCTAssertEqual(run(), .ok)
        git(other, "pull", "-q")
        for n in 1...30 { git(other, "rm", "-q", "Note \(n).md") }
        otherPushes()
        savesDuringTheNextFetch("Plan.md", "# Plan\n\nTyped meanwhile\n")

        guard case .paused = run() else { return XCTFail("30 deletions wait for a yes") }
        XCTAssertEqual(read(mac, "Plan.md"), "# Plan\n\nTyped meanwhile\n")
        XCTAssertEqual(read(mac, "Note 30.md"), "# Note 30\n")
        XCTAssertEqual(git(mac, "status", "--porcelain"), "M Plan.md")

        git(mac, "config", "--unset", "remote.origin.uploadpack")
        XCTAssertEqual(GitBackup.run(root: mac, token: nil, allowDeletions: true), .ok)
        XCTAssertEqual(read(mac, "Note 30.md"), "")
        XCTAssertEqual(read(mac, "Plan.md"), "# Plan\n\nTyped meanwhile\n")
    }

    /// A clash on a note in another encoding: both sides stay, byte for byte.
    func testAClashOnANoteThatIsNotUTF8KeepsItsBytes() throws {
        func latin(_ day: String) -> Data {
            var note = Data("# Caff".utf8)
            note.append(0xE8)
            note.append(Data("\n\n\(day)\n".utf8))
            return note
        }
        try latin("Monday").write(to: mac.appending(path: "Latin.md"))
        XCTAssertEqual(run(), .ok)
        git(other, "pull", "-q")
        try latin("Tuesday").write(to: other.appending(path: "Latin.md"))
        otherPushes()
        try latin("Wednesday").write(to: mac.appending(path: "Latin.md"))
        XCTAssertEqual(run(), .ok)

        let kept = try Data(contentsOf: mac.appending(path: "Latin.md"))
        XCTAssertTrue(kept.starts(with: latin("").prefix(8)))
        for day in ["Tuesday", "Wednesday"] { XCTAssertNotNil(kept.range(of: Data(day.utf8)), day) }
    }

    // MARK: Helpers

    /// The person saves `path` while git talks to the remote.
    private func savesDuringTheNextFetch(_ path: String, _ text: String) {
        write(base, "typed", text)
        let script = base.appending(path: "upload-pack.sh")
        try? Data("#!/bin/sh\ncp '\(base.path)/typed' '\(mac.path)/\(path)'\nexec git-upload-pack \"$@\"\n".utf8).write(to: script)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        git(mac, "config", "remote.origin.uploadpack", script.path)
    }

    private func run() -> GitBackup.Outcome {
        GitBackup.run(root: mac, token: nil, allowDeletions: false)
    }

    private func otherPushes() {
        git(other, "add", "-A")
        git(other, "-c", "user.name=Phone", "-c", "user.email=phone@example.invalid", "commit", "-q", "-m", "phone")
        git(other, "push", "-q")
    }

    private func write(_ root: URL, _ path: String, _ text: String) {
        let url = root.appending(path: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url)
    }

    private func read(_ root: URL, _ path: String) -> String {
        (try? Data(contentsOf: root.appending(path: path))).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    @discardableResult
    private func git(_ root: URL, _ args: String...) -> String {
        let out = GitBackup.git(args, in: root)
        XCTAssertEqual(out?.code, 0, "git \(args.joined(separator: " ")): \(out?.err ?? "did not run")")
        return out?.out.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}
