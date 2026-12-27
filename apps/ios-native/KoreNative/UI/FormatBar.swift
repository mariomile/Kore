import UIKit

/// The keyboard's accessory, as Tauri's iPhone formatting toolbar: a flat
/// row of 44 pt tools in the page colour, packed from the left, with Hide
/// keyboard pinned right. While a `[[link` or a `#tag` is being typed the
/// row turns into suggestions, like QuickType, and grows so the chips float
/// clear of the keyboard.
final class FormatBar: UIView {
    /// The same tools, in the same order, as the Tauri iPhone keyboard
    /// toolbar (apps/desktop/src/mobile/formatting-toolbar.tsx).
    enum Action: CaseIterable {
        case slash, list, task, link, tag, outdent, indent, moveUp, moveDown, image
        // With words selected the bar turns to these (Craft: formatting one tap from the keyboard).
        case bold, italic, strike, code, highlight, webLink
        case dismiss

        /// Acts on selected words; shown in place of the line tools while there is a selection.
        var formats: Bool { [.bold, .italic, .strike, .code, .highlight, .webLink].contains(self) }

        /// The marks it puts on the words selected.
        var mark: InlineFormat? {
            switch self {
            case .bold: .bold
            case .italic: .italic
            case .strike: .strike
            case .code: .code
            case .highlight: .highlight
            default: nil
            }
        }

        func isShown(for target: Target) -> Bool {
            switch target {
            case .caret: !formats
            case .words: formats
            case .lines: formats || self == .outdent || self == .indent
            }
        }

        var icon: String {
            switch self {
            case .slash: "Slash"
            case .list: "List"
            case .task: "Checklist"
            case .link: "WikiLink"
            case .tag: "Hash"
            case .outdent: "IndentDecrease"
            case .indent: "IndentIncrease"
            case .moveUp: "ArrowUp"
            case .moveDown: "ArrowDown"
            case .image: "Image"
            case .bold: "Bold"
            case .italic: "Italic"
            case .strike: "Strikethrough"
            case .code: "Code"
            case .highlight: "Highlight"
            case .webLink: "Link"
            case .dismiss: "ChevronDown"
            }
        }

        var label: String {
            switch self {
            case .slash: "Slash command"
            case .list: "Cycle list style"
            case .task: "Checklist"
            case .link: "Link note"
            case .tag: "Add tag"
            case .outdent: "Outdent"
            case .indent: "Indent"
            case .moveUp: "Move up"
            case .moveDown: "Move down"
            case .image: "Insert image"
            case .bold: "Bold"
            case .italic: "Italic"
            case .strike: "Strikethrough"
            case .code: "Code"
            case .highlight: "Highlight"
            case .webLink: "Link selection"
            case .dismiss: "Hide keyboard"
            }
        }

        /// Repeats while held, like a key: the moves, as in Tauri.
        var repeats: Bool { [.moveUp, .moveDown].contains(self) }
    }

    /// What the tools act on: the caret's line, selected words, or the lines a
    /// longer selection reaches, whose items move in and out together.
    enum Target {
        case caret, words, lines

        init(_ selection: NSRange, in text: NSString) {
            if selection.length == 0 { self = .caret } else {
                self = text.rangeOfCharacter(from: .newlines, options: [], range: selection).length > 0 ? .lines : .words
            }
        }
    }

    /// One suggestion chip: a note for `[[`, a tag for `#`.
    struct Suggestion {
        let id: String
        let title: String
        let icon: String
        let label: String
        /// A note's second line, `Person · CRM › People`; nil keeps one line.
        var detail: String? = nil
        /// The note type's own glyph, in place of `icon`.
        var image: UIImage? = nil
        let pick: () -> Void
    }

    /// Which of the line tools can act on the caret's line now.
    struct Capabilities: Equatable {
        var outdent = false, indent = true, moveUp = false, moveDown = false
    }

    var onAction: (Action) -> Void
    /// The tools this bar offers; nil is all of them. A one-line field (a
    /// task's text) has no lists, indents, images or slash menu.
    private let only: Set<Action>?
    private let actions = UIStackView()
    /// The line and format tools, scrolling beside Hide keyboard.
    private let tools = UIStackView()
    /// The tools not made yet, last first.
    private var unmade = Array(Action.allCases.reversed())
    private var making: CADisplayLink?
    private let suggestionsScroll = UIScrollView()
    private let suggestions = UIStackView()
    private var shown: [String] = []
    private static let toolsHeight: CGFloat = 44
    /// Room for the tallest chip (44), a little above it, and below it the
    /// gap the slash menu also keeps from the keyboard.
    private static let suggestionsHeight = Tokens.space1 + 44 + Tokens.space2
    private var buttons: [Action: UIButton] = [:]
    private var repeatTimer: Timer?
    private var capabilities = Capabilities()
    private var target = Target.caret

    /// The keyboard gives its accessory this height.
    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: shown.isEmpty ? Self.toolsHeight : Self.suggestionsHeight)
    }

    private func offers(_ action: Action) -> Bool { only?.contains(action) ?? true }

    /// Dims the line tools that can't act on the caret's line.
    func update(_ new: Capabilities) {
        guard new != capabilities else { return }
        capabilities = new
        buttons[.outdent]?.isEnabled = new.outdent
        buttons[.indent]?.isEnabled = new.indent
        buttons[.moveUp]?.isEnabled = new.moveUp
        buttons[.moveDown]?.isEnabled = new.moveDown
    }

    @objc private func held(_ g: UILongPressGestureRecognizer) {
        guard let button = g.view as? UIButton, let action = buttons.first(where: { $0.value === button })?.key else { return }
        switch g.state {
        case .began:
            repeatTimer?.invalidate()
            repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self, weak button] _ in
                guard let self, let button, button.isEnabled else { self?.repeatTimer?.invalidate(); return }
                Haptics.selection()
                self.onAction(action)
            }
        case .ended, .cancelled, .failed:
            repeatTimer?.invalidate()
            repeatTimer = nil
        default: break
        }
    }

    /// `whole: false` leaves the tools to `makeAhead` or `finish`: they are
    /// most of what a bar costs, too much for one frame.
    init(only: Set<Action>? = nil, whole: Bool = true, onAction: @escaping (Action) -> Void = { _ in }) {
        self.only = only
        self.onAction = onAction
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: Self.toolsHeight))
        // A flexible height is what makes the keyboard follow intrinsicContentSize.
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // Opaque in the page colour: the keyboard's own backdrop (black in
        // dark mode) otherwise shows as a band around the bar while the
        // keyboard slides in or out.
        backgroundColor = Tokens.surfaceApp

        tools.axis = .horizontal
        tools.alignment = .center
        tools.spacing = 0
        tools.translatesAutoresizingMaskIntoConstraints = false
        let toolsScroll = UIScrollView()
        toolsScroll.showsHorizontalScrollIndicator = false
        toolsScroll.alwaysBounceHorizontal = true
        toolsScroll.translatesAutoresizingMaskIntoConstraints = false
        toolsScroll.addSubview(tools)

        let stack = actions
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = Tokens.space1
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        stack.addArrangedSubview(toolsScroll)

        NSLayoutConstraint.activate([
            // Tauri's formatting toolbar: flat, full width, 44 high, 4 pt in from each side.
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Tokens.space1),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Tokens.space1),
            // On the keyboard, so the tools stay put as the bar grows.
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            toolsScroll.heightAnchor.constraint(equalToConstant: 44),
            tools.leadingAnchor.constraint(equalTo: toolsScroll.contentLayoutGuide.leadingAnchor),
            tools.trailingAnchor.constraint(equalTo: toolsScroll.contentLayoutGuide.trailingAnchor),
            tools.topAnchor.constraint(equalTo: toolsScroll.contentLayoutGuide.topAnchor),
            tools.bottomAnchor.constraint(equalTo: toolsScroll.contentLayoutGuide.bottomAnchor),
            tools.heightAnchor.constraint(equalTo: toolsScroll.frameLayoutGuide.heightAnchor),
        ])
        // Packed from the left, as in Tauri; scrolls when it doesn't fit.

        suggestions.axis = .horizontal
        suggestions.spacing = Tokens.space1
        suggestions.alignment = .center
        suggestions.translatesAutoresizingMaskIntoConstraints = false
        suggestionsScroll.showsHorizontalScrollIndicator = false
        // Edge to edge: a chip that doesn't fit runs off the screen, never
        // cut short of it. The margin scrolls with the chips.
        suggestionsScroll.contentInsetAdjustmentBehavior = .never
        suggestionsScroll.contentInset = UIEdgeInsets(top: 0, left: Tokens.space2, bottom: 0, right: Tokens.space2)
        suggestionsScroll.translatesAutoresizingMaskIntoConstraints = false
        suggestionsScroll.alpha = 0
        suggestionsScroll.isHidden = true
        suggestionsScroll.addSubview(suggestions)
        addSubview(suggestionsScroll)
        NSLayoutConstraint.activate([
            suggestionsScroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            suggestionsScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            suggestionsScroll.topAnchor.constraint(equalTo: topAnchor),
            suggestionsScroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            suggestions.leadingAnchor.constraint(equalTo: suggestionsScroll.contentLayoutGuide.leadingAnchor),
            suggestions.trailingAnchor.constraint(equalTo: suggestionsScroll.contentLayoutGuide.trailingAnchor),
            suggestions.bottomAnchor.constraint(equalTo: suggestionsScroll.frameLayoutGuide.bottomAnchor, constant: -Tokens.space2),
        ])
        if whole { finish() }
    }

    // MARK: Its tools

    /// Makes the bar ready before it is asked for, a tool in each frame.
    func makeAhead(width: CGFloat) {
        guard making == nil, !unmade.isEmpty else { return }
        frame.size.width = width
        let link = CADisplayLink(target: self, selector: #selector(makeNext))
        link.add(to: .main, forMode: .common)
        making = link
    }

    @objc private func makeNext() {
        guard let action = unmade.popLast() else {
            making?.invalidate()
            making = nil
            return
        }
        make(action)
        layoutIfNeeded()
    }

    /// Makes whatever is still missing, now.
    func finish() {
        while let action = unmade.popLast() { make(action) }
    }

    private func make(_ action: Action) {
        var config = UIButton.Configuration.plain()
        // Tauri's formatting toolbar: 20px icons in the muted ink.
        config.image = UIImage.kore(action.icon, size: 20)
        config.baseForegroundColor = Tokens.textMuted
        let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            Haptics.selection()
            self?.onAction(action)
        })
        button.configurationUpdateHandler = { b in
            b.configuration?.baseForegroundColor = b.isSelected ? Tokens.accent : Tokens.textMuted.withAlphaComponent(b.isEnabled ? 1 : 0.4)
            b.configuration?.background.backgroundColor = b.isSelected ? Tokens.surfaceActive : .clear
            b.configuration?.background.cornerRadius = 22
        }
        button.accessibilityLabel = action.label
        button.widthAnchor.constraint(equalToConstant: 44).isActive = true
        button.heightAnchor.constraint(equalToConstant: 44).isActive = true
        if action.repeats {
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
            hold.minimumPressDuration = 0.5
            button.addGestureRecognizer(hold)
        }
        button.accessibilityIdentifier = "format-\(action)"
        button.isHidden = !action.isShown(for: target) || !offers(action)
        buttons[action] = button
        if action == .dismiss { actions.addArrangedSubview(button) } else { tools.addArrangedSubview(button) }
    }

    /// Another text takes the bar: the line tools, nothing suggested.
    func reset() {
        UIView.performWithoutAnimation {
            show([])
            turn(to: .caret)
        }
    }

    /// The tools for what is selected now: the format tools in place of the
    /// line tools over words. Crossfades, so the bar never jumps.
    func turn(to new: Target) {
        guard new != target else { return }
        target = new
        UIView.transition(with: actions, duration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.15, options: .transitionCrossDissolve) {
            for (action, button) in self.buttons where action != .dismiss {
                button.isHidden = !action.isShown(for: new) || !self.offers(action)
            }
        }
    }

    /// The format tools the selection already has read as on: the accent
    /// ink on the pressed surface tone (one accent, state as tone).
    func setActive(_ on: Set<InlineFormat>) {
        for (action, button) in buttons {
            guard let mark = action.mark else { continue }
            let active = on.contains(mark)
            guard button.isSelected != active else { continue }
            button.isSelected = active
            button.accessibilityTraits = active ? [.button, .selected] : .button
        }
    }

    /// Suggestions in place of the actions; an empty list brings the
    /// actions back. Crossfades, so the capsule never jumps.
    func show(_ items: [Suggestion]) {
        guard items.map(\.id) != shown else { return }
        let resizes = items.isEmpty != shown.isEmpty
        shown = items.map(\.id)
        suggestions.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for item in items {
            var config = UIButton.Configuration.plain()
            config.attributedTitle = AttributedString(item.title, attributes: AttributeContainer([.font: Tokens.inter(15, .medium), .foregroundColor: Tokens.text]))
            config.image = item.image ?? UIImage.kore(item.icon, size: 16)
            if let detail = item.detail {
                config.attributedSubtitle = AttributedString(detail, attributes: AttributeContainer([.font: Tokens.inter(12), .foregroundColor: Tokens.textMuted]))
                config.titleLineBreakMode = .byTruncatingTail
                config.subtitleLineBreakMode = .byTruncatingTail
                config.titlePadding = 1
            }
            config.imagePadding = Tokens.space1 + 2
            config.baseForegroundColor = Tokens.textMuted
            config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: Tokens.space3, bottom: 0, trailing: Tokens.space3)
            config.background.backgroundColor = Tokens.surfaceActive
            config.cornerStyle = .capsule
            let button = UIButton(configuration: config, primaryAction: UIAction { _ in item.pick() })
            button.titleLabel?.lineBreakMode = .byTruncatingTail
            button.heightAnchor.constraint(equalToConstant: item.detail == nil ? 36 : 44).isActive = true
            button.widthAnchor.constraint(lessThanOrEqualToConstant: 240).isActive = true
            button.accessibilityLabel = item.label
            button.accessibilityValue = item.detail
            button.accessibilityIdentifier = "suggestion-\(item.title)"
            suggestions.addArrangedSubview(button)
        }
        suggestionsScroll.contentOffset = CGPoint(x: -suggestionsScroll.contentInset.left, y: 0)
        let showing = !items.isEmpty
        if showing { suggestionsScroll.isHidden = false }
        if resizes { invalidateIntrinsicContentSize() }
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
