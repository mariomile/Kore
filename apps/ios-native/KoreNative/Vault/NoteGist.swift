import Foundation

/// "Share with private link" (Tauri's note-gist.ts + core sync/gists.ts): the
/// note's body as a secret GitHub gist, the link copied, and the gist kept in
/// the note's frontmatter (`gist: {id, url, file, hash}`) so the next
/// publish updates the same gist, same as Tauri reads and writes it.
/// Shared by Mac and iPhone: UIKit/AppKit-free; the host passes the GitHub token.
enum NoteGist {
    struct Record: Equatable {
        let id: String
        let url: String
        let file: String
        let hash: String
    }

    enum Failure: LocalizedError {
        case privateNote, empty, noGitHub, noGistAccess, rejected(Int), failed(String)
        var errorDescription: String? {
            switch self {
            case .privateNote: "This note is private, so it never leaves this device."
            case .empty: "The note is empty: nothing to publish."
            case .noGitHub: "Connect GitHub in Settings to publish gists."
            case .noGistAccess: "GitHub refused gist access (404). Reconnect GitHub to grant it."
            case .rejected(let status): "GitHub rejected the token (\(status))."
            case .failed(let message): message
            }
        }
    }

    // MARK: Frontmatter

    /// The note's `gist` block, when it has one.
    static func record(in text: String) -> Record? {
        guard let yaml = NoteText.splitFrontmatter(text).0 else { return nil }
        let lines = yaml.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0.hasPrefix("gist:") }) else { return nil }
        var fields: [String: String] = [:]
        for line in lines[(start + 1)...] {
            guard line.first == " " || line.first == "\t" else { break }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            fields[String(trimmed[..<colon])] = value.count >= 2 && value.hasPrefix("\"") && value.hasSuffix("\"")
                ? String(value.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"") : value
        }
        guard let id = fields["id"], let url = fields["url"] else { return nil }
        return Record(id: id, url: url, file: fields["file"] ?? "", hash: fields["hash"] ?? "")
    }

    /// The text with its `gist` block set (nil removes it); other keys stay as written.
    static func setting(_ record: Record?, in text: String) -> String {
        let cleared = NoteText.settingProperty(text, key: "gist", value: nil)
        guard let record else { return cleared }
        let block = ["gist:", "  id: " + NoteText.quoted(record.id), "  url: " + NoteText.quoted(record.url),
                     "  file: " + NoteText.quoted(record.file), "  hash: " + NoteText.quoted(record.hash)]
        let (yaml, body) = NoteText.splitFrontmatter(cleared)
        var lines = yaml.map { $0.components(separatedBy: "\n") } ?? []
        while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
        return "---\n" + (lines + block).joined(separator: "\n") + "\n---\n" + body
    }

    /// core markdown/gist.ts gistBodyHash: FNV-1a over UTF-8, two seeds, 16 hex.
    static func bodyHash(_ body: String) -> String {
        func fnv(_ seed: UInt32) -> String {
            var hash = seed
            for byte in body.utf8 { hash = (hash ^ UInt32(byte)) &* 0x0100_0193 }
            return String(format: "%08x", hash)
        }
        return fnv(0x811c_9dc5) + fnv(0x811c_9dc5 ^ 0x5bd1_e995)
    }

    /// core gistFilename: `<title>.md`, separators folded to dashes.
    static func filename(_ title: String) -> String {
        let safe = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: "\\", with: "-").trimmingCharacters(in: .whitespaces)
        return (safe.isEmpty ? "Untitled" : safe) + ".md"
    }

    // MARK: Publish

    /// Publishes (or republishes) the note and returns its link.
    static func publish(text: String, title: String, token: String?) async throws -> (url: String, record: Record) {
        guard !NoteText.isPrivate(text) else { throw Failure.privateNote }
        let body = String(NoteText.splitFrontmatter(text).1)
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.empty }
        guard let token else { throw Failure.noGitHub }
        let name = filename(title)
        var published: (id: String, url: String)?
        if let previous = record(in: text) {
            published = try await send("PATCH", "gists/\(previous.id)", token: token,
                                       body: ["files": [previous.file: ["filename": name, "content": body]]], missingIsNil: true)
        }
        if published == nil {
            published = try await send("POST", "gists", token: token, body: ["public": false, "files": [name: ["content": body]]], missingIsNil: false)
        }
        guard let published else { throw Failure.failed("GitHub sent no gist back.") }
        return (published.url, Record(id: published.id, url: published.url, file: name, hash: bodyHash(body)))
    }

    /// Deletes the gist; one already gone counts as deleted.
    static func unpublish(_ record: Record, token: String?) async throws {
        guard let token else { throw Failure.noGitHub }
        var request = URLRequest(url: URL(string: "https://api.github.com/gists/\(record.id)")!)
        request.httpMethod = "DELETE"
        headers(&request, token: token)
        let (_, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) || status == 404 else {
            throw status == 401 || status == 403 ? Failure.rejected(status) : Failure.failed("Deleting the gist failed (\(status)).")
        }
    }

    private static func headers(_ request: inout URLRequest, token: String) {
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
    }

    private static func send(_ method: String, _ path: String, token: String, body: [String: Any], missingIsNil: Bool) async throws -> (id: String, url: String)? {
        var request = URLRequest(url: URL(string: "https://api.github.com/" + path)!)
        request.httpMethod = method
        headers(&request, token: token)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 {
            if missingIsNil { return nil }
            throw Failure.noGistAccess
        }
        if status == 401 || status == 403 { throw Failure.rejected(status) }
        guard (200..<300).contains(status),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = json["id"] as? String, let url = json["html_url"] as? String else {
            throw Failure.failed("\(method == "POST" ? "Creating" : "Updating") the gist failed (\(status)).")
        }
        return (id, url)
    }
}
