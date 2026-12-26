import Foundation

/// Where the caret stood in each note when it was last left (Tauri keeps
/// this per history entry; the phone keeps it per note). Oldest entries go
/// first once the map is full.
enum CaretMemory {
    static let cap = 200
    private static let storageKey = "kore.noteCarets"
    /// Paths oldest first, each with the caret's offset and selection length.
    private static var cache: [(path: String, at: Int, length: Int)]?
    private static var pending: DispatchWorkItem?

    static func saved(_ path: String) -> NSRange? {
        load()
        guard let hit = cache?.first(where: { $0.path == path }) else { return nil }
        return NSRange(location: hit.at, length: hit.length)
    }

    static func remember(_ range: NSRange, for path: String) {
        load()
        cache?.removeAll { $0.path == path }
        cache?.append((path, range.location, range.length))
        if let count = cache?.count, count > cap { cache?.removeFirst(count - cap) }
        pending?.cancel()
        let work = DispatchWorkItem { flush() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    static func flush() {
        guard pending != nil else { return }
        pending?.cancel()
        pending = nil
        guard let cache else { return }
        UserDefaults.standard.set(cache.map { [$0.path, $0.at, $0.length] as [Any] }, forKey: storageKey)
    }

    /// The saved selection kept inside `text`, whole characters of it, as
    /// the note may have changed since (a sync, an agent).
    static func clamped(_ range: NSRange, to text: NSString) -> NSRange {
        let at = text.wholeCaret(at: range.location)
        return NSRange(location: at, length: max(0, text.wholeCaret(at: range.location + max(0, range.length)) - at))
    }

    /// The end of the title line's text, before its newline.
    static func titleEnd(of line: NSRange, in text: NSString) -> Int {
        var end = NSMaxRange(line)
        while end > line.location, text.character(at: end - 1) == 10 || text.character(at: end - 1) == 13 { end -= 1 }
        return end
    }

    private static func load() {
        guard cache == nil else { return }
        let raw = UserDefaults.standard.array(forKey: storageKey) as? [[Any]] ?? []
        cache = raw.compactMap { row in
            guard row.count == 3, let path = row[0] as? String, let at = row[1] as? Int, let length = row[2] as? Int else { return nil }
            return (path, at, length)
        }
    }
}
