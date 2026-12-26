import AppKit

extension MacBlock {
    /// This line's slice of the block, across the text column from `inset`:
    /// a callout's 9% wash of its kind, a code block's code ink, an X post one
    /// surface step up; rounded where the block opens and closes.
    func fill(fragment: NSTextLayoutFragment, at point: CGPoint, column: CGFloat, in context: CGContext, appearance: NSAppearance) {
        var fill = NSColor.gray.cgColor
        appearance.performAsCurrentDrawingAppearance {
            switch kind {
            case MacBlock.code: fill = MacTokens.chipNS.cgColor
            case MacBlock.post: fill = MacTokens.ns(.surfaceHover).cgColor
            default: fill = (MacTokens.calloutNS(kind).usingColorSpace(.sRGB) ?? .gray).withAlphaComponent(0.09).cgColor
            }
        }
        // A fragment's frame starts at its text's indent: the block spans
        // the text column, from the container's left edge.
        let frame = fragment.drawnFrame
        let left = point.x - frame.minX + inset
        let top = first ? MacBlock.outer : 0
        let bottom = last ? MacBlock.outer : 0
        // Snapped to device pixels: lines of one block meet on the same pixel
        // row, so the 9% wash never doubles (a darker seam) or leaves a gap.
        let raw = CGRect(x: left, y: point.y - fragment.openingRoom + top, width: column - inset, height: frame.height - top - bottom)
        let device = context.convertToDeviceSpace(raw)
        let rect = context.convertToUserSpace(CGRect(x: device.minX.rounded(), y: device.minY.rounded(),
                                                     width: device.width.rounded(), height: (device.maxY.rounded() - device.minY.rounded())))
            .standardized
        guard rect.width > 0, rect.height > 0 else { return }
        let r = kind == MacBlock.post ? MacTokens.radiusXl : MacBlock.radius
        let tl = first ? r : 0, bl = last ? r : 0
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX + tl, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - tl, y: rect.minY))
        if tl > 0 { path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY + tl), radius: tl) }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - bl))
        if bl > 0 { path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX - bl, y: rect.maxY), radius: bl) }
        path.addLine(to: CGPoint(x: rect.minX + bl, y: rect.maxY))
        if bl > 0 { path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY - bl), radius: bl) }
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + tl))
        if tl > 0 { path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.minX + tl, y: rect.minY), radius: tl) }
        path.closeSubpath()
        context.saveGState()
        context.setFillColor(fill)
        context.addPath(path)
        context.fillPath()
        context.restoreGState()
    }
}

/// An X post's byline (the iPhone's XByline): the round face, the name in ink
/// over the @handle and the day, and X's logo on the right, the button that
/// opens the post there. Read from the line Kore writes
/// (`EditorSyntax.xBylineParts`).
final class MacXByline: NSObject {
    let name: String
    let handle: String
    /// Nil too for a post saved without one.
    let date: String?
    /// The face on disk (`assets/x-avatar-<handle>.jpg`).
    let avatar: URL?
    /// The post on X.
    let post: URL?

    static let height: CGFloat = 48
    private static let face: CGFloat = 40
    private static let button: CGFloat = 28
    private static let mark: CGFloat = 12

    init(_ parts: EditorSyntax.XBylineParts, avatar: URL?) {
        name = parts.name
        handle = parts.handle
        date = parts.date.flatMap { $0 == XPostNote.noDay ? nil : $0 }
        self.avatar = avatar
        post = parts.post.flatMap(URL.init(string:))
    }

    /// The byline's place in the `card` it opens.
    static func frame(in card: CGRect) -> CGRect {
        CGRect(x: card.minX + MacBlock.padding, y: card.minY + MacBlock.postPad, width: card.width - 2 * MacBlock.padding, height: height)
    }

    /// The logo's button in a byline drawn in `rect`.
    static func logoButton(in rect: CGRect) -> CGRect {
        CGRect(x: rect.maxX - button, y: rect.midY - button / 2, width: button, height: button)
    }

    /// What the right end of the byline holds: X's logo, Done over it while
    /// the post's words are open, or nothing where a click opens nothing.
    enum End { case logo(hovered: Bool), done, bare }

    /// Draws into a flipped context; `waiting` is drawn again once the face is read.
    func draw(in rect: CGRect, end: End, context: CGContext, appearance: NSAppearance, waiting: MacImageWaiter) {
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.current = previous }
        appearance.performAsCurrentDrawingAppearance { drawn(in: rect, end: end, waiting: waiting) }
    }

    private func drawn(in rect: CGRect, end: End, waiting: MacImageWaiter) {
        let face = CGRect(x: rect.minX, y: rect.midY - Self.face / 2, width: Self.face, height: Self.face)
        let disc = NSBezierPath(ovalIn: face)
        if let avatar, let image = MacImages.shared.image(avatar, for: waiting) {
            NSGraphicsContext.saveGraphicsState()
            disc.addClip()
            let scale = max(face.width / max(image.size.width, 1), face.height / max(image.size.height, 1))
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: CGRect(x: face.midX - size.width / 2, y: face.midY - size.height / 2, width: size.width, height: size.height),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
            NSGraphicsContext.restoreGraphicsState()
        } else {
            // The author's initial until (or unless) the face is on disk.
            MacTokens.ns(.surfaceActive).setFill()
            disc.fill()
            let letter = String((name.isEmpty ? String(handle.dropFirst()) : name).prefix(1)).uppercased()
            let label = NSAttributedString(string: letter, attributes: [.font: MacTokens.inter(15, .semibold), .foregroundColor: MacTokens.ns(.textSecondary)])
            let size = label.size()
            label.draw(at: CGPoint(x: face.midX - size.width / 2, y: face.midY - size.height / 2))
        }
        let x = face.maxX + MacTokens.space3

        var right = rect.maxX
        switch end {
        case .logo(let hovered):
            let button = Self.logoButton(in: rect)
            (hovered ? MacTokens.ns(.text).withAlphaComponent(0.14) : MacTokens.ns(.surfaceActive)).setFill()
            NSBezierPath(ovalIn: button).fill()
            let room = (Self.button - Self.mark) / 2
            NSImage.tinted("BrandX", size: Self.mark, color: MacTokens.ns(.text))?
                .draw(in: button.insetBy(dx: room, dy: room), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            right = button.minX - MacTokens.space2
        case .done: right -= MacPostWords.doneWidth + MacTokens.space2
        case .bare: break
        }

        // The name over the handle and the day. A long handle is cut, the day never.
        let truncating = NSMutableParagraphStyle()
        truncating.lineBreakMode = .byTruncatingTail
        let nameFont = MacTokens.inter(MacMarkdownStyler.bodySize - 1, .semibold)
        let handleFont = MacTokens.inter(13)
        let nameHeight = ceil(nameFont.ascender - nameFont.descender + nameFont.leading)
        let handleHeight = ceil(handleFont.ascender - handleFont.descender + handleFont.leading)
        let width = max(0, right - x)
        let top = rect.midY - (nameHeight + handleHeight) / 2
        NSAttributedString(string: name, attributes: [.font: nameFont, .foregroundColor: MacTokens.ns(.text), .paragraphStyle: truncating])
            .draw(with: CGRect(x: x, y: top, width: width, height: nameHeight), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        let small: [NSAttributedString.Key: Any] = [.font: handleFont, .foregroundColor: MacTokens.ns(.textSecondary)]
        let day = date.map { NSAttributedString(string: " · \($0)", attributes: small) }
        let dayWidth = ceil(day?.size().width ?? 0)
        let label = NSAttributedString(string: handle, attributes: small.merging([.paragraphStyle: truncating]) { $1 })
        let labelWidth = min(ceil(label.size().width), max(0, width - dayWidth))
        label.draw(with: CGRect(x: x, y: top + nameHeight, width: labelWidth, height: handleHeight), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        day?.draw(with: CGRect(x: x + labelWidth, y: top + nameHeight, width: dayWidth, height: handleHeight), options: [.usesLineFragmentOrigin])
    }
}
