import CryptoKit
import Foundation

// GitHub as the iPhone talks to it (packages/core/src/sync/github-*.ts): the
// sign-in (the device flow, or a pasted token), the repository lookups, and the
// Git Data API that carries the vault. The Mac and the Tauri iPhone app run
// real git over this repository; this iPhone has no git, so it reads and
// writes the same commits through the REST API instead.

struct GitHubRepoRef: Codable, Equatable, Sendable {
    let owner: String
    let name: String
    var fullName: String { "\(owner)/\(name)" }
}

/// The repository this vault syncs with, and the branch its history lives on.
struct GitHubLink: Codable, Equatable, Sendable {
    let repo: GitHubRepoRef
    let branch: String

    private static let key = "kore.github.link"

    static var saved: GitHubLink? {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(GitHubLink.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: key) }
    }
}

struct GitHubUser: Equatable, Sendable {
    let login: String
}

struct GitHubRepoInfo: Equatable, Sendable {
    let fullName: String
    /// A backup defaults to private; a public repo needs an explicit yes.
    let isPrivate: Bool
    let defaultBranch: String
}

enum GitHubError: LocalizedError, Equatable {
    /// The credential is missing, rejected or lapsed: connecting again fixes it.
    case auth(String)
    case network
    case rateLimited(until: Date?)
    /// GitHub refused the write for a reason retrying will not change.
    case rejected(String)
    case other(String)

    var errorDescription: String? {
        switch self {
        case .auth(let message), .rejected(let message), .other(let message): message
        case .network: "Offline. Changes are saved on this iPhone and will back up when you reconnect."
        case .rateLimited(let until):
            "GitHub asked Kore to wait" + (until.map { " until \(DatePrefs.time($0))" } ?? "") + ". Nothing is lost; sync picks up again by itself."
        }
    }
}

/// Where GitHub lives. Debug builds can point at a stand-in server
/// (`-KoreGitHubAPI http://127.0.0.1:PORT`), which the sync tests use.
enum GitHubEndpoints {
    static var api: String { base.map { $0 + "/api" } ?? "https://api.github.com" }
    static var web: String { base.map { $0 + "/web" } ?? "https://github.com" }

    private static var base: String? {
        #if DEBUG
        UserDefaults.standard.string(forKey: "KoreGitHubAPI").flatMap { $0.isEmpty ? nil : $0 }
        #else
        nil
        #endif
    }

    /// Kore's GitHub App (public by design: the device flow needs no secret).
    static let appClientId = "Iv23lihLSNUw7QSRIhC8"
    static let appSlug = "kore-vault-mario"
    static let backupDescription = "Kore notes backup"

    /// The prefilled github.com/new page: creating the repo for a token that can't (`newRepoUrl`).
    static func newRepoURL(_ name: String) -> URL? {
        var parts = URLComponents(string: "https://github.com/new")
        parts?.queryItems = [.init(name: "name", value: name), .init(name: "visibility", value: "private"),
                             .init(name: "description", value: backupDescription)]
        return parts?.url
    }

    /// The prefilled "new fine-grained token" page for one repository (`newSyncTokenUrl`):
    /// a year's expiry and Contents read and write.
    static func newTokenURL(owner: String?, name: String?) -> URL? {
        let repo = name?.trimmingCharacters(in: .whitespaces) ?? ""
        var items: [URLQueryItem] = [
            .init(name: "name", value: String((repo.isEmpty ? "Kore sync" : "Kore sync \(repo)").prefix(40))),
            .init(name: "description", value: repo.isEmpty ? "Kore vault sync." : "Kore syncs this vault with \(repo)."),
            .init(name: "expires_in", value: "366"),
            .init(name: "contents", value: "write"),
        ]
        if let owner, !owner.trimmingCharacters(in: .whitespaces).isEmpty { items.append(.init(name: "target_name", value: owner)) }
        var parts = URLComponents(string: "https://github.com/settings/personal-access-tokens/new")
        parts?.queryItems = items
        return parts?.url
    }

    static let tokensURL = URL(string: "https://github.com/settings/personal-access-tokens")!
    static var installURL: URL { URL(string: "https://github.com/apps/\(appSlug)/installations/new")! }
}

// MARK: - Credential

/// The stored sign-in: a token the user pasted, or the GitHub App's short
/// token with the refresh token that renews it. Same JSON, same Keychain
/// entry name as the Mac's (`github-auth`).
enum GitHubCredential: Codable, Equatable, Sendable {
    case pat(String)
    /// `expiresAt` in epoch milliseconds.
    case app(accessToken: String, refreshToken: String, expiresAt: Double, clientId: String?)

    private enum Keys: String, CodingKey { case kind, token, accessToken, refreshToken, expiresAt, clientId }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "pat": self = .pat(try c.decode(String.self, forKey: .token))
        default:
            self = .app(accessToken: try c.decode(String.self, forKey: .accessToken),
                        refreshToken: try c.decode(String.self, forKey: .refreshToken),
                        expiresAt: try c.decode(Double.self, forKey: .expiresAt),
                        clientId: try c.decodeIfPresent(String.self, forKey: .clientId))
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .pat(let token):
            try c.encode("pat", forKey: .kind)
            try c.encode(token, forKey: .token)
        case .app(let access, let refreshToken, let expiresAt, let clientId):
            try c.encode("app", forKey: .kind)
            try c.encode(access, forKey: .accessToken)
            try c.encode(refreshToken, forKey: .refreshToken)
            try c.encode(expiresAt, forKey: .expiresAt)
            try c.encodeIfPresent(clientId, forKey: .clientId)
        }
    }

    var isApp: Bool { if case .app = self { true } else { false } }
}

/// Signing in and keeping the token fresh. A GitHub App refresh token works
/// once, so two overlapping refreshes would burn it and look like a
/// disconnect: one actor, one refresh at a time.
actor GitHubAuth {
    static let shared = GitHubAuth()

    private static let account = "github-auth"
    /// Refresh when within five minutes of expiry.
    private static let margin: Double = 5 * 60 * 1000

    nonisolated static var saved: GitHubCredential? {
        get { Keychain.string(account).flatMap { try? JSONDecoder().decode(GitHubCredential.self, from: Data($0.utf8)) } }
        set { Keychain.setString(newValue.flatMap { try? String(decoding: JSONEncoder().encode($0), as: UTF8.self) }, account) }
    }

    private var refreshing: Task<String?, Error>?

    /// The token for API calls, renewed when near expiry. Nil: not signed in,
    /// or the refresh token lapsed and the user must connect again.
    func token() async throws -> String? {
        if let refreshing { return try await refreshing.value }
        let task = Task { try await Self.acquire() }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    private static func acquire() async throws -> String? {
        guard let credential = saved else { return nil }
        switch credential {
        case .pat(let token): return token
        case .app(let access, let refreshToken, let expiresAt, let clientId):
            if Date().timeIntervalSince1970 * 1000 < expiresAt - margin { return access }
            guard let renewed = try await refresh(refreshToken: refreshToken, clientId: clientId ?? GitHubEndpoints.appClientId) else { return nil }
            saved = renewed
            switch renewed {
            case .pat(let token): return token
            case .app(let access, _, _, _): return access
            }
        }
    }

    // MARK: Device flow

    struct DeviceCode: Sendable {
        let deviceCode: String
        let userCode: String
        let verificationURI: String
        let interval: Int
        let expiresIn: Int
    }

    enum Poll: Sendable {
        case pending, slowDown(Int), expired, denied
        case authorized(GitHubCredential)
    }

    static func startDeviceFlow() async throws -> DeviceCode {
        struct Answer: Decodable { let device_code: String; let user_code: String; let verification_uri: String; let expires_in: Int; let interval: Int }
        let answer: Answer = try await GitHubHTTP.json(
            GitHubHTTP.post(GitHubEndpoints.web + "/login/device/code", ["client_id": GitHubEndpoints.appClientId]), what: "GitHub sign-in")
        return DeviceCode(deviceCode: answer.device_code, userCode: answer.user_code, verificationURI: answer.verification_uri,
                          interval: answer.interval, expiresIn: answer.expires_in)
    }

    static func poll(_ code: DeviceCode) async throws -> Poll {
        let token = try await tokenResponse(["client_id": GitHubEndpoints.appClientId, "device_code": code.deviceCode,
                                             "grant_type": "urn:ietf:params:oauth:grant-type:device_code"])
        switch token.error {
        case "authorization_pending": return .pending
        case "slow_down": return .slowDown(token.interval ?? 10)
        case "expired_token": return .expired
        case "access_denied": return .denied
        case nil: break
        default: throw GitHubError.auth("GitHub sign-in failed (\(token.error ?? "unknown")).")
        }
        guard let access = token.access_token else { throw GitHubError.other("GitHub sign-in returned no token.") }
        return .authorized(credential(access, token, clientId: GitHubEndpoints.appClientId))
    }

    private struct TokenResponse: Decodable {
        let access_token: String?, refresh_token: String?, expires_in: Double?, error: String?, interval: Int?
    }

    private static func tokenResponse(_ body: [String: String]) async throws -> TokenResponse {
        try await GitHubHTTP.json(GitHubHTTP.post(GitHubEndpoints.web + "/login/oauth/access_token", body), what: "GitHub sign-in")
    }

    private static func credential(_ access: String, _ token: TokenResponse, clientId: String) -> GitHubCredential {
        if let refresh = token.refresh_token, let expiresIn = token.expires_in {
            return .app(accessToken: access, refreshToken: refresh, expiresAt: (Date().timeIntervalSince1970 + expiresIn) * 1000,
                        clientId: clientId == GitHubEndpoints.appClientId ? nil : clientId)
        }
        return .pat(access)
    }

    /// Nil: the refresh token itself is dead and the user must connect again.
    private static func refresh(refreshToken: String, clientId: String) async throws -> GitHubCredential? {
        let token = try await tokenResponse(["client_id": clientId, "grant_type": "refresh_token", "refresh_token": refreshToken])
        if let access = token.access_token { return credential(access, token, clientId: clientId) }
        if token.error == "bad_refresh_token" { return nil }
        throw GitHubError.auth("GitHub sign-in could not be renewed (\(token.error ?? "unknown")).")
    }
}

// MARK: - HTTP

enum GitHubHTTP {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    static func post(_ url: String, _ body: [String: String]) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    static func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            return (data, response as! HTTPURLResponse)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw GitHubError.network
        }
    }

    /// A 2xx JSON answer decoded; a body that isn't JSON (a proxy's error page)
    /// is a network problem, never a dead credential.
    static func json<T: Decodable>(_ request: URLRequest, what: String) async throws -> T {
        let (data, response) = try await send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw GitHubError.other("\(what) failed (\(response.statusCode)).")
        }
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw GitHubError.network }
    }
}

// MARK: - REST

/// The git data of a repository, as sync reads and writes it.
protocol GitHubGitData: Sendable {
    func head(_ link: GitHubLink) async throws -> String?
    func commitTree(_ link: GitHubLink, commit: String) async throws -> String
    func tree(_ link: GitHubLink, sha: String, recursive: Bool) async throws -> GitHubAPI.Tree
    func blob(_ link: GitHubLink, sha: String) async throws -> Data
    func createBlob(_ link: GitHubLink, _ bytes: Data) async throws -> String
    func createTree(_ link: GitHubLink, base: String, edits: [GitHubAPI.TreeEdit]) async throws -> String
    func createCommit(_ link: GitHubLink, message: String, tree: String, parent: String) async throws -> String
    func moveBranch(_ link: GitHubLink, to sha: String) async throws -> GitHubAPI.Moved
    func startRepo(_ ref: GitHubRepoRef, file: String, contents: String) async throws
}

/// GitHub's REST API for one signed-in user and one repository.
struct GitHubAPI: GitHubGitData {
    let token: String

    struct TreeEntry: Decodable, Sendable {
        let path: String
        let mode: String
        let type: String
        let sha: String
        let size: Int?
    }

    struct Tree: Decodable, Sendable {
        let sha: String
        let tree: [TreeEntry]
        let truncated: Bool?
    }

    // MARK: User and repository

    func user() async throws -> GitHubUser {
        struct Answer: Decodable { let login: String }
        let (data, response) = try await call("GET", "/user")
        switch response.statusCode {
        case 200: break
        case 401: throw GitHubError.auth("GitHub rejected the token (401).")
        case 403:
            if String(decoding: data, as: UTF8.self).lowercased().contains("bad credentials") { throw GitHubError.auth("GitHub rejected the token (403).") }
            throw GitHubError.network
        default: throw GitHubError.other("Looking up the signed-in user failed (\(response.statusCode)).")
        }
        return GitHubUser(login: try decode(Answer.self, data).login)
    }

    private struct RepoAnswer: Decodable {
        let full_name: String, `private`: Bool, default_branch: String
        var repo: GitHubRepoInfo { GitHubRepoInfo(fullName: full_name, isPrivate: `private`, defaultBranch: default_branch) }
    }

    /// Nil when it does not exist, or the token cannot see it (GitHub says 404 for both).
    func repo(_ ref: GitHubRepoRef) async throws -> GitHubRepoInfo? {
        let (data, response) = try await call("GET", "/repos/\(ref.owner)/\(ref.name)")
        switch response.statusCode {
        case 200: return try decode(RepoAnswer.self, data).repo
        case 404: return nil
        case 401, 403: throw GitHubError.auth("GitHub rejected the token (\(response.statusCode)).")
        default: throw GitHubError.other("Looking up the repository failed (\(response.statusCode)).")
        }
    }

    /// A private repository for the signed-in user. Nil when this kind of token
    /// cannot create repositories (a fine-grained one): the guided page is the way.
    func createRepo(_ name: String) async throws -> GitHubRepoInfo? {
        let body: [String: Any] = ["name": name, "private": true, "description": GitHubEndpoints.backupDescription, "auto_init": false]
        let (data, response) = try await call("POST", "/user/repos", body: body)
        switch response.statusCode {
        case 200, 201: return try decode(RepoAnswer.self, data).repo
        case 403:
            if String(decoding: data, as: UTF8.self).lowercased().contains("not accessible") { return nil }
            throw GitHubError.auth("GitHub rejected the token (403).")
        case 401: throw GitHubError.auth("GitHub rejected the token (401).")
        default: throw GitHubError.other("Creating the repository failed (\(response.statusCode)). \(String(decoding: data.prefix(200), as: UTF8.self))")
        }
    }

    // MARK: Git data

    /// The commit a branch points at; nil for a new, empty repository.
    func head(_ link: GitHubLink) async throws -> String? {
        struct Answer: Decodable { struct Object: Decodable { let sha: String }; let object: Object }
        let (data, response) = try await call("GET", "\(path(link.repo))/git/ref/heads/\(link.branch)")
        switch response.statusCode {
        case 200: return try decode(Answer.self, data).object.sha
        case 404, 409: return nil
        default: throw httpError(response, data, "Reading the branch")
        }
    }

    func commitTree(_ link: GitHubLink, commit: String) async throws -> String {
        struct Answer: Decodable { struct T: Decodable { let sha: String }; let tree: T }
        let (data, response) = try await call("GET", "\(path(link.repo))/git/commits/\(commit)")
        guard response.statusCode == 200 else { throw httpError(response, data, "Reading the last backup") }
        return try decode(Answer.self, data).tree.sha
    }

    func tree(_ link: GitHubLink, sha: String, recursive: Bool) async throws -> Tree {
        let (data, response) = try await call("GET", "\(path(link.repo))/git/trees/\(sha)" + (recursive ? "?recursive=1" : ""))
        guard response.statusCode == 200 else { throw httpError(response, data, "Reading the file list") }
        return try decode(Tree.self, data)
    }

    func blob(_ link: GitHubLink, sha: String) async throws -> Data {
        struct Answer: Decodable { let content: String; let encoding: String }
        let (data, response) = try await call("GET", "\(path(link.repo))/git/blobs/\(sha)")
        guard response.statusCode == 200 else { throw httpError(response, data, "Downloading a file") }
        let answer = try decode(Answer.self, data)
        guard answer.encoding == "base64", let bytes = Data(base64Encoded: answer.content, options: .ignoreUnknownCharacters) else {
            throw GitHubError.other("GitHub sent a file Kore could not read.")
        }
        return bytes
    }

    func createBlob(_ link: GitHubLink, _ bytes: Data) async throws -> String {
        let (data, response) = try await call("POST", "\(path(link.repo))/git/blobs", body: ["content": bytes.base64EncodedString(), "encoding": "base64"])
        guard response.statusCode == 201 else { throw httpError(response, data, "Uploading a file") }
        return try decode(Sha.self, data).sha
    }

    /// One tree edit: add or replace (`sha`) or remove (`sha == nil`) a file.
    struct TreeEdit: Encodable, Sendable {
        let path: String
        let mode: String
        let sha: String?

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: Keys.self)
            try c.encode(path, forKey: .path)
            try c.encode(mode, forKey: .mode)
            try c.encode("blob", forKey: .type)
            try c.encode(sha, forKey: .sha) // a removal must send null
        }

        private enum Keys: String, CodingKey { case path, mode, type, sha }
    }

    func createTree(_ link: GitHubLink, base: String, edits: [TreeEdit]) async throws -> String {
        struct Body: Encodable { let base_tree: String; let tree: [TreeEdit] }
        let (data, response) = try await call("POST", "\(path(link.repo))/git/trees", encoded: try JSONEncoder().encode(Body(base_tree: base, tree: edits)))
        guard response.statusCode == 201 else { throw httpError(response, data, "Saving the new file list") }
        return try decode(Sha.self, data).sha
    }

    func createCommit(_ link: GitHubLink, message: String, tree: String, parent: String) async throws -> String {
        let (data, response) = try await call("POST", "\(path(link.repo))/git/commits", body: ["message": message, "tree": tree, "parents": [parent]])
        guard response.statusCode == 201 else { throw httpError(response, data, "Saving the backup") }
        return try decode(Sha.self, data).sha
    }

    enum Moved { case moved, raced }

    /// Moves the branch to `sha`, never by force: a branch another device moved first is `raced`.
    func moveBranch(_ link: GitHubLink, to sha: String) async throws -> Moved {
        let (data, response) = try await call("PATCH", "\(path(link.repo))/git/refs/heads/\(link.branch)", body: ["sha": sha, "force": false])
        switch response.statusCode {
        case 200: return .moved
        case 422: return .raced
        default: throw httpError(response, data, "Uploading the backup")
        }
    }

    /// The first commit of an empty repository. The Git Data API refuses an
    /// empty repo, the Contents API does not: Kore's own `.gitignore` starts it.
    func startRepo(_ ref: GitHubRepoRef, file: String, contents: String) async throws {
        let body: [String: Any] = ["message": "Start Kore backup", "content": Data(contents.utf8).base64EncodedString()]
        let (data, response) = try await call("PUT", "\(path(ref))/contents/\(file)", body: body)
        guard (200..<300).contains(response.statusCode) else { throw httpError(response, data, "Starting the repository") }
    }

    // MARK: Plumbing

    private struct Sha: Decodable { let sha: String }

    private func path(_ ref: GitHubRepoRef) -> String { "/repos/\(ref.owner)/\(ref.name)" }

    private func call(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> (Data, HTTPURLResponse) {
        try await call(method, path, encoded: body.flatMap { try? JSONSerialization.data(withJSONObject: $0) })
    }

    private func call(_ method: String, _ path: String, encoded: Data?) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: URL(string: GitHubEndpoints.api + path)!)
        request.httpMethod = method
        request.httpBody = encoded
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if encoded != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, response) = try await GitHubHTTP.send(request)
        if let limit = Self.rateLimit(response, data) { throw GitHubError.rateLimited(until: limit.until) }
        return (data, response)
    }

    /// GitHub's limits: 429, or 403 with no calls left (or a Retry-After).
    private struct Limit { let until: Date? }

    private static func rateLimit(_ response: HTTPURLResponse, _ data: Data) -> Limit? {
        guard response.statusCode == 429 || response.statusCode == 403 else { return nil }
        let remaining = response.value(forHTTPHeaderField: "x-ratelimit-remaining")
        let retryAfter = response.value(forHTTPHeaderField: "retry-after").flatMap(Double.init)
        let limited = response.statusCode == 429 || remaining == "0" || retryAfter != nil
            || String(decoding: data.prefix(400), as: UTF8.self).lowercased().contains("rate limit")
        guard limited else { return nil }
        if let retryAfter { return Limit(until: Date().addingTimeInterval(retryAfter)) }
        return Limit(until: response.value(forHTTPHeaderField: "x-ratelimit-reset").flatMap(Double.init).map { Date(timeIntervalSince1970: $0) })
    }

    private func httpError(_ response: HTTPURLResponse, _ data: Data, _ what: String) -> GitHubError {
        switch response.statusCode {
        case 401: .auth("GitHub rejected the token (401). Connect GitHub again.")
        case 403: .rejected("\(what): GitHub refused (403). The token needs access to this repository, with Contents read and write.")
        case 404: .rejected("\(what): GitHub could not find the repository. Check its name, and that the token can access it.")
        case 409: .rejected("\(what): GitHub says the repository is empty.")
        case 500...599: .network
        default: .rejected("\(what) failed (\(response.statusCode)). \(String(decoding: data.prefix(200), as: UTF8.self))")
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw GitHubError.network }
    }
}

extension GitHubAPI {
    /// Git's own hash of a file's bytes: how a blob is named, and how this
    /// iPhone tells a changed file from an unchanged one without asking GitHub.
    static func blobSha(_ bytes: Data) -> String {
        var hasher = Insecure.SHA1()
        hasher.update(data: Data("blob \(bytes.count)\0".utf8))
        hasher.update(data: bytes)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// `owner/name`, or a GitHub URL for a repository (`parseRepoInput`).
    static func parseRepo(_ input: String) -> GitHubRepoRef? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://github.com/", "http://github.com/", "github.com/", "git@github.com:"] where text.lowercased().hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
        }
        if text.hasSuffix("/") { text.removeLast() }
        if text.hasSuffix(".git") { text.removeLast(4) }
        let parts = text.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let valid = try! NSRegularExpression(pattern: "^[A-Za-z0-9_.-]+$")
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && valid.firstMatch(in: $0, range: NSRange(location: 0, length: ($0 as NSString).length)) != nil }) else { return nil }
        return GitHubRepoRef(owner: parts[0], name: parts[1])
    }
}
