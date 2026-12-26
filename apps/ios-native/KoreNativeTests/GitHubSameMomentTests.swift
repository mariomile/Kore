import XCTest
@testable import Kore_Native

/// GitHub sync looks at the vault, then waits for GitHub: what the person
/// writes in a note during that wait stays in it.
final class GitHubSameMomentTests: XCTestCase {
    private var folder: URL!
    private let link = GitHubLink(repo: GitHubRepoRef(owner: "ada", name: UUID().uuidString), branch: "main")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("github-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
        try? FileManager.default.removeItem(at: GitHubSyncState.folder(for: link, vault: folder))
    }

    /// A vault in step with its repository: `Day.md` holds "start".
    private func synced() async throws -> (Vault, MemoryRepository, GitHubSyncEngine) {
        let vault = Vault(root: folder), repository = MemoryRepository()
        let engine = GitHubSyncEngine(link: link, vault: vault, connect: { repository })
        try vault.append("start", to: "Day.md")
        _ = try await engine.sync(confirmDeletions: false, step: { _ in })
        return (vault, repository, engine)
    }

    private func check(_ words: [String], _ vault: Vault, _ repository: MemoryRepository, file: StaticString = #filePath, line: UInt = #line) async throws {
        let here = try vault.read("Day.md"), there = await repository.text("Day.md")
        for word in words {
            XCTAssertTrue(here.contains(word), "\(word) is gone here", file: file, line: line)
            XCTAssertTrue(there.contains(word), "\(word) is not on GitHub", file: file, line: line)
        }
    }

    func testTypingWhileANoteDownloads() async throws {
        let (vault, repository, engine) = try await synced()
        await repository.commit("Day.md", "start\ntheirs\n")
        await repository.onBlob { try? vault.append("typed", to: "Day.md") }
        for _ in 0..<2 { _ = try await engine.sync(confirmDeletions: false, step: { _ in }) }
        try await check(["start", "theirs", "typed"], vault, repository)
    }

    func testTypingWhileAMergeWaitsForItsTexts() async throws {
        let (vault, repository, engine) = try await synced()
        try vault.append("mine", to: "Day.md")
        await repository.commit("Day.md", "theirs\nstart\n")
        await repository.onBlob { try? vault.append("typed", to: "Day.md") }
        for _ in 0..<2 { _ = try await engine.sync(confirmDeletions: false, step: { _ in }) }
        try await check(["start", "mine", "theirs", "typed"], vault, repository)
    }

    func testAWriteWithTheDateAndSizeOfTheOneBeforeGoesUp() async throws {
        let (vault, repository, engine) = try await synced()
        _ = try await engine.sync(confirmDeletions: false, step: { _ in })
        try FileManager.default.writeKeepingDate("other\n", to: vault.url(for: "Day.md"))
        _ = try await engine.sync(confirmDeletions: false, step: { _ in })
        try await check(["other"], vault, repository)
    }

    /// Another app takes no turn: it writes as a download or a merge lands.
    func testAnotherAppsTextStaysAsGitHubsLands() async throws {
        let (vault, repository, engine) = try await synced(), file = vault.url(for: "Day.md")
        try vault.append((0..<2000).map { "paragraph \($0)\n" }.joined(), to: "Day.md")
        _ = try await engine.sync(confirmDeletions: false, step: { _ in })
        var lost: [Int] = [], refused: [Int] = []
        for round in 0..<100 {
            await repository.commit("Day.md", repository.text("Day.md") + "theirs \(round)\n")
            if round.isMultiple(of: 2) { try vault.change("Day.md") { "mine \(round)\n" + ($0 ?? "") } }
            let before = try vault.read("Day.md"), other = DispatchGroup(), saved = SameMomentTests.Saved()
            await repository.onBlob {
                DispatchQueue.global(qos: .userInitiated).async(group: other) {
                    usleep(UInt32(round % 25) * 100)
                    saved.is = (try? "other \(round)\n\(before)".write(to: file, atomically: true, encoding: .utf8)) != nil
                }
            }
            _ = try await engine.sync(confirmDeletions: false, step: { _ in })
            await withCheckedContinuation { done in other.notify(queue: .global()) { done.resume() } }
            // A save its app was told had failed is that app's to do again.
            if !saved.is { refused.append(round) } else if try !vault.read("Day.md").contains("other \(round)\n") { lost.append(round) }
            _ = try await engine.sync(confirmDeletions: false, step: { _ in })
        }
        XCTAssertEqual(lost, [])
        XCTAssertLessThan(refused.count, 10, "another app's save goes through")
    }
}

/// A repository in memory, one branch.
private actor MemoryRepository: GitHubGitData {
    private var blobs: [String: Data] = [:]
    private var trees: [String: [String: String]] = ["empty": [:]]
    private var commits: [String: String] = ["first": "empty"]
    private var branch = "first"
    private var meanwhile: (@Sendable () -> Void)?

    /// Runs `body` once, while the next file is on its way.
    func onBlob(_ body: @escaping @Sendable () -> Void) { meanwhile = body }

    func text(_ path: String) -> String {
        trees[commits[branch]!]![path].flatMap { blobs[$0] }.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// Another device's commit.
    func commit(_ path: String, _ text: String) {
        let data = Data(text.utf8), sha = GitHubAPI.blobSha(data)
        blobs[sha] = data
        branch = add(trees[commits[branch]!]!.merging([path: sha]) { $1 })
    }

    private func add(_ tree: [String: String]) -> String {
        let name = UUID().uuidString
        trees[name] = tree
        commits[name] = name
        return name
    }

    func head(_ link: GitHubLink) -> String? { branch }
    func commitTree(_ link: GitHubLink, commit: String) -> String { commits[commit]! }

    func tree(_ link: GitHubLink, sha: String, recursive: Bool) -> GitHubAPI.Tree {
        .init(sha: sha, tree: trees[sha]!.map { .init(path: $0, mode: "100644", type: "blob", sha: $1, size: blobs[$1]?.count) }, truncated: false)
    }

    func blob(_ link: GitHubLink, sha: String) -> Data {
        meanwhile?()
        meanwhile = nil
        return blobs[sha]!
    }

    func createBlob(_ link: GitHubLink, _ bytes: Data) -> String {
        let sha = GitHubAPI.blobSha(bytes)
        blobs[sha] = bytes
        return sha
    }

    func createTree(_ link: GitHubLink, base: String, edits: [GitHubAPI.TreeEdit]) -> String {
        var tree = trees[base]!
        for edit in edits { tree[edit.path] = edit.sha }
        return add(tree)
    }

    func createCommit(_ link: GitHubLink, message: String, tree: String, parent: String) -> String {
        let name = UUID().uuidString
        commits[name] = tree
        return name
    }

    func moveBranch(_ link: GitHubLink, to sha: String) -> GitHubAPI.Moved {
        branch = sha
        return .moved
    }

    func startRepo(_ ref: GitHubRepoRef, file: String, contents: String) {}
}
