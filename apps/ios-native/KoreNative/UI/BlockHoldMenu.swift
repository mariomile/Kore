import SwiftUI
import UIKit

/// Hold a block still and its menu comes up beside it (UX pass 2026-12-20,
/// Mario: "tocco lungo fermo = menu del blocco, muovi = trascini"): the page
/// blurs, the block floats above it as the lifted card, and the menu offers
/// the Mac's block verbs in the Mac's order. Held on a word, its first row
/// links that word (`HoldLink`; Mario 2026-12-21). Move the finger instead and the
/// menu goes away while the block drags on (`BlockDrag`).
///
/// The menu acts on the block selection (`BlockSelectionModel`): the hold
/// selects the block when the finger lets go, so every verb is the action
/// bar's own. Steps (up, down, indent) and the sheets (Turn into, Move,
/// Date) leave the block selected with its bar; the rest end the selection.
@MainActor
final class BlockHoldMenu {
    /// How long the finger rests on the lifted block before the menu shows:
    /// a hold that starts moving at once never flashes it.
    static let restDelay: TimeInterval = 0.22

    /// A held word the menu's first row links.
    struct Word {
        let text: String
        let link: @MainActor () -> Void
    }

    /// The word under a point of the held text view, nil when there is none to link.
    var word: (CGPoint) -> Word? = { _ in nil }
    private var held: Word?

    private var overlay: UIView?
    private var blur: UIVisualEffectView?
    private var card: UIView?
    private var menu: UIHostingController<BlockHoldMenuView>?
    private var timer: Timer?
    private weak var source: LiftedCard?
    private(set) var shown = false
    /// The finger let go: the menu takes taps.
    private(set) var settled = false

    /// The block lifted (`card`, the drag's own card in the text view): the
    /// menu comes after `restDelay` unless `cancel` comes first. The word at
    /// `point` is read now, while nothing is selected yet, and the menu is
    /// built and measured now, unseen, so that coming up it only moves.
    func arm(card: LiftedCard, at point: CGPoint) {
        dismiss(animated: false)
        source = card
        held = word(point)
        prepare()
        timer = Timer.scheduledTimer(withTimeInterval: Self.restDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.show() }
        }
    }

    /// The finger moved: no menu, the drag goes on.
    func cancel() {
        timer?.invalidate()
        timer = nil
        guard !settled else { return }
        dismiss(animated: shown)
    }

    /// The finger let go where it held: the menu stays and takes taps.
    func settle() {
        timer?.invalidate()
        timer = nil
        if !shown { show() }
        guard shown else { return }
        settled = true
        overlay?.isUserInteractionEnabled = true
        UIAccessibility.post(notification: .screenChanged, argument: menu?.view)
    }

    /// The whole menu over the page, clear until `show`.
    private func prepare() {
        guard let source, let window = source.window else { return }
        let overlay = UIView(frame: window.bounds)
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.isUserInteractionEnabled = false

        // The page behind goes soft, as under a system context menu. The
        // material is ready blurred and only fades: a blur whose radius
        // animates is drawn again at every frame.
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
        blur.alpha = 0
        blur.frame = overlay.bounds
        blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let dim = UIView(frame: blur.bounds)
        dim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        dim.backgroundColor = Tokens.scrim.withAlphaComponent(0.12)
        blur.contentView.addSubview(dim)
        let tap = UITapGestureRecognizer(target: self, action: #selector(scrimTapped))
        blur.addGestureRecognizer(tap)
        blur.isAccessibilityElement = true
        blur.accessibilityLabel = "Close block menu"
        blur.accessibilityTraits = .button
        overlay.addSubview(blur)

        let host = UIHostingController(rootView: BlockHoldMenuView(word: held, close: { [weak self] in self?.close(keepSelection: $0) }))
        host.view.backgroundColor = .clear
        host.sizingOptions = []
        let width = min(BlockHoldMenuView.width, window.bounds.width - 2 * Tokens.screenMargin)
        let size = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        host.view.frame = place(CGSize(width: width, height: size.height), beside: source, in: window).menu
        host.view.alpha = 0
        overlay.addSubview(host.view)

        window.addSubview(overlay)
        self.overlay = overlay
        self.blur = blur
        self.menu = host
    }

    private func show() {
        timer = nil
        guard !shown, let source, let window = source.window, let overlay, let blur, let menu = menu?.view,
              let snapshot = source.snapshotView(afterScreenUpdates: false) else { return dismiss(animated: false) }
        shown = true
        overlay.accessibilityViewIsModal = true

        // The lifted block, where it sits on the page, above the blur.
        let start = source.convert(source.bounds, to: window)
        snapshot.frame = start
        snapshot.isUserInteractionEnabled = false
        snapshot.layer.shadowColor = UIColor.black.cgColor
        snapshot.layer.shadowOpacity = 0.18
        snapshot.layer.shadowRadius = 20
        snapshot.layer.shadowOffset = CGSize(width: 0, height: 10)
        snapshot.layer.shadowPath = source.outline
        snapshot.accessibilityElementsHidden = true
        overlay.insertSubview(snapshot, belowSubview: menu)

        let end = place(menu.bounds.size, beside: source, in: window)
        menu.frame = end.menu
        card = snapshot

        Haptics.impact(.light)
        let reduce = ReduceMotion.isOn
        menu.transform = reduce ? .identity : CGAffineTransform(scaleX: 0.92, y: 0.92)
        UIView.koreAnimate(springDuration: 0.32, bounce: 0.18) {
            blur.alpha = 1
            snapshot.frame = end.card
            menu.alpha = 1
            menu.transform = .identity
        }
    }

    private func place(_ menu: CGSize, beside source: UIView, in window: UIWindow) -> (card: CGRect, menu: CGRect) {
        Self.place(card: source.convert(source.bounds, to: window), menu: menu, in: window.bounds.inset(by: window.safeAreaInsets))
    }

    /// Where the menu goes: under the block when it fits, else over it,
    /// else at the bottom with the block lifted just above it.
    static func place(card: CGRect, menu: CGSize, in safe: CGRect) -> (card: CGRect, menu: CGRect) {
        let gap = Tokens.space2
        let x = min(max(card.minX + Tokens.space2, safe.minX + Tokens.screenMargin), safe.maxX - Tokens.screenMargin - menu.width)
        if card.maxY + gap + menu.height <= safe.maxY {
            return (card, CGRect(x: x, y: card.maxY + gap, width: menu.width, height: menu.height))
        }
        if card.minY - gap - menu.height >= safe.minY {
            return (card, CGRect(x: x, y: card.minY - gap - menu.height, width: menu.width, height: menu.height))
        }
        let menuY = max(safe.minY, safe.maxY - menu.height)
        var lifted = card
        lifted.origin.y = max(safe.minY, menuY - gap - card.height)
        return (lifted, CGRect(x: x, y: menuY, width: menu.width, height: menu.height))
    }

    @objc private func scrimTapped() { close(keepSelection: false) }

    private func close(keepSelection: Bool) {
        if !keepSelection { BlockSelectionModel.shared.owner?.clear() }
        dismiss(animated: true)
    }

    private func dismiss(animated: Bool) {
        timer?.invalidate()
        timer = nil
        guard let overlay else { shown = false; settled = false; return }
        let (blur, menu, card) = (self.blur, self.menu, self.card)
        self.overlay = nil
        self.blur = nil
        self.menu = nil
        self.card = nil
        shown = false
        settled = false
        guard animated else { overlay.removeFromSuperview(); return }
        overlay.isUserInteractionEnabled = false
        UIView.koreAnimate(springDuration: 0.25, bounce: 0, animations: {
            blur?.alpha = 0
            menu?.view.alpha = 0
            card?.alpha = 0
        }, completion: { _ in overlay.removeFromSuperview() })
    }
}

/// The menu itself: the held word's link, the four steps as tiles, then the
/// action bar's verbs in the bar's order (`BlockVerb`), and Delete in a card
/// of its own, as the bar keeps it in a segment of its own (Mario 2026-12-21).
struct BlockHoldMenuView: View {
    static let width: CGFloat = 256
    let word: BlockHoldMenu.Word?
    /// Closes the menu; true keeps the block selected (its bar stays).
    let close: (Bool) -> Void
    @State private var model = BlockSelectionModel.shared

    var body: some View {
        let state = model.state
        VStack(spacing: Tokens.space2) {
            VStack(spacing: Tokens.space1) {
                if let word {
                    row("Link \u{201C}\(word.text)\u{201D}", "WikiLink", id: "Link word") { _ in
                        close(false)
                        word.link()
                    }
                }
                HStack(spacing: Tokens.space1) {
                    tile("Move up", "ArrowUp", enabled: state.canMoveUp) { $0.move(up: true) }
                    tile("Move down", "ArrowDown", enabled: state.canMoveDown) { $0.move(up: false) }
                    tile("Outdent", "IndentDecrease", enabled: state.canOutdent) { $0.indent(-1) }
                    tile("Indent", "IndentIncrease", enabled: state.canIndent) { $0.indent(1) }
                }
                ForEach(BlockVerb.bar(state) + BlockVerb.more(state), id: \.self) { verb in row(verb, state) }
            }
            .floatingMenuCard(width: Self.width)
            row(.delete, state)
                .floatingMenuCard(width: Self.width)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("block-hold-menu")
    }

    /// Opens one of the action bar's sheets over the selected block.
    private func sheet(_ sheet: BlockActionBar.Sheet) {
        close(true)
        model.sheet = sheet
    }

    private func run(_ action: @MainActor (BlockSelector) -> Void) {
        guard let selector = model.owner else { return }
        Haptics.selection()
        action(selector)
    }

    private func tile(_ title: String, _ icon: String, enabled: Bool, action: @escaping @MainActor (BlockSelector) -> Void) -> some View {
        Button {
            // A step keeps the block selected: its bar takes the next steps.
            run {
                action($0)
                close(true)
            }
        } label: {
            KoreIcon(name: icon, size: 18)
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .frame(maxWidth: .infinity, minHeight: KoreLayout.target)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
        .accessibilityLabel(title)
    }

    private func row(_ verb: BlockVerb, _ state: BlockSelectionModel.State) -> some View {
        let title = verb.title(state)
        return row(title, verb.icon(state), id: title, enabled: verb.enabled(state), danger: verb.danger) { selector in
            switch verb.effect {
            case .sheet(let asked): sheet(asked)
            case .act(let closesFirst, let keepsSelection, let action):
                if closesFirst { close(keepsSelection) }
                action(selector)
                if !closesFirst { close(keepsSelection) }
            }
        }
    }

    private func row(_ title: String, _ icon: String, id: String, enabled: Bool = true, danger: Bool = false, action: @escaping @MainActor (BlockSelector) -> Void) -> some View {
        Button(title) { run(action) }
            .buttonStyle(FloatingMenuRowStyle(title: title, icon: icon, danger: danger))
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.3)
            .accessibilityIdentifier("block-menu-\(id)")
    }
}
