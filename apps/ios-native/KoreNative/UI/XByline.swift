import UIKit

/// An X post's byline: the round face, the name in ink over the @handle and
/// the day, and X's logo on the right, the button that opens the post there.
/// Read from the line Kore writes:
/// `- ![|40](assets/x-avatar-me.jpg) **Name** [@me](…) [8 Dec 2026](…) [[X posts]]`.
final class XByline: NSObject {
    let avatar: String?
    let name: String
    let handle: String
    /// Nil too for a post saved without one.
    let date: String?
    /// The post's words are open: Done stands where the logo is.
    var isEditing = false

    static let height: CGFloat = 48
    private static let face: CGFloat = 40
    private static let button: CGFloat = 32
    private static let mark: CGFloat = 14

    init?(_ line: String) {
        guard let parts = EditorSyntax.xBylineParts(line) else { return nil }
        avatar = parts.avatar
        name = parts.name
        handle = parts.handle
        date = parts.date
    }

    /// The logo's button in a byline drawn in `rect`; nil while Done has its place.
    func logoButton(in rect: CGRect) -> CGRect? {
        isEditing ? nil : CGRect(x: rect.maxX - Self.button, y: rect.midY - Self.button / 2, width: Self.button, height: Self.button)
    }

    /// `showsLogo`: false in a preview, which takes no touches.
    func draw(in rect: CGRect, showsLogo: Bool, images: EditorImages?, traits: UITraitCollection) {
        let ink = { (c: UIColor) in c.resolvedColor(with: traits) }
        // The face, or the author's initials until (or unless) its picture is on disk.
        let face = CGRect(x: rect.minX, y: rect.midY - Self.face / 2, width: Self.face, height: Self.face)
        let disc = UIBezierPath(ovalIn: face)
        if let avatar, images?.size(avatar) != nil, let image = images?.image(avatar, filling: CGSize(width: Self.face, height: Self.face)) {
            UIGraphicsGetCurrentContext()?.saveGState()
            disc.addClip()
            let scale = max(face.width / image.size.width, face.height / image.size.height)
            let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: CGRect(x: face.midX - drawn.width / 2, y: face.midY - drawn.height / 2, width: drawn.width, height: drawn.height))
            UIGraphicsGetCurrentContext()?.restoreGState()
        } else {
            Initials.drawDisc(Initials.of(name.isEmpty ? String(handle.dropFirst()) : name), in: face, traits: traits)
        }
        let x = face.maxX + Tokens.space3

        var right = rect.maxX
        if isEditing {
            right -= PostWords.doneWidth + Tokens.space2
        } else if showsLogo, let button = logoButton(in: rect) {
            ink(Tokens.surfaceActive).setFill()
            UIBezierPath(ovalIn: button).fill()
            UIImage.kore("BrandX", size: Self.mark)?.withTintColor(ink(Tokens.text), renderingMode: .alwaysOriginal)
                .draw(in: button.insetBy(dx: (Self.button - Self.mark) / 2, dy: (Self.button - Self.mark) / 2))
            right = button.minX - Tokens.space2
        }

        // The name over the handle and the day. A long handle is cut, the day never.
        let truncating = NSMutableParagraphStyle()
        truncating.lineBreakMode = .byTruncatingTail
        let nameFont = Tokens.inter(Tokens.bodySize - 1, .semibold)
        let handleFont = Tokens.inter(13)
        let width = max(0, right - x)
        let top = rect.midY - (nameFont.lineHeight + handleFont.lineHeight) / 2
        NSAttributedString(string: name, attributes: [.font: nameFont, .foregroundColor: ink(Tokens.text), .paragraphStyle: truncating])
            .draw(with: CGRect(x: x, y: top, width: width, height: nameFont.lineHeight), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        let small: [NSAttributedString.Key: Any] = [.font: handleFont, .foregroundColor: ink(Tokens.textSecondary)]
        let day = date.map { NSAttributedString(string: " · \($0)", attributes: small) }
        let dayWidth = (day?.size().width ?? 0).rounded(.up)
        let label = NSAttributedString(string: handle, attributes: small.merging([.paragraphStyle: truncating]) { $1 })
        let labelWidth = min(label.size().width.rounded(.up), max(0, width - dayWidth))
        label.draw(with: CGRect(x: x, y: top + nameFont.lineHeight, width: labelWidth, height: handleFont.lineHeight), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        day?.draw(at: CGPoint(x: x + labelWidth, y: top + nameFont.lineHeight))
    }
}
