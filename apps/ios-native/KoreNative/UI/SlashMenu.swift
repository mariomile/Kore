import SwiftUI

/// The editor's slash menu: typing `/` at the start of a line or after a
/// space opens a Liquid Glass card above the caret with the blocks a note can
/// hold, group by group. The card narrows as you type after the slash and a tap picks a row;
/// deleting the slash or Esc closes it. A type's views are cards with their
/// first notes drawn small, and scroll sideways.
final class SlashMenu: UIView {
    typealias Command = SlashCommand

    private static let rowHeight: CGFloat = 44
    private static let headingHeight: CGFloat = 32
    private static let maxRows: CGFloat = 6
    private static let inset = Tokens.space1 + 2

    private let onPick: (Command) -> Void
    private let glass = UIVisualEffectView(effect: UIGlassEffect())
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private(set) var commands: [Command] = []
    private var sections: [SlashSection] = []
    /// What the cards draw, filled in as it is read.
    let glances = SlashGlances()

    init(onPick: @escaping (Command) -> Void) {
        self.onPick = onPick
        super.init(frame: .zero)
        glass.cornerConfiguration = .uniformCorners(radius: .fixed(22))
        glass.frame = bounds
        glass.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(glass)
        scroll.showsVerticalScrollIndicator = false
        scroll.alwaysBounceVertical = false
        scroll.frame = glass.contentView.bounds
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        glass.contentView.addSubview(scroll)
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        let inset = Self.inset
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -inset),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: inset),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -inset),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -2 * inset),
        ])
        accessibilityViewIsModal = false
    }

    private var hasCards: Bool { sections.contains { if case .views = $0.group { true } else { false } } }

    /// The rows of words under a heading: a type's views are its cards.
    private func rows(_ section: SlashSection) -> [Command] {
        commands[section.range].filter { if case .view = $0 { false } else { true } }
    }

    private func views(_ section: SlashSection) -> [SlashView] {
        commands[section.range].compactMap { if case .view(let view) = $0 { view } else { nil } }
    }

    /// The height for the commands shown now: up to six rows' worth, then it scrolls.
    var preferredHeight: CGFloat {
        let content = sections.reduce(CGFloat.zero) { height, section in
            height + (views(section).isEmpty ? Self.headingHeight : SlashViewStrip.height) + CGFloat(rows(section).count) * Self.rowHeight
        }
        let limit = hasCards ? SlashViewStrip.height + Self.maxRows / 2 * Self.rowHeight : Self.maxRows * Self.rowHeight
        return min(content, limit + (content > limit ? Self.rowHeight / 2 : 0)) + 2 * Self.inset
    }

    /// Rows alone stay narrow; cards take the page's width.
    func width(in page: CGFloat) -> CGFloat { hasCards ? min(page - 2 * Tokens.space3, 480) : 264 }

    func show(_ commands: [Command], of types: [NoteType]) {
        guard commands != self.commands else { return }
        self.commands = commands
        sections = Command.sections(commands)
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for section in sections {
            let views = views(section)
            if case .views(let slashed) = section.group, !views.isEmpty {
                let strip = SlashViewStrip(name: slashed.name, type: types.first { $0.tag == slashed.tag }, views: views, glances: glances) { [weak self] view in
                    Haptics.selection()
                    self?.onPick(.view(view))
                }
                let hosted = UIHostingConfiguration { strip }.margins(.all, 0).makeContentView()
                hosted.heightAnchor.constraint(equalToConstant: SlashViewStrip.height).isActive = true
                stack.addArrangedSubview(hosted)
            } else {
                stack.addArrangedSubview(heading(section.group.title))
            }
            for command in rows(section) { stack.addArrangedSubview(row(command)) }
        }
        scroll.contentOffset = .zero
    }

    private func heading(_ title: String) -> UIView {
        let label = UILabel()
        label.text = title
        label.font = Tokens.inter(13, .medium)
        label.textColor = Tokens.textSecondary
        label.accessibilityTraits = .header
        label.translatesAutoresizingMaskIntoConstraints = false
        let heading = UIView()
        heading.addSubview(label)
        NSLayoutConstraint.activate([
            heading.heightAnchor.constraint(equalToConstant: Self.headingHeight),
            label.leadingAnchor.constraint(equalTo: heading.leadingAnchor, constant: Tokens.space3),
            label.trailingAnchor.constraint(lessThanOrEqualTo: heading.trailingAnchor, constant: -Tokens.space3),
            label.centerYAnchor.constraint(equalTo: heading.centerYAnchor),
        ])
        return heading
    }

    private func row(_ command: Command) -> UIView {
        let row = SlashRow(command: command)
        row.addAction(UIAction { [weak self] _ in
            Haptics.selection()
            self?.onPick(command)
        }, for: .touchUpInside)
        row.heightAnchor.constraint(equalToConstant: Self.rowHeight).isActive = true
        return row
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// One row: the block's icon, its name, and the Markdown it writes.
private final class SlashRow: UIControl {
    private let fill = UIView()

    init(command: SlashMenu.Command) {
        super.init(frame: .zero)
        fill.backgroundColor = Tokens.surfaceActive
        fill.layer.cornerRadius = Tokens.radiusXl
        fill.layer.cornerCurve = .continuous
        fill.alpha = 0
        fill.isUserInteractionEnabled = false
        fill.translatesAutoresizingMaskIntoConstraints = false
        addSubview(fill)

        let icon = UIImageView(image: UIImage.kore(command.icon, size: 22))
        icon.tintColor = Tokens.textSecondary
        icon.contentMode = .center
        let title = UILabel()
        title.text = command.title
        title.font = Tokens.inter(16, .medium)
        title.textColor = Tokens.text
        let hint = UILabel()
        hint.text = command.hint
        hint.font = Tokens.mono(13)
        hint.textColor = Tokens.textMuted
        hint.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [icon, title, hint])
        row.spacing = Tokens.space3
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            fill.leadingAnchor.constraint(equalTo: leadingAnchor),
            fill.trailingAnchor.constraint(equalTo: trailingAnchor),
            fill.topAnchor.constraint(equalTo: topAnchor),
            fill.bottomAnchor.constraint(equalTo: bottomAnchor),
            icon.widthAnchor.constraint(equalToConstant: 24),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Tokens.space3),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Tokens.space3),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = command.title
        accessibilityIdentifier = switch command {
        case .newView: "slash.newView"
        case .type: "slash.type"
        default: "slash.\(command)"
        }
    }

    /// Pressed is a step in the surface ramp, never a colour.
    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: isHighlighted ? 0.08 : 0.2) { self.fill.alpha = self.isHighlighted ? 1 : 0 }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
