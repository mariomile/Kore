import UIKit

/// The Tana gesture (Tauri's tag-actions-menu): a tap on a `#tag` in a daily
/// note opens a small menu instead of going straight to the tag. "Open #tag"
/// keeps the old behaviour; "Turn this line into a #tag note" makes a note
/// from the line and leaves a link and the tag in its place.
final class TagActionsMenu: NSObject, UIEditMenuInteractionDelegate {
    private weak var view: UIView?
    private var interaction: UIEditMenuInteraction?
    private var shown: (tag: String, canConvert: Bool)?
    var open: (String) -> Void = { _ in }
    var convert: (String) -> Void = { _ in }

    init(view: UIView) {
        self.view = view
        super.init()
        let interaction = UIEditMenuInteraction(delegate: self)
        view.addInteraction(interaction)
        self.interaction = interaction
    }

    func show(tag: String, canConvert: Bool, at point: CGPoint) {
        shown = (tag, canConvert)
        interaction?.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let shown else { return nil }
        let tag = shown.tag
        let open = UIAction(title: "Open #\(tag)") { [weak self] _ in self?.open(tag) }
        let convert = UIAction(title: "Turn this line into a #\(tag) note") { [weak self] _ in self?.convert(tag) }
        if !shown.canConvert { convert.attributes = .disabled }
        return UIMenu(children: [open, convert])
    }
}
