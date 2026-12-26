import UIKit

/// Hold a link to choose how it reads: Mention, Card, Preview or Plain link
/// (links-6-modes.png). The choice rewrites the link's Markdown
/// (`LinkLooks.markdown`), so the look travels with the note.
final class LinkLookMenu: NSObject, UIContextMenuInteractionDelegate {
    /// The link under a point and where it draws, in the text view; nil off
    /// a link or on the line being edited (a hold there selects text).
    var spot: (CGPoint) -> (spot: LinkSpot, rect: CGRect)? = { _ in nil }
    /// Rewrite `range` with `markdown`, as one undoable edit that saves.
    var replace: (NSRange, String) -> Void = { _, _ in }
    var open: (String) -> Void = { _ in }
    /// The link's page title, when the note may ask for it.
    var title: (String) -> String? = { _ in nil }

    private weak var view: UITextView?
    private var held: (spot: LinkSpot, rect: CGRect)?

    init(view: UITextView) {
        self.view = view
        super.init()
        view.addInteraction(UIContextMenuInteraction(delegate: self))
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let found = spot(location) else { return nil }
        held = found
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in self?.menu(for: found.spot) }
    }

    /// Only the link lifts, in its own rounded shape, not the whole page.
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        preview()
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        preview()
    }

    private func preview() -> UITargetedPreview? {
        // A picture of the link alone: lifting the text view itself would
        // hide the whole page while the menu is up.
        guard let view, let held, held.rect.width > 0,
              let picture = view.resizableSnapshotView(from: held.rect, afterScreenUpdates: false, withCapInsets: .zero) else { return nil }
        let parameters = UIPreviewParameters()
        parameters.visiblePath = UIBezierPath(roundedRect: picture.bounds, cornerRadius: min(Tokens.radiusXl, held.rect.height / 2))
        parameters.backgroundColor = .clear
        return UITargetedPreview(view: picture, parameters: parameters, target: UIPreviewTarget(container: view, center: CGPoint(x: held.rect.midX, y: held.rect.midY)))
    }

    func menu(for spot: LinkSpot) -> UIMenu {
        let looks = LinkLook.allCases.map { look in
            let action = UIAction(title: look.title, image: Self.icon(look), state: look == spot.look ? .on : .off) { [weak self] _ in
                guard look != spot.look else { return }
                Haptics.selection()
                guard let self else { return }
                self.replace(spot.range, LinkLooks.markdown(spot, as: look, title: self.title(spot.url)))
            }
            if !LinkLooks.allows(look, for: spot) {
                action.attributes = .disabled
                action.subtitle = "Needs the link on its own line"
            }
            action.accessibilityIdentifier = "link-look-\(look.rawValue)"
            return action
        }
        let open = UIAction(title: "Open", image: UIImage.kore("ExternalLink", size: 20)) { [weak self] _ in self?.open(spot.url) }
        let copy = UIAction(title: "Copy address", image: UIImage.kore("Copy", size: 20)) { _ in UIPasteboard.general.string = spot.url }
        return UIMenu(children: [
            UIMenu(title: "Show link as", options: .displayInline, children: looks),
            UIMenu(options: .displayInline, children: [open, copy]),
        ])
    }

    /// The shape each look takes, as the mock draws it: a pill, a card's
    /// outline, a filled preview, an underline for plain.
    private static func icon(_ look: LinkLook) -> UIImage {
        let size = CGSize(width: 24, height: 16)
        return UIGraphicsImageRenderer(size: size).image { _ in
            UIColor.black.setStroke()
            UIColor.black.setFill()
            switch look {
            case .mention:
                let path = UIBezierPath(roundedRect: CGRect(x: 1, y: 4, width: 22, height: 8), cornerRadius: 4)
                path.lineWidth = 1.5
                path.stroke()
            case .card:
                let path = UIBezierPath(roundedRect: CGRect(x: 1, y: 1.5, width: 22, height: 13), cornerRadius: 3.5)
                path.lineWidth = 1.5
                path.stroke()
            case .preview:
                UIBezierPath(roundedRect: CGRect(x: 0.5, y: 1, width: 23, height: 14), cornerRadius: 3.5).fill()
            case .plain:
                let path = UIBezierPath()
                path.move(to: CGPoint(x: 2, y: 12))
                path.addLine(to: CGPoint(x: 22, y: 12))
                path.lineWidth = 1.5
                path.lineCapStyle = .round
                path.stroke()
            }
        }.withRenderingMode(.alwaysTemplate)
    }
}
