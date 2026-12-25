import AppKit

/// Right-click a web link to choose how it reads: Mention, Card, Preview or
/// Plain link (Tauri's link-layout-menu.tsx, the iPhone's LinkLookMenu). The
/// choice rewrites the link's Markdown (`LinkLooks.markdown`), so the look
/// travels with the note.
extension MacNoteTextView {
    /// Nil off a web link, and over a selection, which keeps its own verbs.
    func linkLookMenu(at point: NSPoint) -> NSMenu? {
        guard isEditable, session != nil, let spot = linkSpot(at: point), NSIntersectionRange(spot.range, selectedRange()).length == 0 else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(.sectionHeader(title: "Show link as"))
        for look in LinkLook.allCases {
            let item = BlockMenuItem(look.title) { [weak self] in self?.show(spot, as: look) }
            item.showIcon(look.glyph)
            item.state = look == spot.look ? .on : .off
            item.identifier = NSUserInterfaceItemIdentifier("link-look-\(look.rawValue)")
            if !LinkLooks.allows(look, for: spot) {
                item.isEnabled = false
                item.subtitle = "Needs the link on its own line"
            }
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(BlockMenuItem("Open", icon: "ExternalLink") { [weak self] in
            if let url = URL(string: spot.url) { self?.openAddress(url, flip: false) }
        })
        menu.addItem(BlockMenuItem("Copy link", icon: "Copy") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(spot.url, forType: .string)
        })
        return menu
    }

    /// The web link drawn at `point`: a card, post or video anywhere on it, a
    /// link in the text on its glyphs.
    private func linkSpot(at point: NSPoint) -> LinkSpot? {
        let at = drawnLink(at: point) ?? (attribute(.macURL, at: point) == nil ? nil : characterIndexForInsertion(at: point))
        return at.flatMap { LinkLooks.spot(in: string as NSString, at: $0) }
    }

    /// Where the line drawn as a whole link under `point` starts.
    private func drawnLink(at point: NSPoint) -> Int? {
        if let start = videoLine(at: point) { return start }
        let local = CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        switch fragment(at: local) {
        case let card as MacLinkCardFragment where card.cardRect.contains(local): return card.paragraphStart
        case let post as MacPostFragment where post.drawnRect.contains(local): return post.paragraphStart
        default: return nil
        }
    }

    /// Rewrites the link as `look`, one undo step. Nothing happens when its
    /// words changed under the open menu.
    private func show(_ spot: LinkSpot, as look: LinkLook) {
        guard look != spot.look, LinkLooks.spot(in: string as NSString, at: spot.range.location) == spot else { return }
        // A private note's addresses never reach the web, not even for a title.
        let web = !NoteText.isPrivate(string)
        let written = LinkLooks.markdown(spot, as: look, title: web ? LinkPreviews.shared.preview(spot.url)?.title : nil)
        guard session?.replace(spot.range, with: written) == true else { return }
        if web, XPostCard.head(spot.url) == written { onPostCardHead?(spot.url, written, spot.range.location) }
        session?.flush()
    }
}

private extension LinkLook {
    /// The shape each look takes (Tauri's link-look-glyph.tsx): a pill, a
    /// card's outline, a filled preview, an underline for plain.
    var glyph: NSImage {
        let image = NSImage(size: NSSize(width: 24, height: 16), flipped: true) { _ in
            NSColor.black.set()
            let path: NSBezierPath
            switch self {
            case .mention: path = NSBezierPath(roundedRect: NSRect(x: 1, y: 4, width: 22, height: 8), xRadius: 4, yRadius: 4)
            case .card: path = NSBezierPath(roundedRect: NSRect(x: 1, y: 1.5, width: 22, height: 13), xRadius: 3.5, yRadius: 3.5)
            case .preview: path = NSBezierPath(roundedRect: NSRect(x: 0.5, y: 1, width: 23, height: 14), xRadius: 3.5, yRadius: 3.5)
            case .plain:
                path = NSBezierPath()
                path.move(to: NSPoint(x: 2, y: 12))
                path.line(to: NSPoint(x: 22, y: 12))
                path.lineCapStyle = .round
            }
            path.lineWidth = 1.5
            if self == .preview { path.fill() } else { path.stroke() }
            return true
        }
        image.isTemplate = true
        return image
    }
}
