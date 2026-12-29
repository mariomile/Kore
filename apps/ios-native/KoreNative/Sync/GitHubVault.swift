import Compression
import Foundation

/// Opening a vault that lives in a GitHub repository: the repository's files
/// come onto the iPhone as a vault. The prototype has no git, so this is one
/// download of the default branch (GitHub's tarball), not a clone: the vault
/// does not keep syncing with the repository afterwards.
enum GitHubVault {
    /// The repository is public: syncing there would publish every note, the
    /// private ones too. Asked once, not refused for good (Tauri's
    /// `PublicRepoRefusedError`).
    struct PublicRepo: Error { let fullName: String }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// `-KoreGitHubAPI http://localhost:8123` points the download at a stand-in
    /// server, for the harness.
    private static var api: URL {
        UserDefaults.standard.string(forKey: "KoreGitHubAPI").flatMap(URL.init(string:)) ?? URL(string: "https://api.github.com")!
    }

    private static func request(_ path: String, token: String) -> URLRequest {
        var request = URLRequest(url: api.appendingPathComponent(path))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.timeoutInterval = 60
        return request
    }

    private static func check(_ response: URLResponse?, repo: GitHubRepoRef) throws {
        guard let http = response as? HTTPURLResponse else { throw Failure(message: "GitHub didn’t answer. Check your connection.") }
        switch http.statusCode {
        case 200..<300: return
        case 401: throw Failure(message: "GitHub didn’t accept that token.")
        case 403: throw Failure(message: "That token can’t read \(repo.fullName), or GitHub is limiting requests. Try again in a moment.")
        case 404: throw Failure(message: "Couldn’t find \(repo.fullName). Check the name, and that the token reaches it.")
        default: throw Failure(message: "GitHub answered \(http.statusCode).")
        }
    }

    /// Downloads the repository into `root` (an empty folder).
    static func download(_ repo: GitHubRepoRef, token: String, allowPublic: Bool, into root: URL) async throws {
        struct Info: Decodable { let `private`: Bool; let full_name: String }
        do {
            let (data, response) = try await GitHubHTTP.session.data(for: request("repos/\(repo.owner)/\(repo.name)", token: token))
            try check(response, repo: repo)
            let info = try JSONDecoder().decode(Info.self, from: data)
            if !info.private, !allowPublic { throw PublicRepo(fullName: info.full_name) }

            let (file, tarball) = try await GitHubHTTP.session.download(for: request("repos/\(repo.owner)/\(repo.name)/tarball", token: token))
            defer { try? FileManager.default.removeItem(at: file) }
            try check(tarball, repo: repo)
            try await Task.detached(priority: .userInitiated) { try untar(file, into: root) }.value
        } catch let error as URLError {
            throw Failure(message: error.code == .notConnectedToInternet ? "You’re offline." : "Couldn’t reach GitHub: \(error.localizedDescription)")
        }
    }

    // MARK: Tarball

    /// Gunzips `file` and writes the archive's files under `root`, without the
    /// archive's first folder (GitHub wraps everything in `owner-repo-sha/`).
    /// Streamed: the vault is never held in memory whole.
    static func untar(_ file: URL, into root: URL) throws {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        let extractor = TarExtractor(root: root)
        let head = try input.read(upToCount: 4096) ?? Data()
        let skip = try gzipHeaderLength(head)

        let scratch = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { scratch.deallocate() }
        var stream = compression_stream(dst_ptr: scratch, dst_size: 0, src_ptr: UnsafePointer(scratch), src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw Failure(message: "Couldn’t unpack the download.")
        }
        defer { compression_stream_destroy(&stream) }

        var out = [UInt8](repeating: 0, count: 1 << 16)
        var chunk = head.dropFirst(skip)
        var ended = false
        while !ended {
            let last = chunk.isEmpty
            var failure: Error?
            chunk.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                stream.src_ptr = raw.bindMemory(to: UInt8.self).baseAddress ?? UnsafePointer(scratch)
                stream.src_size = raw.count
                while true {
                    let status = out.withUnsafeMutableBufferPointer { buffer -> compression_status in
                        stream.dst_ptr = buffer.baseAddress!
                        stream.dst_size = buffer.count
                        return compression_stream_process(&stream, last ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0)
                    }
                    let produced = out.count - stream.dst_size
                    if produced > 0 {
                        do { try extractor.feed(Data(out[0..<produced])) } catch { failure = error; return }
                    }
                    if status == COMPRESSION_STATUS_END { ended = true; return }
                    if status == COMPRESSION_STATUS_ERROR { failure = Failure(message: "The download isn’t a valid archive."); return }
                    if stream.src_size == 0 && stream.dst_size > 0 { return }
                }
            }
            if let failure { throw failure }
            if ended { break }
            if last { throw Failure(message: "The download ended too soon.") }
            chunk = (try input.read(upToCount: 1 << 16)) ?? Data()
        }
        try extractor.finish()
    }

    /// Bytes of the gzip header to skip before the deflate stream.
    private static func gzipHeaderLength(_ data: Data) throws -> Int {
        let bytes = [UInt8](data)
        guard bytes.count >= 10, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[2] == 8 else {
            throw Failure(message: "The download isn’t a valid archive.")
        }
        let flags = bytes[3]
        var at = 10
        if flags & 4 != 0, at + 2 <= bytes.count { at += 2 + Int(bytes[at]) + Int(bytes[at + 1]) << 8 }
        for bit: UInt8 in [8, 16] where flags & bit != 0 {
            while at < bytes.count, bytes[at] != 0 { at += 1 }
            at += 1
        }
        if flags & 2 != 0 { at += 2 }
        guard at <= bytes.count else { throw Failure(message: "The download isn’t a valid archive.") }
        return at
    }
}
