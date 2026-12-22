import CoreGraphics
import Foundation

/// A note's card, read and ready to draw: its words, and its picture with the
/// height it will take.
struct NoteLook: Sendable {
    struct Picture: Hashable, Sendable {
        let file: CardFile
        let ratio: CGFloat
    }

    let preview: CardPreview
    let picture: Picture?
    /// The faces of the X posts in it, by the name the note gives them.
    let avatars: [String: CardFile]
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
        if let look = known(note, in: vault) { return look }
        let preview = CardPreview.make((try? vault.read(note.path)) ?? "")
        let file = { (source: String) in vault.attachmentURL(source).flatMap(CardFile.init(at:)) }
        let found = preview.picture.flatMap(file)
        var picture: NoteLook.Picture?
        if let found, case .picture(let ratio) = CardLooks.shared.read(found) {
            picture = NoteLook.Picture(file: found, ratio: ratio)
        }
        var avatars: [String: CardFile] = [:]
        for case .post(_, _, _, let avatar?, _) in preview.blocks { avatars[avatar] = file(avatar) }
        let look = NoteLook(preview: preview, picture: picture, avatars: avatars)
        // A picture the vault's file names were not read for yet is asked again.
        if found != nil || preview.picture == nil { cache.setObject(Box(look), forKey: key(note, vault)) }
        return look
    }

    /// Reads many cards at once, so the ones about to show know their height.
    func read(_ notes: some RandomAccessCollection<NoteSummary>, in vault: Vault) {
        let notes = Array(notes)
        DispatchQueue.concurrentPerform(iterations: notes.count) { read(notes[$0], in: vault) }
    }
}
