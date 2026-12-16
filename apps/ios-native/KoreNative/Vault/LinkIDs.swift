import Foundation

/// The video or post a link names, read from its address alone.
enum LinkIDs {
    /// The video a YouTube link plays (core embed-player.ts `youtubeId`).
    static func youtube(_ link: String) -> String? {
        guard let url = URL(string: link), let host = url.host?.lowercased() else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        var id: String?
        if host == "youtu.be" {
            id = parts.first
        } else if host == "youtube.com" || host.hasSuffix(".youtube.com") || host == "youtube-nocookie.com" {
            if parts.first == "watch" {
                id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value
            } else if let first = parts.first, ["shorts", "embed", "live", "v"].contains(first), parts.count > 1 {
                id = parts[1]
            }
        }
        guard let id, id.count >= 6, id.range(of: #"^[\w-]+$"#, options: .regularExpression) != nil else { return nil }
        return id
    }

    /// The post an X (or twitter.com) status link addresses.
    static func xPost(_ url: URL) -> String? {
        guard let host = url.host?.lowercased(), ["x.com", "www.x.com", "mobile.x.com", "twitter.com", "www.twitter.com", "mobile.twitter.com"].contains(host),
              let status = url.path.range(of: #"^/(?:\w{1,15}|i(?:/web)?)/status(?:es)?/\d{1,20}(?=/|$)"#, options: .regularExpression) else { return nil }
        return url.path[status].split(separator: "/").last.map(String.init)
    }

    /// Who wrote the post, from `x.com/<handle>/status/<id>`; nil for `/i/status/…`.
    static func xHandle(_ url: URL) -> String? {
        guard xPost(url) != nil, let handle = url.path.split(separator: "/").first, handle != "i" else { return nil }
        return String(handle)
    }

    /// LinkedIn, including its `lnkd.in` short links (Kore's isLinkedInUrl).
    static func isLinkedIn(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        return host == "linkedin.com" || host.hasSuffix(".linkedin.com") || host == "lnkd.in"
    }
}
