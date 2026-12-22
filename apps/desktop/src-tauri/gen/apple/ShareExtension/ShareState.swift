import Combine
import Foundation
import UniformTypeIdentifiers

/// What one share-sheet invocation extracted, ready to spool.
enum SharedCapture {
    /// A web page or URL — from Safari's JS preprocessor (rich: title,
    /// selection, meta description) or a bare URL item (title best-effort
    /// from a plain-text sibling, the way Chrome shares).
    case link(url: String, title: String, selection: String?, metaDescription: String?)
    /// Non-URL text: becomes a bullet on today's daily note.
    case text(String)
    /// Photos and PDFs: copied into the vault and embedded where the user picks.
    case files([SharedFile])
}

/// A page pushed over the sheet: the note search, the folder page, or one
/// level of the folder tree. Kept as a path so Done returns to the sheet
/// from any depth in one tap.
enum ShareRoute: Hashable {
    case notes
    case folders
    case folder(String)
}

enum ShareStatus: Equatable {
    /// Reading the shared item (a blink: no network is involved).
    case loading
    /// Waiting on the user's choices; Save is one tap away.
    case ready
    case saved
    case failed(ShareFailure)
}

/// Why a share could not be saved, for the one line under "Couldn't save".
enum ShareFailure: Equatable {
    /// Nothing usable was shared, or the inbox could not be written.
    case generic
    /// A shared file is over `CaptureInbox.maxFileBytes`.
    case fileTooLarge
}

/// The share sheet's one flow: extract the shared item, let the user pick
/// how and where (pre-filled from the last share, so a repeat is one tap),
/// spool an envelope into the App Group inbox, report. Entirely offline:
/// saving never waits on the network, which is the point of the envelope
/// model (the main app relays, drains, and enriches later; see
/// `docs/porting/upstream-mobile/share-extension.md`).
final class ShareState: ObservableObject {
    @Published var status = ShareStatus.loading
    @Published private(set) var capture: SharedCapture?
    @Published var look = ShareLook.card
    @Published var destination = ShareDestination.daily
    @Published var thought = ""
    /// The pages pushed over the sheet, deepest last.
    @Published var route: [ShareRoute] = []
    /// How many shared files are left out over `CaptureInbox.maxFiles`.
    @Published private(set) var filesLeftOut = 0

    var extensionContext: NSExtensionContext?

    /// Kore Native's pace: the form is drawn before the share is read, and
    /// Save confirms on its own button as the sheet leaves.
    var quick = false
    /// How the shared item is read, on any queue.
    var reader: (NSExtensionContext, @escaping (SharedCapture?, Int) -> Void) -> Void = ShareState.extract
    /// `capture` only has the share's shape so far: what it holds is still being read.
    @Published private(set) var reading = false
    /// Save was tapped while reading: it goes as soon as the share is here.
    @Published private(set) var saveWaits = false

    /// The note list the app last published, read once per share.
    private(set) lazy var targets = ShareTargets.load()
    private let preferences = SharePreferences()

    /// Single-flight guards: SwiftUI can fire `onAppear` more than once, and a
    /// second save would mint a fresh envelope id, a duplicate capture.
    private var started = false
    private var saving = false
    /// The sheet was closed: what is still being read is not wanted.
    private var closed = false

    /// How long the "Saved" confirmation stays up before the sheet dismisses
    /// itself: long enough to read, short enough to keep the flow two-tap.
    private var dismissDelay: TimeInterval { quick ? 0.2 : 0.7 }

    /// When the whole content comes, as the preview says it.
    var contentArrives: String { quick ? "in the background" : "when Kore opens" }

    /// What the shared link is (nil for plain text).
    var kind: ShareContentKind? {
        guard case let .link(url, _, _, _) = capture else {
            return nil
        }
        return ShareContentKind.of(url: url)
    }

    /// The shared files (empty for a link or text).
    var files: [SharedFile] {
        guard case let .files(files) = capture else {
            return []
        }
        return files
    }

    /// Whether the user picks where this share goes: links and files do,
    /// plain text always lands on today's daily.
    var hasDestination: Bool {
        kind != nil || !files.isEmpty
    }

    /// Whether an X post can be a note of the X type here, the place it
    /// starts on: only where the app writes that note (Kore Native).
    var offersXType: Bool {
        kind == .post && CaptureInbox.writesXType
    }

    /// Whether it goes to the X type now.
    var isXType: Bool {
        if case .x = destination { return true }
        return false
    }

    /// The bookmark folders offered as Raccolta, the one typed now included.
    var collections: [String] {
        let known = targets.xCollections ?? []
        guard case let .x(collection) = destination, !collection.isEmpty, !known.contains(collection) else { return known }
        return [collection] + known
    }

    /// File the post in `collection`, or in none when it is the one chosen.
    func toggle(collection: String) {
        guard case let .x(current) = destination else { return }
        destination = .x(collection: current == collection ? "" : collection)
    }

    /// Whether today's daily files it under its Links section: every link
    /// does, posts included; a photo or a PDF goes in the day's own notes
    /// (`DailySpot` in core's `placed-capture.ts`).
    var landsUnderLinks: Bool {
        kind != nil
    }

    /// What was shared, as the sheet's small print names it
    /// ("The post goes at the end of the note.").
    var noun: String {
        let files = self.files
        if !files.isEmpty {
            let many = files.count > 1
            if files.allSatisfy(\.isImage) { return many ? "photos" : "photo" }
            if files.allSatisfy(\.isPDF) { return many ? "PDFs" : "PDF" }
            return "files"
        }
        switch kind {
        case .post: return "post"
        case .video: return "video"
        default: return "link"
        }
    }

    /// The looks offered now. A page or a video saved as a note of its own
    /// always keeps its whole text there, so the Text look is not offered.
    var looks: [ShareLook] {
        // The X type's note always holds the post's card.
        guard let kind, !isXType else {
            return []
        }
        if case .new = destination, kind != .post {
            return kind.looks.filter { $0 != .text }
        }
        return kind.looks
    }

    /// The look shown chosen and saved: a remembered Text look reads as the
    /// card in a note of its own, where the text comes anyway.
    var shownLook: ShareLook {
        // The X type's note holds the post's card: the preview shows that card.
        if isXType { return .text }
        return looks.contains(look) ? look : .card
    }

    /// What a note of its own keeps beyond the link, for the Where row.
    var newNoteKeeps: String {
        switch kind {
        case .video: return "New note \u{00B7} transcript saved"
        case .page: return "New note \u{00B7} full text saved"
        case .post: return "New note \u{00B7} post saved"
        case nil: return "New note"
        }
    }

    /// The folder page's top group: the folder chosen now, then the ones new
    /// notes went in last. The chosen one leads even when the vault holds no
    /// note there yet, so the page always shows where the note will go.
    var recentFolders: [String] {
        let recent = preferences.recentFolders(targets: targets)
        guard case let .new(_, folder) = destination else {
            return recent
        }
        return Array(([folder] + recent.filter { $0 != folder }).prefix(SharePreferences.recentFolderLimit))
    }

    /// Choose the folder a new note goes in, keeping its title.
    func choose(folder: String) {
        let title: String
        if case let .new(current, _) = destination {
            title = current
        } else {
            title = pageTitle
        }
        destination = .new(title: title, folder: folder)
    }

    /// The page's title, or the first file's name: the default name of a new note.
    var pageTitle: String {
        switch capture {
        case let .link(url, title, _, _):
            var trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            // YouTube's page title ends with the site's name; the note is the video's.
            if ShareContentKind.of(url: url) == .video, trimmed.hasSuffix(" - YouTube") {
                trimmed = String(trimmed.dropLast(" - YouTube".count))
            }
            return trimmed.isEmpty ? (URL(string: url)?.host ?? url) : trimmed
        case let .files(files):
            return files.first?.title ?? ""
        default:
            return ""
        }
    }

    func load() {
        guard !started else {
            return
        }
        started = true
        guard let context = extensionContext else {
            return update(.failed(.generic))
        }
        if quick, let shape = Self.shape(of: context) {
            reading = true
            show(shape.capture, leftOut: shape.leftOut)
        }
        let offered = destination, offeredTitle = pageTitle
        reader(context) { [weak self] capture, leftOut in
            DispatchQueue.main.async {
                guard let self else {
                    return
                }
                // Cancelled meanwhile: nothing is saved, and no copy stays.
                guard !self.closed else {
                    if case let .files(files) = capture {
                        SharedFiles.discard(files)
                    }
                    return
                }
                guard let capture else {
                    self.reading = false
                    return self.update(.failed(.generic))
                }
                let picked = self.destination
                self.show(capture, leftOut: leftOut)
                // A place picked meanwhile stays, as does the one Save named
                // when it was tapped; a new note takes the real title.
                if self.hasDestination, self.saveWaits || picked != offered {
                    self.destination = picked
                    if case let .new(title, folder) = picked, title == offeredTitle {
                        self.destination = .new(title: self.pageTitle, folder: folder)
                    }
                }
                self.reading = false
                if self.saveWaits {
                    self.save()
                }
            }
        }
    }

    /// Fill the form from `capture`, with the choices the last share left.
    private func show(_ capture: SharedCapture, leftOut: Int) {
        self.capture = capture
        filesLeftOut = leftOut
        if let kind {
            look = preferences.look(for: kind)
        }
        if offersXType {
            destination = .x(collection: "")
        } else {
            destination = hasDestination
                ? preferences.destination(pageTitle: pageTitle, targets: targets) : .daily
        }
        status = .ready
    }

    /// Pick a new note in the remembered folder, named after the page.
    func chooseNewNote() {
        destination = .new(title: pageTitle, folder: preferences.folder(targets: targets))
    }

    func save() {
        guard status == .ready, !saving, let capture else {
            return
        }
        guard !reading else {
            saveWaits = true
            return
        }
        saving = true
        let note = thought.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            switch capture {
            case let .link(url, title, selection, metaDescription):
                try CaptureInbox.spoolLink(
                    url: url,
                    title: title,
                    selection: selection,
                    metaDescription: metaDescription,
                    note: note.isEmpty ? nil : note,
                    look: shownLook,
                    destination: destination
                )
                if let kind {
                    preferences.remember(look: look, for: kind)
                }
                preferences.remember(destination: destination)
            case let .text(text):
                let line = note.isEmpty ? text : "\(text) · \(note)"
                guard try CaptureInbox.spoolText(line, source: "ios-share") else {
                    return update(.failed(.generic)) // nothing printable to save
                }
            case let .files(files):
                try CaptureInbox.spoolFiles(
                    files, note: note.isEmpty ? nil : note, destination: destination)
                preferences.remember(destination: destination)
            }
            update(.saved)
            DispatchQueue.main.asyncAfter(deadline: .now() + dismissDelay) { [weak self] in
                self?.dismiss()
            }
        } catch CaptureInboxError.fileTooLarge {
            saving = false
            update(.failed(.fileTooLarge))
        } catch {
            saving = false
            update(.failed(.generic))
        }
    }

    func dismiss() {
        closed = true
        if !reading {
            SharedFiles.discard(files)
        }
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }

    private func update(_ status: ShareStatus) {
        if Thread.isMainThread {
            self.status = status
        } else {
            DispatchQueue.main.async {
                self.status = status
            }
        }
    }

    // MARK: - extraction

    /// What the attachments' types alone tell, before any is read: a page or a
    /// link, or how many photos and PDFs. Nil for text, which can be either
    /// words or a link.
    private static func shape(of context: NSExtensionContext) -> (capture: SharedCapture, leftOut: Int)? {
        let items = context.inputItems.compactMap { $0 as? NSExtensionItem }
        let attachments = items.flatMap { $0.attachments ?? [] }
        let isPage = first(of: attachments, conformingTo: UTType.propertyList.identifier) != nil
        if !isPage, let providers = fileProviders(in: attachments) {
            let files = providers.kept.enumerated().compactMap { SharedFiles.expected(from: $1, index: $0) }
            return files.isEmpty ? nil : (.files(files), providers.leftOut)
        }
        let isLink = attachments.contains {
            SharedFiles.isWebUrl($0) && !$0.hasItemConformingToTypeIdentifier(UTType.text.identifier)
        }
        guard isPage || isLink else {
            return nil
        }
        // Safari gives the page's title along with the item.
        let title = items.lazy.compactMap { $0.attributedContentText?.string }.first ?? ""
        return (.link(url: "https://", title: title.isEmpty ? "Shared link" : title, selection: nil, metaDescription: nil), 0)
    }

    /// The photos and PDFs to save, unless the share is really a web link that
    /// carries a preview image (a link is what the user meant then).
    private static func fileProviders(in attachments: [NSItemProvider]) -> (kept: [NSItemProvider], leftOut: Int)? {
        let providers = attachments.filter(SharedFiles.isSharedFile)
        guard !providers.isEmpty, !attachments.contains(where: SharedFiles.isWebUrl) else {
            return nil
        }
        let kept = Array(providers.prefix(CaptureInbox.maxFiles))
        return (kept, providers.count - kept.count)
    }

    /// Pull the shared content out of the extension context. Provider load
    /// callbacks arrive on arbitrary queues; `completion` may too.
    /// `completion` also gets how many shared files were left out over
    /// `CaptureInbox.maxFiles` (zero for anything but files).
    static func extract(
        from context: NSExtensionContext,
        completion: @escaping (SharedCapture?, Int) -> Void
    ) {
        let attachments = context.inputItems
            .compactMap { $0 as? NSExtensionItem }
            .flatMap { $0.attachments ?? [] }
        guard !attachments.isEmpty else {
            return completion(nil, 0)
        }

        // Safari web pages: the JS preprocessor's property-list results carry
        // the richest capture (title, selection, meta description).
        if let provider = first(of: attachments, conformingTo: UTType.propertyList.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.propertyList.identifier, options: nil) {
                item, _ in
                if let capture = pageCapture(from: item) {
                    completion(capture, 0)
                } else {
                    // Malformed preprocessing results must not fail a share
                    // that also carries a plain URL or text attachment.
                    extractPlain(from: attachments) { completion($0, 0) }
                }
            }
            return
        }

        if let providers = fileProviders(in: attachments) {
            return SharedFiles.extract(from: providers.kept) { files in
                completion(files.isEmpty ? nil : .files(files), providers.leftOut)
            }
        }
        extractPlain(from: attachments) { completion($0, 0) }
    }

    /// The non-Safari extraction paths: a URL attachment (title best-effort
    /// from a plain-text sibling), else plain text.
    ///
    /// Not `private`: `ShareIngressTests` (see `gen/apple/ShareExtensionTests`)
    /// calls this directly to pin extraction behavior without needing a real
    /// `NSExtensionContext`, which has no accessible test initializer.
    static func extractPlain(
        from attachments: [NSItemProvider],
        completion: @escaping (SharedCapture?) -> Void
    ) {
        // A URL item; Chrome and friends share the page title as a separate
        // plain-text attachment (why the activation rule needs dictionary
        // version 2), so read it best-effort.
        if let provider = first(of: attachments, conformingTo: UTType.url.identifier) {
            let titleProvider = attachments.first {
                $0 !== provider && $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
            }
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                guard let url = sharedUrlString(item) else {
                    return completion(nil)
                }
                guard CaptureInbox.isHttpUrl(url) else {
                    // Not a web page (mailto:, an app URL): keep it as text
                    // rather than dropping the share.
                    return completion(.text(url))
                }
                guard let titleProvider else {
                    return completion(.link(url: url, title: "", selection: nil, metaDescription: nil))
                }
                titleProvider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) {
                    titleItem, _ in
                    let title = titleItem as? String ?? ""
                    completion(.link(url: url, title: title, selection: nil, metaDescription: nil))
                }
            }
            return
        }

        // Plain text: a pasted URL saves as a link, anything else as a bullet.
        if let provider = first(of: attachments, conformingTo: UTType.plainText.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) {
                item, _ in
                guard let text = item as? String else {
                    return completion(nil)
                }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if CaptureInbox.isHttpUrl(trimmed), !trimmed.contains(" "),
                    URL(string: trimmed) != nil
                {
                    completion(.link(url: trimmed, title: "", selection: nil, metaDescription: nil))
                } else {
                    completion(.text(text))
                }
            }
            return
        }

        completion(nil)
    }

    private static func first(
        of attachments: [NSItemProvider],
        conformingTo identifier: String
    ) -> NSItemProvider? {
        attachments.first { $0.hasItemConformingToTypeIdentifier(identifier) }
    }

    private static func sharedUrlString(_ item: NSSecureCoding?) -> String? {
        if let url = item as? URL {
            return url.absoluteString
        }
        if let url = item as? NSURL {
            return url.absoluteString
        }
        return nil
    }

    /// Decode the JS preprocessor's results. `nil` for a malformed dictionary
    /// (or a page the preprocessor couldn't run on) — the caller then falls
    /// back to the plain URL/text attachments instead of failing the share.
    ///
    /// Not `private`: `ShareIngressTests` (see `gen/apple/ShareExtensionTests`)
    /// calls this directly to pin extraction behavior without needing a real
    /// `NSExtensionContext`, which has no accessible test initializer.
    static func pageCapture(from item: NSSecureCoding?) -> SharedCapture? {
        guard
            let dict = item as? NSDictionary,
            let results = dict[NSExtensionJavaScriptPreprocessingResultsKey] as? NSDictionary,
            let url = results["url"] as? String,
            CaptureInbox.isHttpUrl(url)
        else {
            return nil
        }
        return .link(
            url: url,
            title: results["title"] as? String ?? "",
            selection: results["selection"] as? String,
            metaDescription: results["description"] as? String
        )
    }
}
