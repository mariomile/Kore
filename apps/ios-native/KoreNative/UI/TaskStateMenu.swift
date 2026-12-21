import UIKit

/// A hold on a task's box: the states it can move to (Obsidian's marks,
/// `NoteMarks`), as the Mac's right-click menu on the box. The current one
/// is left out: an edit menu shows no tick, and four short names fit on
/// one page of the bar where five would push the last behind an arrow.
final class TaskStateMenu: NSObject, UIEditMenuInteractionDelegate {
    private var interaction: UIEditMenuInteraction?
    private var shown: (current: NoteMarks.TaskState, pick: (NoteMarks.TaskState) -> Void)?

    init(view: UIView) {
        super.init()
        let interaction = UIEditMenuInteraction(delegate: self)
        view.addInteraction(interaction)
        self.interaction = interaction
    }

    func show(current: NoteMarks.TaskState, at point: CGPoint, pick: @escaping (NoteMarks.TaskState) -> Void) {
        shown = (current, pick)
        interaction?.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let shown else { return nil }
        let items = NoteMarks.TaskState.allCases.filter { $0 != shown.current }.map { state in
            UIAction(title: state.title) { _ in shown.pick(state) }
        }
        return UIMenu(options: .displayInline, children: items)
    }
}
