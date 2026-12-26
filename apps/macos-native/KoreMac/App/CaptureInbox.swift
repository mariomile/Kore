import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Writes what the capture inbox holds into the vault, as Tauri's
/// capture-drain.ts does: the Chrome extension's host (`kore-capture-host`)
/// spools every saved page into `.kore/inbox/` even while Kore is closed,
/// and the app writes them in on open and as they arrive. A page becomes a
/// capture note linked from its day's `## [[Links]]`; a `kore://append` line
/// joins its day's list. A spool goes only once its note is written, so a
/// crash in between writes it again, never loses it.
enum CaptureInbox {
    static let folder = ".kore/inbox"
    /// Spools that are not envelopes: moved here, never deleted (a newer
    /// extension's capture this build cannot read yet keeps its link).
    static let rejectedFolder = ".kore/inbox-rejected"
    static let linksTitle = "Links"
    /// Long edge of a capture's screenshot, as Tauri stores it.
    static let screenshotLongEdge = 1600
    /// A screenshot no envelope claims after this was left by a crash.
    static let orphanAge: TimeInterval = 60 * 60

    struct Outcome: Equatable, Sendable {
        var pending = 0
        var drained = 0
        /// Pages saved again the same day, refreshed in place.
        var deduped = 0
        var invalid = 0
        /// Why spools are left, nil when the inbox drained.
        var stopped: String?
        /// The notes written, for the list and the open editor to read again.
        var changed: [String] = []
    }

    /// Drains the inbox of `vault`, oldest first. Never throws: the first
    /// failure stops the pass and leaves that spool and the rest for the next.
    static func drain(_ vault: Vault, now: Date = .now) -> Outcome {
        let fm = FileManager.default
        let inbox = vault.url(for: folder)
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        guard let listed = try? fm.contentsOfDirectory(at: inbox, includingPropertiesForKeys: keys) else { return Outcome() }
        let entries: [(name: String, modified: Date)] = listed.compactMap { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            // The host's `.tmp-…` files and folders are not spools.
            guard values?.isRegularFile == true, !url.lastPathComponent.hasPrefix(".") else { return nil }
            return (url.lastPathComponent, values?.contentModificationDate ?? .distantPast)
        }
        let spools = entries.filter { $0.name.hasSuffix(".json") }.sorted { ($0.modified, $0.name) < ($1.modified, $1.name) }
        var outcome = Outcome(pending: spools.count)
        var writer = Writer(vault: vault)
        for spool in spools {
            do {
                switch CaptureEnvelope.parse(try Data(contentsOf: inbox.appendingPathComponent(spool.name))) {
                case nil:
                    for name in [spool.name] + siblings(of: spool.name, in: entries.map(\.name)) { try quarantine(name, in: vault) }
                    outcome.invalid += 1
                    continue
                case .elsewhere?:
                    continue
                case .text(let text)?:
                    outcome.changed.append(try writer.write(text))
                    try remove(spool.name, in: vault)
                case .link(let link)?:
                    let written = try writer.write(link)
                    outcome.changed += written.paths
                    if written.refreshed { outcome.deduped += 1 }
                    try remove(spool.name, in: vault)
                    if let shot = link.screenshotRef { try remove(shot, in: vault) }
                }
                outcome.drained += 1
            } catch {
                outcome.stopped = error.localizedDescription
                return outcome
            }
        }
        do { try sweepOrphans(entries, in: vault, now: now) } catch { outcome.stopped = error.localizedDescription }
        return outcome
    }

    // MARK: Spool files

    /// Whether `name` is a plain file name, never one that reaches outside the inbox.
    static func isSpoolName(_ name: String) -> Bool {
        !name.isEmpty && !name.contains("/") && !name.contains("\\") && !name.hasPrefix(".")
    }

    /// The inbox file named `name`; a name that could reach outside it is refused.
    static func spool(_ name: String, in vault: Vault) throws -> URL {
        guard isSpoolName(name) else { throw CocoaError(.fileReadInvalidFileName) }
        return vault.url(for: folder).appendingPathComponent(name)
    }

    /// A page into the inbox as the extension spools one (`captureInboxSpool`),
    /// so it rides the same drain, same-day dedup and enrichment.
    static func enqueue(url: String, title: String, contentText: String, source: String, in vault: Vault, now: Date = .now) throws {
        let id = UUID().uuidString.lowercased()
        let stamp = ISO8601DateFormatter()
        stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var envelope: [String: Any] = ["version": 1, "id": id, "url": url, "title": title,
                                       "capturedAt": stamp.string(from: now), "source": source]
        let text = contentText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { envelope["contentText"] = text }
        let target = try spool("\(id).json", in: vault)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: envelope).write(to: target, options: .atomic)
    }

    private static func remove(_ name: String, in vault: Vault) throws {
        do { try FileManager.default.removeItem(at: spool(name, in: vault)) } catch CocoaError.fileNoSuchFile {}
    }

    private static func quarantine(_ name: String, in vault: Vault) throws {
        let fm = FileManager.default
        let rejected = vault.url(for: rejectedFolder)
        try fm.createDirectory(at: rejected, withIntermediateDirectories: true)
        let target = rejected.appendingPathComponent(name)
        // The same capture id is the same content: the newer copy wins.
        try? fm.removeItem(at: target)
        do { try fm.moveItem(at: spool(name, in: vault), to: target) } catch CocoaError.fileNoSuchFile {}
    }

    /// The id a spool belongs to: its name up to the first dot.
    private static func stem(_ name: String) -> Substring { name.prefix { $0 != "." } }

    /// The screenshot or files riding with envelope `name`.
    private static func siblings(of name: String, in names: [String]) -> [String] {
        names.filter { $0 != name && !$0.hasSuffix(".json") && stem($0) == stem(name) }
    }

    /// Removes files no envelope claims once no producer can still be writing one.
    private static func sweepOrphans(_ entries: [(name: String, modified: Date)], in vault: Vault, now: Date) throws {
        let claimed = Set(entries.filter { $0.name.hasSuffix(".json") }.map { stem($0.name) })
        for entry in entries where !entry.name.hasSuffix(".json") && !claimed.contains(stem(entry.name))
            && now.timeIntervalSince(entry.modified) > orphanAge {
            try remove(entry.name, in: vault)
        }
    }

    // MARK: Screenshots

    /// A capture's picture at its asset path, for Kore Cloud to carry.
    static func writePicture(_ jpeg: Data, of note: CaptureNote, in vault: Vault) throws {
        let target = vault.url(for: note.assetPath)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try jpeg.write(to: target, options: .atomic)
        Vault.wrote(target)
    }

    /// The picture as a JPEG no longer than `longEdge` on its long side; nil
    /// when the bytes are not a picture (the capture keeps its link).
    static func downscaledJPEG(_ data: Data, longEdge: Int = screenshotLongEdge) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: longEdge,
              ] as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }
}

// MARK: - Writing a capture

extension CaptureInbox {
    /// One pass's writes: the Links note is looked up once per pass.
    struct Writer {
        let vault: Vault
        private var linksReady = false

        init(vault: Vault) { self.vault = vault }

        /// A line on its day's note: the end of the list the note ends with.
        mutating func write(_ text: CaptureEnvelope.Text) throws -> String {
            let daily = DailyLayout.load(root: vault.root).path(for: text.capturedAt)
            try edit(daily) { NoteBlocks.appending(item: text.text, kind: text.kind, to: $0) }
            return daily
        }

        /// A page: its capture note, then its line under the day's Links.
        /// The same page (and selection) saved again that day refreshes the
        /// note it already has instead of adding a second. A note the user
        /// wrote in, or made private, stays as it is.
        mutating func write(_ link: CaptureEnvelope.Link) throws -> (paths: [String], refreshed: Bool) {
            let daily = DailyLayout.load(root: vault.root).path(for: link.capturedAt)
            try ensureLinksNote()
            let dailyText = try current(daily)
            let selection = link.selection?.trimmingCharacters(in: .whitespacesAndNewlines)
            let selectionHash = selection.flatMap { $0.isEmpty ? nil : PastedResources.hash($0) }
            let existing = try sameDayCapture(in: dailyText, url: link.url, selectionHash: selectionHash)
            if let existing, existing.isUsers { return ([], true) }
            let note = existing?.note ?? CaptureNote(base: CaptureNote.base(capturedAt: link.capturedAt, id: link.id), in: vault)
            let isPrivate = NoteText.isPrivate(dailyText)

            var hasScreenshot = false
            if let ref = link.screenshotRef {
                let bytes: Data?
                do { bytes = try Data(contentsOf: CaptureInbox.spool(ref, in: vault)) } catch CocoaError.fileReadNoSuchFile { bytes = nil }
                if let jpeg = bytes.flatMap({ CaptureInbox.downscaledJPEG($0) }) {
                    try CaptureInbox.writePicture(jpeg, of: note, in: vault)
                    hasScreenshot = true
                }
            }

            let source = note.source(link, over: existing?.source, hasScreenshot: hasScreenshot, status: isPrivate ? .skipped : .pending,
                                     selectionHash: selectionHash, isPrivate: isPrivate)
            // Written in since it was read: the user's, so it stays.
            try vault.change(note.notePath) { $0 == existing?.source ? source : nil }
            if let origin = PastedResources.origin(of: note.notePath, text: source) {
                PastedResources.collect(link: link.url, from: origin, in: vault)
            }

            let title = CaptureNote.displayTitle(link)
            var next = dailyText
            if let existing, existing.title != title {
                // The refresh retitled the note: its line in the day follows,
                // unless the user wrote their own words there.
                next = CaptureNote.retitled(next, base: note.base, from: existing.title, to: title)
            }
            if !next.contains("[[\(note.base)") {
                next = NoteBlocks.appending(listItem: "[[\(note.base)|\(title)]]", underSection: CaptureInbox.linksTitle, in: next)
            } else if let section = NoteBlocks.section(CaptureInbox.linksTitle, in: next.components(separatedBy: "\n")),
                      !next.components(separatedBy: "\n")[section.lowerBound].contains("[[") {
                var lines = next.components(separatedBy: "\n")
                lines[section.lowerBound] = "## [[\(CaptureInbox.linksTitle)]]"
                next = lines.joined(separator: "\n")
            }
            if next != dailyText { _ = try vault.save(next, to: daily, base: dailyText) }
            return ([note.notePath, daily], existing != nil)
        }

        /// The note every day's Links section links: made the first time, as
        /// `resolveOrCreateNoteWithTitle` does, never a second copy.
        private mutating func ensureLinksNote() throws {
            guard !linksReady else { return }
            if case .missing = vault.lookupNoteFile(named: CaptureInbox.linksTitle) {
                _ = try vault.createLinkedNote(titled: CaptureInbox.linksTitle)
            }
            linksReady = true
        }

        struct SameDay {
            let note: CaptureNote
            let source: String
            let title: String
            /// Private, or its body is no longer the one Kore wrote.
            let isUsers: Bool
        }

        /// The capture note this day's Links section already holds for this
        /// page and selection. The whole section is looked at, so a link an
        /// older build wrote below the user's prose still counts.
        private func sameDayCapture(in daily: String, url: String, selectionHash: String?) throws -> SameDay? {
            let lines = daily.components(separatedBy: "\n")
            guard let section = NoteBlocks.section(CaptureInbox.linksTitle, in: lines) else { return nil }
            let text = lines[section].joined(separator: "\n")
            for match in text.matches(of: /\[\[([^\[\]|#\r\n]+)/) {
                let target = String(match.output.1).trimmingCharacters(in: .whitespaces)
                guard CaptureNote.isCapture(target) else { continue }
                let note = CaptureNote(base: String(target.split(separator: "/").last ?? ""), in: vault)
                // A capture note that cannot be read stops the pass: skipping it
                // would capture the same page a second time.
                guard let source = try Vault.existingText(vault.url(for: note.notePath)) else { continue }
                let keys = Dictionary(NoteText.frontmatterValues(source).map { ($0.key, $0.value.text) }, uniquingKeysWith: { first, _ in first })
                guard keys["captureUrl"] == url, keys["captureSelectionHash"] == selectionHash else { continue }
                let heading = source.components(separatedBy: "\n").first { $0.hasPrefix("# ") }
                return SameDay(note: note, source: source, title: heading.map { String($0.dropFirst(2)).trimmingCharacters(in: .whitespaces) } ?? note.base,
                               isUsers: NoteText.isPrivate(source) || PastedResources.hash(String(NoteText.splitFrontmatter(source).1)) != keys["captureHash"])
            }
            return nil
        }

        /// A note's text, empty when there is none yet; one that is there and
        /// cannot be read throws, never written over.
        private func current(_ path: String) throws -> String {
            try Vault.existingText(vault.url(for: path)) ?? ""
        }

        private func edit(_ path: String, _ change: (String) -> String) throws {
            let base = try current(path)
            _ = try vault.save(change(base), to: path, base: base)
        }
    }
}
