import UIKit

/// The one selected block when it is a saved X post (`PostBlock`).
extension BlockSelector {
    /// Copy text, for the one selected post: what it says, not its Markdown card.
    func copyWords() {
        guard let view, let start = starts.first else { return }
        let text = view.textStorage.string as NSString
        guard let post = PostBlock.at(start, in: text) else { return }
        RichText.copy(PostBlock.plainText(of: post, in: text))
        Haptics.notify(.success)
    }

    /// Edit text, for the one selected post.
    func editWords() {
        guard let editor, let start = starts.first else { return }
        clear()
        editor.editWords(at: start)
    }

    /// A saved post's card as it is drawn.
    func postCard(_ post: PostBlock.Post) -> CGRect? {
        guard let view, post.range.location < view.textStorage.length,
              let card = view.textStorage.attribute(.koreCard, at: post.range.location, effectiveRange: nil) as? CardPart else { return nil }
        let rows = rect(of: post.item, in: view).insetBy(dx: 0, dy: Tokens.space2)
        let padding = view.textContainer.lineFragmentPadding
        return CGRect(x: view.textContainerInset.left + padding + card.inset, y: rows.minY,
                      width: view.textContainer.size.width - 2 * padding - card.inset, height: rows.height)
    }
}
