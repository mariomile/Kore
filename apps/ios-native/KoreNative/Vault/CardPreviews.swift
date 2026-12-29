import CoreGraphics
import Foundation

/// A note's card, read and ready to draw: its words, and its picture with the
/// height it will take.
struct NoteLook: Hashable, Sendable {
    struct Picture: Hashable, Sendable {
        let file: CardFile
        let ratio: CGFloat

        /// The shape it is shown in: from 4:5 to 2:1.
        var shown: CGFloat { min(max(ratio, 0.8), 2) }
    }

    let preview: CardPreview
    let picture: Picture?
    /// The faces of the X posts in it, by the name the note gives them.
    let avatars: [String: CardFile]
    /// False while its picture is not found or still in the cloud: the note
    /// is read again when its card next shows.
    let isSettled: Bool
}

/// Note cards read once per version of a note, off the main thread.
final class CardPreviews: @unchecked Sendable {
    static let shared = CardPreviews()
    private let cache = NSCache<NSString, Box>()

    private final class Box { let look: NoteLook; init(_ look: NoteLook) { self.look = look } }

    private func key(_ note: NoteSummary, _ vault: Vault) -> NSString {
        "\(note.modified.timeIntervalSinceReferenceDate):\(vault.url(for: note.path).path)" as NSString
    }

    /// The note's card when it was read before, without touching the disk.
    func known(_ note: NoteSummary, in vault: Vault) -> NoteLook? { cache.object(forKey: key(note, vault))?.look }

    @discardableResult
    func read(_ note: NoteSummary, in vault: Vault) -> NoteLook {
        if let look = known(note, in: vault), look.isSettled { return look }
        let preview = CardPreview.make((try? vault.read(note.path)) ?? "")
        let file = { (source: String) in vault.attachmentURL(source).flatMap(CardFile.init(at:)) }
        var picture: NoteLook.Picture?
        // A picture on the web is never fetched for a card.
        var isSettled = preview.picture?.contains("://") ?? true
        if let found = preview.picture.flatMap(file) {
            let look = CardLooks.shared.read(found)
            if case .picture(let ratio) = look { picture = NoteLook.Picture(file: found, ratio: ratio) }
            isSettled = look.isSettled
        }
        var avatars: [String: CardFile] = [:]
        for case .post(_, _, _, let avatar?, _) in preview.blocks { avatars[avatar] = file(avatar) }
        let look = NoteLook(preview: preview, picture: picture, avatars: avatars, isSettled: isSettled)
        cache.setObject(Box(look), forKey: key(note, vault))
        return look
    }
}
