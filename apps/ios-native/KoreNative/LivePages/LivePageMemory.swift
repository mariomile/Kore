import CryptoKit
import Foundation

/// What this device alone keeps of a live page: that the person let it read
/// their notes, its last two versions that opened without errors, and its
/// last picture. The picture and the versions never leave the device; the
/// page's file itself holds no notes.
struct LivePageMemory: Sendable {
    let folder: URL

    private static func base(vault: String) -> URL {
        URL.applicationSupportDirectory.appendingPathComponent("LivePages/\(digest(vault))", isDirectory: true)
    }

    /// The page at `path` of the vault Kore knows as `vault`.
    init(page path: String, vault: String) { self.init(page: path, in: Self.base(vault: vault)) }

    init(page path: String, in base: URL) {
        folder = base.appendingPathComponent(Self.digest(TextRules.foldPath(path)), isDirectory: true)
    }

    private static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private func read(_ name: String) -> Data? { try? Data(contentsOf: folder.appendingPathComponent(name)) }

    /// Whether it was kept: a full disk is told in the log.
    @discardableResult private func write(_ data: Data, _ name: String) -> Bool {
        if !FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            Self.keepOutOfBackups(folder)
        }
        do {
            try data.write(to: folder.appendingPathComponent(name), options: .atomic)
            return true
        } catch {
            print("[kore-native] live page: \(name) not kept: \(error.localizedDescription)")
            return false
        }
    }

    private static func keepOutOfBackups(_ folder: URL) {
        var folder = folder, only = URLResourceValues()
        only.isExcludedFromBackup = true
        try? folder.setResourceValues(only)
    }

    func forget() { try? FileManager.default.removeItem(at: folder) }

    /// Takes all of it away from the page, which is going to the trash: a new
    /// one in its place starts from nothing. Returns where it waits, for Undo:
    /// in the system's temporary folder, so it goes by itself.
    func setAside() -> URL? {
        let aside = FileManager.default.temporaryDirectory.appendingPathComponent("LivePage-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.moveItem(at: folder, to: aside)
            return aside
        } catch {
            forget()
            return nil
        }
    }

    /// The page is back from the trash, and so is what `setAside` took.
    func bringBack(_ aside: URL) {
        forget()
        try? FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try FileManager.default.moveItem(at: aside, to: folder)
        } catch {
            // The page itself is back: it asks for its permissions again, and
            // its older versions are gone.
            print("[kore-native] live page: not brought back: \(error.localizedDescription)")
        }
    }

    /// Forgets the pages that are not in `pages` any more: one deleted or
    /// moved outside Kore leaves no picture behind.
    static func prune(vault: String, keeping pages: [String]) { prune(in: base(vault: vault), keeping: pages) }

    static func prune(in base: URL, keeping pages: [String]) {
        let kept = Set(pages.map { digest(TextRules.foldPath($0)) })
        for folder in (try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? [] where !kept.contains(folder.lastPathComponent) {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    // MARK: Consent

    /// Has the person let this page read all of `reads`? A page that comes to
    /// ask for more asks again; one that asks for less does not.
    func allows(_ reads: LivePageManifest.Scope) -> Bool {
        guard let allowed = read("allowed.json").flatMap({ try? JSONDecoder().decode(LivePageManifest.Scope.self, from: $0) }) else { return false }
        return allowed.covers(reads)
    }

    func allow(_ reads: LivePageManifest.Scope) {
        if let data = try? JSONEncoder().encode(reads) { write(data, "allowed.json") }
    }

    /// What the person answered when it asked to change notes.
    private struct Answer: Codable { let changes: LivePageManifest.Changes, reads: LivePageManifest.Scope, isAllowed: Bool }

    /// Did the person let this page make `changes` in the notes it `reads`?
    /// Nil when they have not been asked, or it has come to ask for more
    /// since, of either. A page that changes nothing has nothing to ask.
    func lets(_ changes: LivePageManifest.Changes, in reads: LivePageManifest.Scope) -> Bool? {
        guard !changes.isEmpty else { return false }
        guard let answer = read("changes.json").flatMap({ try? JSONDecoder().decode(Answer.self, from: $0) }),
              answer.changes.covers(changes), answer.reads.covers(reads) else { return nil }
        return answer.isAllowed
    }

    func answer(_ changes: LivePageManifest.Changes, in reads: LivePageManifest.Scope, _ isAllowed: Bool) {
        guard let data = try? JSONEncoder().encode(Answer(changes: changes, reads: reads, isAllowed: isAllowed)), !write(data, "changes.json") else { return }
        // An older yes must not stand in for this answer: the page asks again.
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("changes.json"))
    }

    // MARK: Versions

    private func kept(_ name: String) -> String? { read(name).map { String(decoding: $0, as: UTF8.self) } }

    /// `html` opened and drew without an error. A page that only took another
    /// name, here or on another device, is still the same version.
    func opened(_ html: String) {
        let last = kept("last.html")
        guard last != html else { return }
        if let last, !LivePageFile.isSame(last, html) { write(Data(last.utf8), "before.html") }
        write(Data(html.utf8), "last.html")
    }

    /// The newest version that opened and is not `html`, under the name the
    /// page goes by now.
    func version(before html: String) -> String? {
        guard let before = ["last.html", "before.html"].lazy.compactMap(kept).first(where: { !LivePageFile.isSame($0, html) }) else { return nil }
        // Written again only when the name is another: the rest of the mark stays as it was typed.
        guard case .live(let now) = LivePageFile(html: html), case .live(let then) = LivePageFile(html: before), then.name != now.name else { return before }
        return LivePageFile.renamed(before, to: now.name) ?? before
    }

    // MARK: Summary

    /// The notes as they stood when something was drawn of them.
    struct Look: Codable, Equatable, Sendable {
        let stamp: String
        let day: String
        /// `LivePageDoor.privacy`: a note made private since is in no answer.
        let privacy: String
    }

    private struct Told: Codable { let summary: LivePageSummary, look: Look }

    func keep(_ summary: LivePageSummary, _ look: Look) {
        if let data = try? JSONEncoder().encode(Told(summary: summary, look: look)) { write(data, "summary.json") }
        NotificationCenter.default.post(name: Self.told, object: folder)
    }

    /// A page drew itself again and has something new to say of itself; the
    /// object is the `folder` of its memory. Posted off the main thread.
    static let told = Notification.Name("koreLivePageTold")

    /// The page in a few words, and whether it still says so of the notes as
    /// they are `now`; nil when it may tell of one that is private by now.
    func summary(_ now: Look) -> (summary: LivePageSummary, isCurrent: Bool)? {
        guard let told = read("summary.json").flatMap({ try? JSONDecoder().decode(Told.self, from: $0) }), told.look.privacy == now.privacy else { return nil }
        return (told.summary, told.look == now)
    }

    // MARK: Picture

    /// What the picture was taken of: shown again only to the same eyes. A
    /// note made private since drops it (`LivePageDoor.privacy`).
    struct Frame: Codable, Equatable {
        let isDark: Bool
        let width: Int
        let privacy: String
    }

    func picture(_ frame: Frame) -> Data? {
        guard read("picture.json").flatMap({ try? JSONDecoder().decode(Frame.self, from: $0) }) == frame else { return nil }
        return read("picture")
    }

    func keep(picture: Data, _ frame: Frame) {
        guard let data = try? JSONEncoder().encode(frame) else { return }
        // The old picture never stands under the new frame.
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("picture.json"))
        write(picture, "picture")
        write(data, "picture.json")
    }
}
