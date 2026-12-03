import UIKit

/// The keyboard's accessory: one Liquid Glass capsule of formatting actions
/// (iOS 26 `UIGlassEffect`), floating above the keyboard with a margin, the
/// way Apple's own apps place controls on glass. While a `[[link` is being
/// typed the same capsule turns into note suggestions, like QuickType.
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
    private let onPick: (NoteSummary) -> Void
    private let actions = UIStackView()
    private let suggestionsScroll = UIScrollView()
    private let suggestions = UIStackView()
    private var shown: [NoteSummary] = []

    init(onAction: @escaping (Action) -> Void, onPick: @escaping (NoteSummary) -> Void) {
        self.onAction = onAction
        self.onPick = onPick
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: 60))
        autoresizingMask = .flexibleWidth
        backgroundColor = .clear

        let glass = UIVisualEffectView(effect: UIGlassEffect())
        glass.cornerConfiguration = .capsule()
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)

        let stack = actions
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

        suggestions.axis = .horizontal
        suggestions.spacing = Tokens.space1
        suggestions.alignment = .center
        suggestions.translatesAutoresizingMaskIntoConstraints = false
        suggestionsScroll.showsHorizontalScrollIndicator = false
        suggestionsScroll.translatesAutoresizingMaskIntoConstraints = false
        suggestionsScroll.alpha = 0
        suggestionsScroll.isHidden = true
        suggestionsScroll.addSubview(suggestions)
        glass.contentView.addSubview(suggestionsScroll)
        NSLayoutConstraint.activate([
            suggestionsScroll.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor, constant: Tokens.space2),
            suggestionsScroll.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor, constant: -Tokens.space2),
            suggestionsScroll.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            suggestionsScroll.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
            suggestions.leadingAnchor.constraint(equalTo: suggestionsScroll.contentLayoutGuide.leadingAnchor),
            suggestions.trailingAnchor.constraint(equalTo: suggestionsScroll.contentLayoutGuide.trailingAnchor),
            suggestions.centerYAnchor.constraint(equalTo: suggestionsScroll.frameLayoutGuide.centerYAnchor),
        ])
    }

    /// Note suggestions in place of the actions; an empty list brings the
    /// actions back. Crossfades, so the capsule never jumps.
    func show(suggestions notes: [NoteSummary]) {
        guard notes.map(\.id) != shown.map(\.id) else { return }
        shown = notes
        suggestions.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for note in notes {
            var config = UIButton.Configuration.plain()
            config.attributedTitle = AttributedString(note.title, attributes: AttributeContainer([.font: Tokens.inter(15, .medium), .foregroundColor: Tokens.text]))
            config.image = UIImage(systemName: "doc.text", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .medium))
            config.imagePadding = Tokens.space1 + 2
            config.baseForegroundColor = Tokens.textMuted
            config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: Tokens.space3, bottom: 0, trailing: Tokens.space3)
            config.background.backgroundColor = Tokens.surfaceActive
            config.cornerStyle = .capsule
            let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.onPick(note) })
            button.titleLabel?.lineBreakMode = .byTruncatingTail
            button.heightAnchor.constraint(equalToConstant: 36).isActive = true
            button.widthAnchor.constraint(lessThanOrEqualToConstant: 220).isActive = true
            button.accessibilityLabel = "Link to \(note.title)"
            suggestions.addArrangedSubview(button)
        }
        suggestionsScroll.contentOffset = .zero
        let showing = !notes.isEmpty
        if showing { suggestionsScroll.isHidden = false }
        UIView.animate(withDuration: 0.15, animations: {
            self.suggestionsScroll.alpha = showing ? 1 : 0
            self.actions.alpha = showing ? 0 : 1
        }, completion: { _ in
            // A newer call may have flipped the mode while this one animated.
            guard self.shown.isEmpty != showing else { return }
            self.suggestionsScroll.isHidden = !showing
            self.actions.isHidden = showing
        })
        actions.isHidden = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
