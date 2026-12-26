import Foundation

/// Fills in what a capture saved before its page was read, as Tauri's
/// capture-enrichment.ts does: the page's description and title from its
/// meta tags, a preview picture when the capture has no screenshot, then the
/// default AI provider's title and description. A capture the user edited,
/// or a private one, is marked `skipped` and never read again; one whose page
/// or provider could not be reached stays `pending` for the next pass.
///
/// A retitle touches two notes (the capture's H1, its line in the day), so
/// it goes in two steps Tauri can resume and so can this: the note is
/// written `pending` with `captureDailyFromTitle` and `captureFinalizeStatus`,
/// then the day, then the note's final status.
enum CaptureEnrichment {
    struct Outcome: Equatable {
        var pending = 0, enriched = 0, skipped = 0
        /// Every note a pass wrote, for the open views to read again.
        var changed: Set<String> = []
    }

    /// What a page says about itself.
    struct PageMeta: Equatable, Sendable {
        var title: String?
        var description: String?
        var siteName: String?
        var imageURL: String?
    }

    enum Scrape: Sendable {
        /// The page answered: its tags, nil when it has none worth reading.
        case page(PageMeta?)
        /// Offline, rate limited or down: the capture waits for the next pass.
        case unreachable
    }

    /// What a pass reads from outside the vault. Tests pass stubs.
    struct Sources {
        var scrape: (URL) async -> Scrape
        var image: (URL) async -> Data?
        /// The default AI provider, nil when none is set.
        var provider: AIProviderConfig?
        var hasCredential: (AIProviderConfig) async -> Bool
        var complete: (AIProviderConfig, _ system: String, _ prompt: String) async throws -> String
    }

    /// One pass over every pending capture, oldest first. `isStale` ends it
    /// between captures: a page just saved, or another vault, does not wait.
    static func run(_ vault: Vault, sources: Sources, isStale: () async -> Bool = { false }) async -> Outcome {
        let pass = Pass(vault: vault, sources: sources)
        let captures = pendingCaptures(in: vault)
        pass.outcome.pending = captures.count
        guard !captures.isEmpty else { return pass.outcome }
        var hasCredential = false
        if let provider = sources.provider { hasCredential = await sources.hasCredential(provider) }
        for capture in captures {
            if await isStale() { break }
            do {
                try await pass.enrich(capture, hasCredential: hasCredential)
                pass.outcome.enriched += 1
            } catch Stop.skipped {
                pass.outcome.skipped += 1
            } catch Stop.gone, Stop.waiting {
                continue
            } catch {
                // A write that failed or a refused key fails the next one too: try on the next pass.
                NSLog("Kore: capture enrichment stopped at %@: %@", capture.note.notePath, String(describing: error))
                break
            }
        }
        return pass.outcome
    }

    // MARK: Which captures

    struct Capture {
        let note: CaptureNote
        let dailyPath: String
    }

    /// Capture notes in the notes folder whose `captureStatus` is `pending`.
    static func pendingCaptures(in vault: Vault) -> [Capture] {
        let folder = vault.url(for: vault.newNoteFolder)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let layout = DailyLayout.load(root: vault.root)
        return names.filter { $0.hasSuffix(".md") }.map { String($0.dropLast(3)) }.filter(CaptureNote.isCapture).sorted()
            .compactMap { base in
                let note = CaptureNote(base: base, in: vault)
                guard let day = day(of: base),
                      let text = try? Vault.existingText(vault.url(for: note.notePath)),
                      Snapshot(text) != nil else { return nil }
                return Capture(note: note, dailyPath: layout.path(for: day))
            }
    }

    /// The day in a capture's name (`capture-2026-06-12-…`), at noon so no
    /// time zone moves it.
    private static func day(of base: String) -> Date? {
        let parts = base.split(separator: "-").dropFirst().prefix(3).compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    /// A pending capture as it is on disk.
    struct Snapshot {
        let source: String
        let body: String
        let title: String
        let keys: [String: String]
        let isPrivate: Bool

        /// Nil for a note that is not (or no longer) a pending capture.
        init?(_ source: String?) {
            guard let source else { return nil }
            let values = NoteText.frontmatterValues(source)
            let keys = Dictionary(values.map { ($0.key, $0.value.text) }, uniquingKeysWith: { first, _ in first })
            guard keys["captureStatus"] == CaptureNote.Status.pending.rawValue, keys["captureUrl"] != nil else { return nil }
            self.source = source
            body = String(NoteText.splitFrontmatter(source).1)
            title = NoteText.leadingHeading(source) ?? ""
            self.keys = keys
            isPrivate = NoteText.isPrivate(source)
        }

        var url: String { keys["captureUrl"] ?? "" }
        var hash: String { keys["captureHash"] ?? "" }
    }

    private enum Stop: Error { case gone, skipped, waiting }

    // MARK: One pass

    private final class Pass {
        let vault: Vault
        let sources: Sources
        var outcome = Outcome()

        init(vault: Vault, sources: Sources) {
            self.vault = vault
            self.sources = sources
        }

        func enrich(_ capture: Capture, hasCredential: Bool) async throws {
            var snapshot = try current(capture)
            if snapshot.keys["captureDailyFromTitle"] != nil {
                if try finish(capture) == .done { return }
                snapshot = try current(capture)
            }
            let provider = sources.provider
            let metadataDone = snapshot.keys["captureMetadataStatus"] == "done"
            if metadataDone, !hasCredential {
                guard provider == nil else { throw Stop.waiting }
                try persist(capture, expected: snapshot.hash, body: snapshot.body, from: snapshot.title, to: snapshot.title, status: .done)
                return
            }

            var meta: PageMeta?
            var screenshot: String?
            if metadataDone {
                meta = PageMeta(title: snapshot.title, description: CaptureNote.description(in: snapshot.body))
            } else {
                if let url = URL(string: snapshot.url) {
                    guard case let .page(page) = await sources.scrape(url) else { throw Stop.waiting }
                    meta = page
                }
                if snapshot.keys["captureScreenshot"] == nil, let image = meta?.imageURL.flatMap(URL.init(string:)),
                   let jpeg = await sources.image(image).flatMap({ CaptureInbox.downscaledJPEG($0) }) {
                    _ = try current(capture)
                    // A preview is a nicety: the description still lands when it cannot be kept.
                    if (try? CaptureInbox.writePicture(jpeg, of: capture.note, in: vault)) != nil { screenshot = capture.note.assetPath }
                }
            }
            snapshot = try current(capture)

            let placeholder = CaptureNote.displayTitle(title: "", url: snapshot.url)
            let metaTitle = snapshot.title == placeholder ? meta?.title.flatMap(CaptureNote.pageTitle) : nil
            let shownTitle = metaTitle ?? snapshot.title
            var body = snapshot.body
            if !CaptureNote.hasDescription(body), let description = meta?.description { body = CaptureNote.withDescription(body, description) }
            if let metaTitle { body = CaptureNote.withTitle(body, metaTitle) }
            if let screenshot { body = CaptureNote.withScreenshot(body, title: shownTitle, path: screenshot) }

            guard let provider else {
                // The retitle lands `pending` first, so a provider set up before
                // the day's line follows still gets to run on this capture.
                let retitled = shownTitle != snapshot.title
                let hash = try persist(capture, expected: snapshot.hash, body: body, from: snapshot.title, to: shownTitle,
                                       status: retitled ? .pending : .done, screenshot: screenshot)
                if retitled { try persist(capture, expected: hash, body: body, from: shownTitle, to: shownTitle, status: .done) }
                return
            }
            var hash = snapshot.hash
            if !metadataDone {
                hash = try persist(capture, expected: snapshot.hash, body: body, from: snapshot.title, to: shownTitle,
                                   status: .pending, screenshot: screenshot)
            }
            guard hasCredential else { throw Stop.waiting }

            snapshot = try current(capture, expected: hash)
            let prompt = CaptureEnrichment.prompt(url: snapshot.url, title: snapshot.title, meta: meta, pageText: CaptureNote.pageText(in: snapshot.body))
            // An answer that does not parse, or a request the provider refuses
            // for good, is not asked again: the page's own tags stay.
            var generated: (title: String?, description: String)?
            do {
                generated = CaptureEnrichment.parse(try await sources.complete(provider, CaptureEnrichment.system, prompt))
            } catch let failure as LLM.Failure where [401, 403].contains(failure.status) {
                throw failure
            } catch let failure as LLM.Failure where failure.isRefusal {
                generated = nil
            } catch {
                throw Stop.waiting
            }
            snapshot = try current(capture, expected: hash)

            let aiTitle = generated?.title
            let description = generated.map { CaptureNote.oneLine($0.description) } ?? ""
            var enriched = description.isEmpty ? snapshot.body : CaptureNote.withDescription(snapshot.body, description)
            if let aiTitle { enriched = CaptureNote.withTitle(enriched, aiTitle) }
            try persist(capture, expected: hash, body: enriched, from: snapshot.title, to: aiTitle ?? snapshot.title, status: .done,
                        provider: description.isEmpty && aiTitle == nil ? nil : provider)
        }

        /// The capture as it is now; a private, edited or vanished one stops here.
        private func current(_ capture: Capture, expected: String? = nil) throws -> Snapshot {
            guard let snapshot = Snapshot(try Vault.existingText(vault.url(for: capture.note.notePath))) else { throw Stop.gone }
            guard try untouched(snapshot, expected: expected ?? snapshot.hash, capture) else {
                try markSkipped(capture)
                throw Stop.skipped
            }
            return snapshot
        }

        private func untouched(_ snapshot: Snapshot, expected: String, _ capture: Capture) throws -> Bool {
            let daily = try Vault.existingText(vault.url(for: capture.dailyPath)) ?? ""
            return !snapshot.isPrivate && !NoteText.isPrivate(daily) && PastedResources.hash(snapshot.body) == expected
        }

        private func markSkipped(_ capture: Capture) throws {
            guard Snapshot(try Vault.existingText(vault.url(for: capture.note.notePath))) != nil else { return }
            try vault.change(capture.note.notePath) { onDisk in
                guard let onDisk else { throw Stop.gone }
                return Self.setting(onDisk, ["captureStatus": .string(CaptureNote.Status.skipped.rawValue),
                                             "captureDailyFromTitle": nil, "captureFinalizeStatus": nil])
            }
            outcome.changed.insert(capture.note.notePath)
        }

        /// Writes a checkpoint and returns the body's new hash. A new title
        /// is prepared in the note, then follows into the day (`finish`).
        @discardableResult
        private func persist(_ capture: Capture, expected: String, body: String, from: String, to: String,
                             status: CaptureNote.Status, provider: AIProviderConfig? = nil, screenshot: String? = nil) throws -> String {
            let hash = PastedResources.hash(body)
            let retitled = from != to
            var keys: [String: FrontmatterValue?] = [
                "captureStatus": .string((retitled ? CaptureNote.Status.pending : status).rawValue),
                "captureMetadataStatus": .string("done"),
                "captureHash": .string(hash),
                "captureProvider": provider.map { .string($0.provider.rawValue) },
                "captureModel": provider.map { .string($0.model) },
                "captureDailyFromTitle": retitled ? .string(from) : nil,
                "captureFinalizeStatus": retitled ? .string(status.rawValue) : nil,
            ]
            if let screenshot { keys["captureScreenshot"] = FrontmatterValue.string(screenshot) }
            do {
                try vault.change(capture.note.notePath) { onDisk in
                    guard let snapshot = Snapshot(onDisk), snapshot.title == from, try untouched(snapshot, expected: expected, capture) else {
                        throw Stop.skipped
                    }
                    return Self.setting(CaptureNote.replacingBody(of: snapshot.source, with: body), keys)
                }
            } catch Stop.skipped {
                try markSkipped(capture)
                throw Stop.skipped
            }
            outcome.changed.insert(capture.note.notePath)
            if retitled { try finish(capture) }
            return hash
        }

        /// The day's half of a prepared retitle, then the status it was for.
        @discardableResult
        private func finish(_ capture: Capture) throws -> CaptureNote.Status {
            let snapshot = try current(capture)
            guard let from = snapshot.keys["captureDailyFromTitle"],
                  let status = snapshot.keys["captureFinalizeStatus"].flatMap(CaptureNote.Status.init(rawValue:)), status != .skipped else {
                try markSkipped(capture)
                throw Stop.skipped
            }
            let daily = try Vault.existingText(vault.url(for: capture.dailyPath)) ?? ""
            let next = CaptureNote.retitled(daily, base: capture.note.base, from: from, to: snapshot.title)
            if next != daily {
                _ = try vault.save(next, to: capture.dailyPath, base: daily)
                outcome.changed.insert(capture.dailyPath)
            }
            do {
                try vault.change(capture.note.notePath) { onDisk in
                    guard let now = Snapshot(onDisk), now.keys["captureDailyFromTitle"] == from,
                          now.keys["captureFinalizeStatus"] == status.rawValue, try untouched(now, expected: snapshot.hash, capture) else {
                        throw Stop.skipped
                    }
                    return Self.setting(now.source, ["captureStatus": .string(status.rawValue),
                                                     "captureDailyFromTitle": nil, "captureFinalizeStatus": nil])
                }
            } catch Stop.skipped {
                try markSkipped(capture)
                throw Stop.skipped
            }
            return status
        }

        /// `upsertFrontmatter`: each key set, a nil one removed; keys in a fixed order.
        private static func setting(_ text: String, _ keys: [String: FrontmatterValue?]) -> String {
            keys.sorted { $0.key < $1.key }.reduce(text) { NoteText.settingProperty($0, key: $1.key, value: $1.value) }
        }
    }
}
