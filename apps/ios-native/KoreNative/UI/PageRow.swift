import UIKit

/// A page inside the note, on its title's line: the page icon in the bullet's
/// column, the title in the column of the words, and what a closed page says
/// under it, all on one card. Open where it is the card goes and its lines
/// follow the title, which stays where it was. The title is the line's own
/// text; `MarkerFragment` draws the rest around it.
final class PageRow: NSObject {
    /// Its lines are put away, or it has none.
    let closed: Bool
    /// The caret is in the title.
    private let isEditing: Bool
    /// The title as plain words, nil without any.
    private let title: String?
    private let preview: NSAttributedString?
    private let previewHeight: CGFloat
    /// Where the item starts, and its words, in the text column.
    private let start: CGFloat, words: CGFloat

    /// The card reaches this far past the text on both sides, so its icon and
    /// its title stand in the columns of the list around it.
    private static let bleed = Tokens.space2
    /// (Between two of the tokens, as the card was drawn.)
    private static let pad: CGFloat = 10
    private static let icon: CGFloat = 20
    /// The room beside the title for the arrow, which never stands alone on a line.
    static let arrowRoom = Tokens.space2 + MarkerFragment.arrow

    static var titleFont: UIFont { Tokens.prose(Tokens.bodySize - 1, .semibold) }
    static var titleHeight: CGFloat { (Tokens.leadingRelaxed * titleFont.pointSize).rounded() }
    private static var previewLine: CGFloat { (20 * Tokens.bodySize / 17).rounded() }

    /// `line`: the page's own, as written. `preview`: what it says, asked for
    /// only when that is put away.
    init(_ line: String, preview says: @autoclosure () -> String, closed: Bool, isEditing: Bool, start: CGFloat, words: CGFloat, width: CGFloat) {
        let name = EmbedSyntax.pageTitle(line)
        title = name.isEmpty ? nil : name
        self.closed = closed
        self.isEditing = isEditing
        self.start = start
        self.words = words
        let says = closed ? says() : ""
        guard !says.isEmpty else { (preview, previewHeight) = (nil, 0); return }
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = Self.previewLine
        style.maximumLineHeight = Self.previewLine
        let text = NSAttributedString(string: says, attributes: [
            .font: Tokens.inter(Tokens.bodySize - 3), .foregroundColor: Tokens.textSecondary, .paragraphStyle: style,
        ])
        preview = text
        previewHeight = min(EmbedBlock.measure(text, width - words), 2 * Self.previewLine)
    }

    /// The title line's own room: the card's margins and padding, and what is
    /// drawn under the title.
    func space(_ style: NSMutableParagraphStyle) {
        style.minimumLineHeight = Self.titleHeight
        style.lineHeightMultiple = Self.titleHeight / Self.titleFont.lineHeight
        style.tailIndent = -Self.arrowRoom
        style.paragraphSpacingBefore = Tokens.space1 + Self.pad
        style.paragraphSpacing = closed ? under + Self.foot : Tokens.space3
    }

    /// From the last line of a page to what follows it, open or closed.
    static var foot: CGFloat { pad + Tokens.space1 + (0.4 * Tokens.bodySize).rounded() }

    private var under: CGFloat { preview == nil ? 0 : 2 + previewHeight }

    /// The card, or the open title's row, around the title's lines (`top` to
    /// `bottom`), in a text column that starts at `left`.
    func frame(top: CGFloat, bottom: CGFloat, left: CGFloat, width: CGFloat) -> CGRect {
        CGRect(x: left + start - Self.bleed, y: top - Self.pad,
               width: width - start + 2 * Self.bleed, height: bottom - top + (closed ? under : 0) + 2 * Self.pad)
    }

    /// Under the title's own words. `middle`: of the letters on its first line.
    func draw(in frame: CGRect, middle: CGFloat, traits: UITraitCollection) {
        if closed {
            Tokens.surfaceHover.resolvedColor(with: traits).setFill()
            UIBezierPath(roundedRect: frame, cornerRadius: Tokens.radiusXl).fill()
        }
        let left = frame.minX + Self.bleed
        UIImage.kore("Note", size: Self.icon)?.withTintColor(Tokens.text.resolvedColor(with: traits), renderingMode: .alwaysOriginal)
            .draw(in: CGRect(x: left, y: middle - Self.icon / 2, width: Self.icon, height: Self.icon))
        let column = left + words - start
        if let unnamed {
            let size = unnamed.size()
            unnamed.draw(at: CGPoint(x: column, y: middle - size.height / 2))
        }
        preview?.draw(with: CGRect(x: column, y: frame.maxY - Self.pad - previewHeight, width: frame.maxX - Self.bleed - column, height: previewHeight),
                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
    }

    /// What stands for a title with no words, until one is written.
    private var unnamed: NSAttributedString? {
        title != nil || isEditing ? nil : NSAttributedString(string: PageBlocks.untitled, attributes: [.font: Self.titleFont, .foregroundColor: Tokens.textMuted])
    }

    /// How far the drawn name reaches past the line's own words.
    var unnamedWidth: CGFloat { unnamed.map { ceil($0.size().width) } ?? 0 }
}

extension PageRow: DrawnCard {
    var tap: EmbedBlock.Tap? { .page }
    /// Nothing while its title is written: the words speak for themselves.
    var spoken: (label: String, value: String)? { isEditing ? nil : (title ?? PageBlocks.untitled, preview?.string ?? "") }
}
