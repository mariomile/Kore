import Foundation

#if DEBUG
/// Answers a connector's requests from files, so a build can be driven without
/// a network or an account. A reply is `<folder>/<name>.json`, named after the
/// request: `readwise-auth`, `readwise-export-<cursor|first>`,
/// `granola-list-<cursor|first>`, `granola-note-<id>`, `granola-transcript-<id>`.
/// A token spelled `bad-token` is rejected; a missing file is a 404.
enum FixtureTransport {
    static func make(folder: URL) -> HTTPFetch {
        { request in
            func answer(_ status: Int, _ data: Data = Data()) -> (Data, HTTPURLResponse) {
                (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }
            guard let url = request.url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return answer(400) }
            if (request.value(forHTTPHeaderField: "Authorization") ?? "").hasSuffix("bad-token") { return answer(401) }
            let query = Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
            let path = parts.path
            let name: String
            if path.hasSuffix("/auth/") { name = "readwise-auth" }
            else if path.hasSuffix("/export/") { name = "readwise-export-" + (query["pageCursor"] ?? "first") }
            else if path.hasSuffix("/v1/notes") { name = "granola-list-" + (query["cursor"] ?? "first") }
            else if path.hasSuffix("/transcript"), let id = path.split(separator: "/").dropLast().last { name = "granola-transcript-\(id)" }
            else if let range = path.range(of: "/v1/notes/") { name = "granola-note-" + path[range.upperBound...] }
            else { return answer(404) }
            let file = folder.appendingPathComponent(name + ".json")
            guard let data = try? Data(contentsOf: file) else { return name == "readwise-auth" ? answer(204) : answer(404) }
            return answer(200, data)
        }
    }
}
#endif
