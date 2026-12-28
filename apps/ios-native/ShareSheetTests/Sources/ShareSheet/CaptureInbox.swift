import Foundation

/// Stands in for KoreShare's CaptureInbox, which needs the whole vault: the
/// same calls, which keep the link they were given and save nothing.
enum CaptureInboxError: Error { case fileTooLarge }

enum CaptureInbox {
    static let groupId = "group.app.kore.tests"
    static let maxFiles = 10
    static let maxFileBytes = 100 * 1024 * 1024
    static let writesXType = true

    struct Link: Equatable {
        let url: String, title: String, note: String?, look: ShareLook, destination: ShareDestination
    }
    static var links: [Link] = []

    static func isHttpUrl(_ candidate: String) -> Bool {
        candidate.hasPrefix("https://") || candidate.hasPrefix("http://")
    }

    static func spoolLink(
        url: String, title: String, selection: String?, metaDescription: String?,
        note: String?, look: ShareLook, destination: ShareDestination
    ) throws {
        links.append(Link(url: url, title: title, note: note, look: look, destination: destination))
    }
    static func spoolFiles(_ files: [SharedFile], note: String?, destination: ShareDestination) throws {}
    static func spoolText(_ text: String, source: String) throws -> Bool {
        text.contains(where: { !$0.isWhitespace })
    }
}
