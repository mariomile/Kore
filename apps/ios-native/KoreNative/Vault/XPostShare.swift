import Foundation

/// X posts the share sheet sent to the X type, written by the app: a post's
/// note is named after who wrote it and their first words, which only a read
/// of the post can tell, and the sheet never waits on the network. So the
/// sheet leaves the post in its inbox and the app, as it opens, reads it and
/// writes the note in `Input/X` as the bookmark sync writes it
/// (`XPostNote.source`), with a line in that day's daily under Links. Not in
/// the share sheet's build: it reads the network (`LinkContent`).
enum XPostShare {
    /// After this long a post that still cannot be read is written as its link alone.
    static let patience: TimeInterval = 7 * 24 * 3600

    /// Writes every X post waiting in `inbox` and returns the notes changed.
    /// `titles` are the vault's note titles (`TextRules.fold`), which a new
    /// note's title must not repeat: read only when there is one to name.
    /// One the network failed waits for the next time.
    static func drain(_ inbox: ShareInbox, into vault: Vault, titles: @autoclosure () -> Set<String>, now: Date = .now,
                      read: (SourceNote, Vault) async throws -> SourceNote.Content? = LinkContent.read) async -> [String] {
        var known: Set<String>?, changed: [String] = []
        for (taken, item) in inbox.claim(now: now, where: \.isXPost) {
            guard case .link(let url, _, let selection, _, _) = item.content, let id = LinkIDs.xPost(url) else {
                inbox.finish(taken)
                continue
            }
            // A post kept already is only linked: nothing to read.
            let kept = existing(id, in: vault)
            var post: SourceNote.Post?
            if kept == nil {
                do {
                    if case .post(let found)? = try await read(SourceNote(url: url, title: "", look: .text, captured: item.shared), vault)?.body { post = found }
                } catch {
                    // Offline: try again later, until it is plainly not coming.
                    guard now.timeIntervalSince(item.shared) > patience else {
                        inbox.release(taken)
                        continue
                    }
                }
            }
            var names = known ?? (kept == nil ? titles() : [])
            defer { if kept == nil { known = names } }
            do {
                changed += try vault.writeXPost(id: id, url: url, post: post, kept: kept, selection: selection, item: item, titles: &names)
                inbox.finish(taken)
            } catch {
                inbox.release(taken)
            }
        }
        return changed
    }

    /// The post notes of `Input/X` with their text.
    static func notes(in vault: Vault) -> [(path: String, text: String)] {
        let folder = vault.url(for: XPostNote.folder)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return files.filter { $0.pathExtension == "md" }.compactMap { file in
            let path = XPostNote.folder + "/" + file.lastPathComponent
            return (try? vault.read(path)).map { (path, $0) }
        }
    }

    /// The bookmark folders the post notes name (`raccolta`), the most used first:
    /// what the share sheet offers.
    static func collections(in vault: Vault) -> [String] {
        var counts: [String: Int] = [:]
        for note in notes(in: vault) {
            guard case .string(let name)? = NoteText.frontmatterValues(note.text).first(where: { $0.key == "raccolta" })?.value,
                  !name.isEmpty else { continue }
            counts[name, default: 0] += 1
        }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.localizedStandardCompare($1.key) == .orderedAscending }.map(\.key)
    }

    /// Whether `thought`'s paragraphs already run, in order, in the note's
    /// own section (`XPostNote.ownNotesHeading`, else the whole note): a
    /// retried share finds the thought it wrote, while the same words in the
    /// post's card or properties do not count.
    static func holds(_ thought: String, in text: String) -> Bool {
        func paragraphs(_ text: String) -> [String] {
            text.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        let heading = "\n## \(XPostNote.ownNotesHeading)\n"
        let own = paragraphs(text.range(of: heading, options: .backwards).map { String(text[$0.upperBound...]) } ?? text)
        let wanted = paragraphs(thought)
        guard !wanted.isEmpty, own.count >= wanted.count else { return false }
        return (0...(own.count - wanted.count)).contains { Array(own[$0..<($0 + wanted.count)]) == wanted }
    }

    /// The note in `Input/X` that already keeps post `id`, by its `url`
    /// property: a note's card can also link the post it quotes.
    static func existing(_ id: String, in vault: Vault) -> (path: String, title: String)? {
        guard id.allSatisfy(\.isNumber),
              let found = notes(in: vault).first(where: { note in
                  guard case .string(let url)? = NoteText.frontmatterValues(note.text).first(where: { $0.key == "url" })?.value else { return false }
                  return url.range(of: "/status/\(id)(?![0-9])", options: .regularExpression) != nil
              }) else { return nil }
        let heading = found.text.components(separatedBy: "\n").first { $0.hasPrefix("# ") }.map { String($0.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
        return (found.path, heading.flatMap { $0.isEmpty ? nil : $0 } ?? ((found.path as NSString).lastPathComponent as NSString).deletingPathExtension)
    }
}

extension Vault {
    /// Writes the shared post's note, or finds the one already kept, and
    /// links it from the day it was shared. Returns the paths changed.
    fileprivate func writeXPost(id: String, url: URL, post: SourceNote.Post?, kept: (path: String, title: String)?, selection: String,
                                item: ShareInbox.Item, titles: inout Set<String>) throws -> [String] {
        guard case .x(let collection) = item.place else { return [] }
        let today = DailyLayout.load(root: root).path(for: item.shared)
        let title: String, path: String
        if let kept {
            (path, title) = kept
            let thought = item.thought.trimmingCharacters(in: .whitespacesAndNewlines)
            if !thought.isEmpty, try !XPostShare.holds(thought, in: current(path)) { try edit(path) { NoteBlocks.appending(thought, to: $0) } }
            // The raccolta picked now files a post the bookmark sync already brought in.
            if !collection.isEmpty { try edit(path) { NoteText.settingProperty($0, key: "raccolta", value: .string(collection)) } }
        } else {
            let handle = post?.handle ?? LinkIDs.xHandle(url) ?? "i"
            let address = XPostNote.statusURL(handle: handle, id: id)
            let day = post?.posted.map(XPostNote.day)
            let base = XPostNote.title(name: post?.name ?? "", handle: handle, words: post?.words ?? "", day: day)
            let candidates = XPostNote.titles(base, day: day, id: id)
            title = candidates.first { !titles.contains(TextRules.fold($0)) } ?? candidates[candidates.count - 1]
            let card = XPostNote.card(url: address, author: post?.author, words: selection.isEmpty ? post?.words ?? "" : selection,
                                      images: post?.images ?? [], video: post?.video ?? false, quoted: post?.quoted)
            let source = XPostNote.source(title: title, card: card, url: address, name: post?.name ?? "", handle: handle,
                                          published: post?.posted.map(XPostNote.published), collection: collection, origin: .share,
                                          captured: XPostNote.captured(item.shared), note: item.thought)
            path = try createNote(titled: title, in: XPostNote.folder, text: source)
            titles.insert(TextRules.fold(title))
        }
        let line = XPostNote.dailyLine(title)
        guard try !current(today).contains(line) else { return [path] }
        try add(to: today) { NoteBlocks.appending(line, underSection: XPostNote.dailySection, in: $0) }
        return [path, today]
    }
}
