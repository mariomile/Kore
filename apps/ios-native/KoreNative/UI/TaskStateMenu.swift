import UIKit

/// A hold on a task's box: its five states (Obsidian's marks, `NoteMarks`),
/// the current one ticked, as the Mac's right-click menu on the box.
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
        let items = NoteMarks.TaskState.allCases.map { state in
            UIAction(title: state.title, state: state == shown.current ? .on : .off) { _ in shown.pick(state) }
        }
        return UIMenu(options: .displayInline, children: items)
    }
}
