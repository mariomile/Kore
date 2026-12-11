import Foundation

/// Links in a chat answer that name a note, as Kore's chat opens them (PR 937,
/// `vaultNoteHref` and `useAnswerLinkNavigation`). Agents write Markdown links
/// too, not only [[wiki]] links: `[Captoo.io](Active/Projects/Captoo.io.md)`,
/// an absolute path on the Mac (`/Users/…/vault/Active/x.md`) or a `file://`
/// URL. A link with a web or app scheme is not a note link.
enum AnswerLinks {
    /// The schemes that are never a note: everything except `file`.
    private static var scheme: Regex<Substring> { #/^[a-zA-Z][a-zA-Z0-9+.\-]*:/# }

    /// The href as a path from the vault root, without the leading slash,
    /// percent-decoded and with any `#fragment` dropped; nil for a web or app
    /// link, or a path outside the vault. `roots` are the vault's folders
    /// (this device's); a Mac path through a folder of the same name counts too.
    static func vaultPath(_ href: String, roots: [String]) -> String? {
        var raw = href.trimmingCharacters(in: .whitespacesAndNewlines)
        var fileURL = false
        if let match = raw.firstMatch(of: #/^(?i:file):\/\/(?i:localhost)?(?=\/)/#) {
            raw = String(raw[match.range.upperBound...])
            fileURL = true
        }
        let drive = raw.firstMatch(of: #/^[a-zA-Z]:[\\\/]/#) != nil
        if !drive, raw.firstMatch(of: scheme) != nil { return nil }
        let slashed = raw.replacingOccurrences(of: "\\", with: "/")
        let decoded = slashed.removingPercentEncoding ?? slashed
        for root in roots {
            var base = root.replacingOccurrences(of: "\\", with: "/")
            while base.hasSuffix("/") { base.removeLast() }
            guard !base.isEmpty else { continue }
            base += "/"
            for candidate in [slashed, decoded] where candidate.lowercased().hasPrefix(base.lowercased()) {
                return clean(String(candidate.dropFirst(base.count)))
            }
            // The same vault on the Mac sits at another path: an absolute path
            // through a folder of the vault's own name lands in it here.
            let name = "/" + (base.dropLast() as NSString).lastPathComponent + "/"
            for candidate in [slashed, decoded] where candidate.hasPrefix("/") || drive {
                if let range = candidate.range(of: name, options: [.caseInsensitive, .backwards]) {
                    return clean(String(candidate[range.upperBound...]))
                }
            }
        }
        // An absolute path that is not under the vault, or a file URL: outside.
        if fileURL || looksAbsolute(slashed) { return nil }
        return clean(slashed)
    }

    /// The note's title a missing path falls back to: its file name without `.md`.
    static func fileTitle(_ path: String) -> String? {
        let name = (path as NSString).lastPathComponent
        let title = name.lowercased().hasSuffix(".md") ? String(name.dropLast(3)) : name
        return title.isEmpty ? nil : title
    }

    /// A path from the vault root: fragment off, decoded, no leading slash.
    private static func clean(_ path: String) -> String? {
        let bare = path.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        var out = bare.removingPercentEncoding ?? bare
        while out.hasPrefix("/") { out.removeFirst() }
        return out.isEmpty ? nil : out
    }

    /// A Mac path a vault-relative link never starts with.
    private static func looksAbsolute(_ path: String) -> Bool {
        ["/Users/", "/Volumes/", "/private/", "/var/", "/tmp/", "/etc/", "/System/", "/Library/", "/Applications/", "/home/"]
            .contains { path.hasPrefix($0) }
            || path.firstMatch(of: #/^[a-zA-Z]:\//#) != nil
    }

    /// Where the link goes: the note at that path (`.md` added when it has
    /// none), else the note titled by the file name; nil (nothing happens)
    /// for a path above the vault or no such note. An attachment's path is
    /// never a note, so only its file name can still match a title.
    static func note(for href: String, roots: [String], resolve: (String) -> String?) -> String? {
        guard let path = vaultPath(href, roots: roots) else { return nil }
        guard !path.split(separator: "/").contains(where: { $0 == ".." || $0.hasPrefix(".") }) else { return nil }
        let name = (path as NSString).lastPathComponent
        let ext = name.dropFirst().contains(".") ? (name as NSString).pathExtension.lowercased() : ""
        if ext.isEmpty || ext == "md" {
            let exact = ext.isEmpty ? path + ".md" : path
            if let found = resolve(exact), found.lowercased() == exact.lowercased() { return found }
        }
        return fileTitle(path).flatMap(resolve)
    }
}
