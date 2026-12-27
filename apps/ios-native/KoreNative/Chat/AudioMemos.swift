import Foundation
import Observation

// Audio memos, as Kore's actions/audio-memo.ts does them. The recording is
// the durable artifact: it lands in the attachment folder at once, with no
// network.
// A later pass turns each recording into a note with the same name (the
// transcript), then links it from its day's daily note under
// `## [[Audio memos]]`; that link is also the tombstone, so deleting the
// transcript note never brings it back. A pass that cannot finish (offline,
// bad key) leaves the memo pending for the next one.

/// Turns pending recordings into notes. One shared pass at a time.
@MainActor
@Observable
final class AudioMemos {
    static let shared = AudioMemos()

    enum Status: Equatable {
        case idle
        case transcribing(Int)
        /// Offline or no provider yet: the work waits. Said for a moment.
        case waiting(String)
        case failed(String)
    }

    private(set) var status = Status.idle
    @ObservationIgnored private var running = false
    /// A recording ended while a pass ran: one more pass takes it.
    @ObservationIgnored private var askedAgain = false

    /// Files a finished recording in the vault's attachment folder (`assets`,
    /// or the one Obsidian names) and returns its identity.
    static func capture(_ temporary: URL, in vault: Vault, at date: Date = Date()) throws -> AudioMemoIdentity {
        let memo = AudioMemoIdentity.make(at: date)
        let target = vault.url(for: memo.audioPath(in: vault.attachmentFolder))
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: temporary, to: target)
        Vault.wrote(target)
        return memo
    }

    /// Where recordings may be: the attachment folder, then the ones they went
    /// to before it changed (`assets`, and the old `audio-memos/`).
    private static func folders(_ vault: Vault) -> [String] {
        [vault.attachmentFolder, "assets", AudioMemoIdentity.legacyDirectory]
    }

    /// The recording's vault path, in whichever of those folders holds it.
    static func audioPath(_ memo: AudioMemoIdentity, vault: Vault) -> String {
        let paths = folders(vault).map(memo.audioPath(in:))
        return paths.first { Vault.present(vault.url(for: $0)) } ?? paths[0]
    }

    /// Where a new transcript note goes: where the vault keeps new notes.
    private static func notePath(_ memo: AudioMemoIdentity, vault: Vault) -> String {
        let folder = vault.newNoteFolder
        return folder.isEmpty ? "\(memo.base).md" : "\(folder)/\(memo.base).md"
    }

    /// Whether the transcript note is there, wherever it was filed (the
    /// new-note folder, or `notes/` and the top as before).
    private static func hasNote(_ memo: AudioMemoIdentity, vault: Vault) -> Bool {
        let candidates = [notePath(memo, vault: vault), "notes/\(memo.base).md", "\(memo.base).md"]
        return candidates.contains { FileManager.default.fileExists(atPath: vault.url(for: $0).path) }
    }

    /// The recordings with neither a transcript note nor a daily backlink, oldest first.
    static func pending(in vault: Vault) -> [AudioMemoIdentity] {
        let names = folders(vault).flatMap { folder in
            (try? FileManager.default.contentsOfDirectory(atPath: vault.url(for: folder).path)) ?? []
        }
        let layout = DailyLayout.load(root: vault.root)
        return Set(names).sorted().compactMap(AudioMemoIdentity.parse(fileName:)).filter { memo in
            if hasNote(memo, vault: vault) { return false }
            guard let day = memo.day else { return false }
            let daily = (try? vault.read(layout.path(for: day))) ?? ""
            return !AudioMemoText.hasBacklink(daily, memo: memo)
        }
    }

    /// Transcribes every pending recording. Never throws: a failure is the
    /// status. Why a memo waits is said once, after its recording (`asked`);
    /// the pass at every foreground waits without a word.
    func reconcile(vault: Vault, asked: Bool) async {
        guard !running else { askedAgain = askedAgain || asked; return }
        running = true
        await pass(vault, asked: asked)
        running = false
        guard askedAgain else { return }
        askedAgain = false
        await reconcile(vault: vault, asked: true)
    }

    private func pass(_ vault: Vault, asked: Bool) async {
        let memos = Self.pending(in: vault)
        guard !memos.isEmpty else { status = .idle; return }
        let store = AIStore.shared
        if !asked, store.configuredTranscriptionProviders.isEmpty, OnDeviceSpeech.isRefused { return }
        status = .transcribing(memos.count)
        var remaining = memos.count
        for memo in memos {
            if Task.isCancelled { status = .idle; return }
            do {
                let transcript = try await transcribe(memo, vault: vault, store: store)
                try await write(memo, transcript: transcript, vault: vault, store: store)
            } catch let failure as LLMWire.TranscriptionFailure {
                switch failure {
                case .rejected(let message):
                    // The provider refused these bytes: a note says so, and the
                    // memo stops being pending (retrying cannot help).
                    try? await write(memo, transcript: nil, failure: message, vault: vault, store: store)
                case .network(let message):
                    wait(message, asked: asked)
                    return
                case .auth(let message), .oversize(let message):
                    status = .failed(message)
                    return
                }
            } catch let error as OnDeviceSpeech.Unavailable {
                wait(error.message, asked: asked)
                return
            } catch {
                status = .failed(error.localizedDescription)
                return
            }
            remaining -= 1
            status = remaining > 0 ? .transcribing(remaining) : .idle
        }
        status = .idle
    }

    private func wait(_ why: String, asked: Bool) {
        status = asked ? .waiting(why) : .idle
        guard asked else { return }
        Task {
            try? await Task.sleep(for: .seconds(6))
            if status == .waiting(why) { status = .idle }
        }
    }

    // MARK: Transcribe

    private func transcribe(_ memo: AudioMemoIdentity, vault: Vault, store: AIStore) async throws -> String {
        let url = vault.url(for: Self.audioPath(memo, vault: vault))
        // A cloud provider with a key, else the iPhone's own recognizer.
        for provider in store.configuredTranscriptionProviders {
            guard let config = store.providers.first(where: { $0.provider == provider }), let key = store.apiKey(for: config), !key.isEmpty else { continue }
            let audio = try Data(contentsOf: url)
            return try await LLM.transcribe(provider: provider, key: key, model: store.transcriptionModel(provider), audio: audio, mime: memo.mime)
        }
        if let missing = store.configuredTranscriptionProviders.first {
            throw OnDeviceSpeech.Unavailable(message: "The API key for \(AICatalog.info(missing).label) is missing. Add it again in Settings, AI.")
        }
        return try await OnDeviceSpeech.transcribe(url, language: store.transcriptionLanguage)
    }

    // MARK: Write

    private func write(_ memo: AudioMemoIdentity, transcript: String?, failure: String? = nil, vault: Vault, store: AIStore) async throws {
        let notePath = Self.notePath(memo, vault: vault)
        // What the note holds before the model is asked: words that reach it meanwhile stay.
        let before = (try? vault.read(notePath)) ?? ""
        var title = memo.title
        var body: String
        if let failure {
            body = "Couldn’t transcribe this recording: \(failure)"
        } else if let transcript, transcript.isEmpty {
            body = "No speech detected."
        } else if let transcript {
            let enriched = await Self.enrich(transcript, fallbackTitle: memo.title, store: store)
            title = enriched.title
            body = enriched.body
        } else {
            body = ""
        }
        let target = try await ensureTarget(vault)
        // The transcript first: it carries the result, so a failure between
        // the two writes leaves an unlinked note, never a lost transcript.
        _ = try vault.save(AudioMemoText.note(memo, audioPath: Self.audioPath(memo, vault: vault), title: title, body: body), to: notePath, base: before)
        if let day = memo.day {
            let dailyPath = DailyLayout.load(root: vault.root).path(for: day)
            let source = (try? vault.read(dailyPath)) ?? ""
            let updated = AudioMemoText.addBacklink(to: source, memo: memo, title: title, targetTitle: target)
            if updated != source { _ = try vault.save(updated, to: dailyPath, base: source) }
            Self.announce(dailyPath)
        }
        Self.announce(notePath)
    }

    private static func announce(_ path: String) {
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
        noteChanged(path)
    }

    /// The `Audio memos` note the daily section links to: the existing one, else a new one.
    private func ensureTarget(_ vault: Vault) async throws -> String {
        let title = AudioMemoText.memosTitle
        let existing = await Task.detached { vault.resolve(name: title).flatMap(vault.summary(of:)) }.value
        if let existing { return existing.displayTitle }
        let path = try vault.createNote(named: title, in: vault.newNoteFolder)
        Self.announce(path)
        return title
    }

    /// Formatting and a title in one pass when the setting is on and a small
    /// model is available, else a title alone, else words from the transcript.
    static func enrich(_ transcript: String, fallbackTitle: String, store: AIStore) async -> (title: String, body: String) {
        let fallback = AudioMemoEnrichment.fallbackTitle(transcript, fallback: fallbackTitle)
        let config = AudioMemoEnrichment.pick(store.providers, defaultID: store.defaultProvider?.id)
        guard let config else { return (fallback, transcript) }
        if store.transcriptionFormat, transcript.count <= AudioMemoEnrichment.formatMaxChars {
            let reply = try? await withTimeout(60) {
                try await LLM.complete(config, system: AudioMemoEnrichment.formatSystemPrompt, prompt: AudioMemoEnrichment.formatPrompt(transcript))
            }
            if let reply, let formatted = AudioMemoEnrichment.parseFormatted(reply) {
                let body = formatted.body.trimmingCharacters(in: .whitespacesAndNewlines)
                if !body.isEmpty, AudioMemoEnrichment.retainsContent(transcript: transcript, formatted: body) {
                    return (AudioMemoEnrichment.normalizedTitle(formatted.title) ?? fallback, body)
                }
            }
            return (fallback, transcript)
        }
        let reply = try? await withTimeout(30) {
            try await LLM.complete(config, system: "You write short titles.", prompt: AudioMemoEnrichment.titlePrompt(transcript))
        }
        return (reply.flatMap(AudioMemoEnrichment.normalizedTitle) ?? fallback, transcript)
    }

    static func withTimeout<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask { try await Task.sleep(for: .seconds(seconds)); throw CancellationError() }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }
}
