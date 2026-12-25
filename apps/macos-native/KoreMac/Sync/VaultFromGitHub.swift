import Foundation

/// A vault kept in a GitHub repository, brought onto this Mac (core
/// sync/github-clone.ts): the token and the repository are checked first, so
/// a wrong one gets a plain answer before any download, then git clones it.
/// The clone's remote is the repository, so GitBackup keeps the two in sync.
enum VaultFromGitHub {
    /// The repository is public and nobody has said that is fine: every note
    /// backed up there, the private ones too, can be read by anyone.
    struct PublicRepo: Error { let fullName: String }

    /// Clones `repo` to `folder`. `typed` is a token just pasted, kept as this
    /// Mac's GitHub sign-in once the clone worked; nil uses the one it has.
    static func clone(_ repo: GitHubRepoRef, token typed: String?, to folder: URL, allowPublic: Bool) async throws {
        let saved = typed == nil ? try await GitHubAuth.shared.token() : nil
        guard let token = typed ?? saved else {
            throw GitHubError.auth("Paste a GitHub token to open this repository.")
        }
        try await check(repo, token: token, allowPublic: allowPublic)
        try await Task.detached(priority: .userInitiated) {
            try fetch(from: GitBackup.url(of: repo), to: folder, env: GitBackup.auth(token))
        }.value
        if let typed { GitHubAuth.saved = .pat(typed) }
    }

    private static func check(_ repo: GitHubRepoRef, token: String, allowPublic: Bool) async throws {
        let api = GitHubAPI(token: token)
        do { _ = try await api.user() } catch GitHubError.auth {
            throw GitHubError.auth("GitHub didn’t accept this token. Check that you copied all of it.")
        } catch GitHubError.network {
            throw GitHubError.other("Couldn’t reach GitHub. Check your connection.")
        }
        // A token without access to the repository reads the same as a missing one.
        let found: GitHubRepoInfo?
        do { found = try await api.repo(repo) } catch GitHubError.auth { found = nil }
        guard let found else {
            throw GitHubError.other("Couldn’t find \(repo.fullName). Check the name, and that the token can access it.")
        }
        if !found.isPrivate, !allowPublic { throw PublicRepo(fullName: found.fullName) }
    }

    /// `git clone`, only into a folder that is new or empty.
    static func fetch(from url: String, to folder: URL, env: [String: String] = [:]) throws {
        let files = FileManager.default
        if let there = try? files.contentsOfDirectory(atPath: folder.path), !there.isEmpty {
            throw GitHubError.other("A folder named “\(folder.lastPathComponent)” already exists there. Choose another location.")
        }
        let parent = folder.deletingLastPathComponent()
        // A vault with years of photos takes a while; one that stalls ends.
        let slow = ["-c", "http.lowSpeedLimit=1000", "-c", "http.lowSpeedTime=60"]
        guard let clone = GitBackup.git(slow + ["clone", "-q", url, folder.path], in: parent, env: env, timeout: 3 * 60 * 60) else {
            throw GitHubError.other("Couldn’t download the repository. Try again.")
        }
        guard clone.code == 0 else {
            let why = clone.err.split(whereSeparator: \.isNewline).last.map(String.init) ?? "git ended with \(clone.code)"
            throw GitHubError.other("Couldn’t download the repository: \(why)")
        }
    }
}
