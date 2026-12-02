import UIKit

/// The keyboard's accessory: one Liquid Glass capsule of formatting actions
/// (iOS 26 `UIGlassEffect`), floating above the keyboard with a margin, the
/// way Apple's own apps place controls on glass.
final class FormatBar: UIView {
    enum Action: CaseIterable {
        case task, bullet, heading, bold, link, dismiss

        var symbol: String {
            switch self {
            case .task: "checklist"
            case .bullet: "list.bullet"
            case .heading: "textformat.size"
            case .bold: "bold"
            case .link: "link"
            case .dismiss: "keyboard.chevron.compact.down"
            }
        }

        var label: String {
            switch self {
            case .task: "To-do"
            case .bullet: "Bulleted list"
            case .heading: "Heading"
            case .bold: "Bold"
            case .link: "Link to a note"
            case .dismiss: "Hide keyboard"
            }
        }
    }

    private let onAction: (Action) -> Void

    init(onAction: @escaping (Action) -> Void) {
        self.onAction = onAction
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: 60))
        autoresizingMask = .flexibleWidth
        backgroundColor = .clear

        let glass = UIVisualEffectView(effect: UIGlassEffect())
        glass.cornerConfiguration = .capsule()
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.distribution = .equalSpacing
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(stack)

        for action in Action.allCases {
            var config = UIButton.Configuration.plain()
            config.image = UIImage(systemName: action.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium))
            config.baseForegroundColor = action == .dismiss ? Tokens.textSecondary : Tokens.text
            let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
                UISelectionFeedbackGenerator().selectionChanged()
                self?.onAction(action)
            })
            button.accessibilityLabel = action.label
            button.widthAnchor.constraint(equalToConstant: 44).isActive = true
            button.heightAnchor.constraint(equalToConstant: 44).isActive = true
            stack.addArrangedSubview(button)
        }

        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Tokens.space3),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Tokens.space3),
            glass.topAnchor.constraint(equalTo: topAnchor, constant: Tokens.space1),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Tokens.space2),
            stack.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor, constant: Tokens.space2),
            stack.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor, constant: -Tokens.space2),
            stack.centerYAnchor.constraint(equalTo: glass.contentView.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
