import Foundation

/// One spool file of the capture inbox (`.kore/inbox/<id>.json`), read as
/// Tauri's `inboxEnvelopeSchema` reads it (packages/core/src/actions/
/// capture-envelope.ts, the one contract every producer writes): a page the
/// Chrome extension or a browser's Clip saved, or a line a `kore://append`
/// link or the quick-entry window wrote. Anything else is invalid and goes
/// to quarantine, never lost.
enum CaptureEnvelope: Equatable, Sendable {
    case link(Link)
    case text(Text)
    /// A shape only the iPhone writes (a share sheet's placed link, shared
    /// files): valid, so never quarantined, and left for the app that writes it.
    case elsewhere

    struct Link: Equatable, Sendable {
        let id: String
        let url: String
        let title: String
        let selection: String?
        let contentText: String?
        let metaDescription: String?
        let note: String?
        let screenshotRef: String?
        /// As written: the capture note's `capturedAt`.
        let capturedAtText: String
        let capturedAt: Date
        let source: String
    }

    struct Text: Equatable, Sendable {
        let id: String
        let kind: NoteBlocks.ItemKind
        let text: String
        let capturedAt: Date
    }

    static let maxTextLength = 10_000
    private static let linkSources: Set = ["extension", "ios-share", "in-app-browser"]
    private static let textSources: Set = ["deep-link", "ios-share", "ios-intent", "global-shortcut"]
    private static let looks: Set = ["link", "card", "compact", "large", "embed", "text"]

    /// The envelope in `data`, or nil when it is not one this format allows.
    static func parse(_ data: Data) -> CaptureEnvelope? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let version = json["version"] as? NSNumber, version == 1, CFGetTypeID(version) != CFBooleanGetTypeID(),
              let id = json["id"] as? String, isGUID(id),
              let stamp = json["capturedAt"] as? String, let capturedAt = date(stamp) else { return nil }
        // The `kind` shapes first, as the union reads them.
        if let kind = json["kind"] as? String {
            if let text = text(json, id: id, kind: kind, capturedAt: capturedAt) { return .text(text) }
            if kind == "file", json["source"] as? String == "ios-share", let files = json["files"] as? [Any], !files.isEmpty { return .elsewhere }
        }
        guard let url = json["url"] as? String, isWebAddress(url), let title = json["title"] as? String,
              let source = json["source"] as? String, linkSources.contains(source) else { return nil }
        var optional: [String: String] = [:]
        for key in ["selection", "contentText", "metaDescription", "note", "screenshotRef"] {
            guard let value = json[key] else { continue }
            guard let string = value as? String else { return nil }
            optional[key] = string
        }
        // A name that leaves the inbox would stop every pass at this spool.
        if let shot = optional["screenshotRef"], !CaptureInbox.isSpoolName(shot) { return nil }
        if let look = json["look"] {
            guard let look = look as? String, looks.contains(look) else { return nil }
            return .elsewhere
        }
        return .link(Link(id: id, url: url, title: title, selection: optional["selection"], contentText: optional["contentText"],
                          metaDescription: optional["metaDescription"], note: optional["note"], screenshotRef: optional["screenshotRef"],
                          capturedAtText: stamp, capturedAt: capturedAt, source: source))
    }

    private static func text(_ json: [String: Any], id: String, kind: String, capturedAt: Date) -> Text? {
        let kinds: [String: NoteBlocks.ItemKind] = ["append": .bullet, "checkbox": .checkbox, "task": .task]
        guard let itemKind = kinds[kind], let source = json["source"] as? String, textSources.contains(source),
              let raw = json["text"] as? String else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf16.count <= maxTextLength, !text.contains(where: \.isNewline) else { return nil }
        return Text(id: id, kind: itemKind, text: text, capturedAt: capturedAt)
    }

    /// Any 8-4-4-4-12 hex string (`z.guid()`, the host's `is_uuid`).
    static func isGUID(_ id: String) -> Bool {
        id.wholeMatch(of: /[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/) != nil
    }

    /// Only web pages: `chrome://`, `file://` and the like never spool.
    private static func isWebAddress(_ text: String) -> Bool {
        guard text.hasPrefix("https://") || text.hasPrefix("http://"), let url = URL(string: text) else { return false }
        return url.host()?.isEmpty == false
    }

    /// ISO-8601 with an offset or `Z`, with or without fractions of a second.
    static func date(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withFraction.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}
