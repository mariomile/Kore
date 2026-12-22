import SwiftUI
import UIKit

/// Kore's question over a page that wants to change notes: a card at the foot
/// of the screen, the page still behind it until it is answered.
struct LivePageQuestionCard: View {
    let question: LivePageQuestion
    let answer: (_ isAllowed: Bool) -> Void
    @State private var height: CGFloat = 270

    var body: some View {
        VStack(spacing: Tokens.space2) {
            Text(question.title).font(.kore(.headline)).foregroundStyle(Color(token: Tokens.text))
            Text(question.text).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
            Button { answer(true) } label: {
                KorePillLabel(title: question.yes, kind: .primary, isWide: true)
            }
            .buttonStyle(PressScaleStyle())
            .padding(.top, Tokens.space4)
            Button { answer(false) } label: {
                Text(question.no)
                    .font(.kore(.control, .medium))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .frame(maxWidth: .infinity, minHeight: KoreLayout.target)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, Tokens.space6)
        .padding(.top, Tokens.space6)
        .padding(.bottom, Tokens.space2)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.hidden)
        .presentationBackground(Color(token: Tokens.surfaceApp))
        .interactiveDismissDisabled()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-page.question")
    }
}

/// A line about what was done from a page, with its Undo when it has one.
struct LivePageNews: Identifiable {
    let id = UUID()
    let words: String
    var undo: (@MainActor () -> Void)?

    /// How long the line stays.
    static let stay = Duration.seconds(7)
}

/// The values of a property as Kore's own menu, opened where the finger was:
/// a button nobody sees lies there for as long as the menu is up.
final class LivePageValueMenu: UIButton {
    private var done: ((String?) -> Void)?

    /// The value picked from the menu at `box` in `view`; nil when it is put away.
    static func pick(_ choice: LivePageChoice, on view: UIView, at box: CGRect) async -> String? {
        guard view.window != nil else { return nil }
        return await withCheckedContinuation { picked in
            let button = LivePageValueMenu(type: .custom)
            button.frame = box
            button.isAccessibilityElement = false
            button.showsMenuAsPrimaryAction = true
            button.done = { picked.resume(returning: $0) }
            button.menu = UIMenu(children: choice.options.map { option in
                UIAction(title: option, state: option == choice.current ? .on : .off) { [weak button] _ in button?.finish(option) }
            })
            view.addSubview(button)
            button.performPrimaryAction()
        }
    }

    private func finish(_ value: String?) {
        guard let done else { return }
        self.done = nil
        done(value)
        removeFromSuperview()
    }

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration,
                                         animator: (any UIContextMenuInteractionAnimating)?) {
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        // Its row answers on the way out: nothing was picked only after that.
        guard let animator else { return finish(nil) }
        animator.addCompletion { [weak self] in self?.finish(nil) }
    }

    /// The page went away under its menu.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { finish(nil) }
    }
}
