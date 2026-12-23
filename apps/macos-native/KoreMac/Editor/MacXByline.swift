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

/// An X post's byline as X and Tauri draw it (the iPhone's XByline): the
/// round face, the name in ink over the @handle, the day over an "X posts"
/// pill on the right. Read from the line Kore writes
/// (`EditorSyntax.xBylineParts`).
final class MacXByline: NSObject {
    let name: String
    let handle: String
    let date: String?
    let pill: String?
    /// The face on disk (`assets/x-avatar-<handle>.jpg`).
    let avatar: URL?
    /// The post on X.
    let post: URL?

    static let height: CGFloat = 48
    private static let face: CGFloat = 40
    private static let mark: CGFloat = 14

    init(_ parts: EditorSyntax.XBylineParts, avatar: URL?) {
        name = parts.name
        handle = parts.handle
        date = parts.date
        pill = parts.pill
        self.avatar = avatar
        post = parts.post.flatMap(URL.init(string:))
    }

    /// Draws into a flipped context; `waiting` is drawn again once the face is read.
    /// `hovered`: the pointer is on the post, and says a click opens it.
    /// `isEditing`: Done takes the right column.
    func draw(in rect: CGRect, context: CGContext, appearance: NSAppearance, waiting: MacImageWaiter, hovered: Bool = false, isEditing: Bool = false) {
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.current = previous }
        appearance.performAsCurrentDrawingAppearance { drawn(in: rect, waiting: waiting, hovered: hovered, isEditing: isEditing) }
    }

    private func drawn(in rect: CGRect, waiting: MacImageWaiter, hovered: Bool, isEditing: Bool) {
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

        // Tauri's right column: the day over the pill, each right-aligned.
        var right = rect.maxX - (isEditing ? MacPostWords.doneWidth + MacTokens.space2 : 0)
        let dateLabel = isEditing ? nil : date.map { NSAttributedString(string: $0, attributes: [.font: MacTokens.inter(13), .foregroundColor: MacTokens.ns(.textMuted)]) }
        let pillLabel = isEditing ? nil : pill.map { NSAttributedString(string: $0, attributes: [.font: MacTokens.inter(12, .medium), .foregroundColor: MacTokens.ns(.accent)]) }
        let dateSize = dateLabel?.size() ?? .zero
        let pillSize = pillLabel.map { CGSize(width: ceil($0.size().width) + 2 * MacTokens.space2, height: 20) } ?? .zero
        // The day keeps room for the mark beside it, so nothing moves on hover.
        let mark = dateLabel == nil ? 0 : Self.mark + MacTokens.space1
        let column = max(dateSize.width + mark, pillSize.width)
        if column > 0, right - column > x + 60 {
            let gap: CGFloat = dateLabel != nil && pillLabel != nil ? 2 : 0
            var y = rect.midY - (dateSize.height + gap + pillSize.height) / 2
            if let dateLabel {
                dateLabel.draw(at: CGPoint(x: right - dateSize.width, y: y))
                if hovered, let open = NSImage.kore("ExternalLink", size: Self.mark, color: MacTokens.ns(.textMuted)) {
                    open.draw(in: CGRect(x: right - dateSize.width - mark, y: y + (dateSize.height - Self.mark) / 2, width: Self.mark, height: Self.mark),
                              from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
                y += dateSize.height + gap
            }
            if let pillLabel {
                let frame = CGRect(x: right - pillSize.width, y: y, width: pillSize.width, height: pillSize.height)
                MacTokens.ns(.surfaceActive).setFill()
                NSBezierPath(roundedRect: frame, xRadius: frame.height / 2, yRadius: frame.height / 2).fill()
                let size = pillLabel.size()
                pillLabel.draw(at: CGPoint(x: frame.minX + MacTokens.space2, y: frame.midY - size.height / 2))
            }
            right -= column + MacTokens.space2
        }

        // The name over the handle, cut short before the day.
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
        NSAttributedString(string: handle, attributes: [.font: handleFont, .foregroundColor: MacTokens.ns(.textMuted), .paragraphStyle: truncating])
            .draw(with: CGRect(x: x, y: top + nameHeight, width: width, height: handleHeight), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
