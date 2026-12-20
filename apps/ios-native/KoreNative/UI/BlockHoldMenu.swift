import SwiftUI
import UIKit

/// Hold a block still and its menu comes up beside it (UX pass 2026-12-20,
/// Mario: "tocco lungo fermo = menu del blocco, muovi = trascini"): the page
/// blurs, the block floats above it as the lifted card, and the menu offers
/// the Mac's block verbs in the Mac's order. Move the finger instead and the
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

    private var overlay: UIView?
    private var blur: UIVisualEffectView?
    private var card: UIView?
    private var menu: UIHostingController<BlockHoldMenuView>?
    private var timer: Timer?
    private weak var source: UIView?
    private(set) var shown = false
    /// The finger let go: the menu takes taps.
    private(set) var settled = false

    /// The block lifted (`card`, the drag's own card in the text view): the
    /// menu comes after `restDelay` unless `cancel` comes first.
    func arm(card: UIView) {
        dismiss(animated: false)
        source = card
        timer = Timer.scheduledTimer(withTimeInterval: Self.restDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.show() }
        }
    }

    /// The finger moved: no menu, the drag goes on.
    func cancel() {
        timer?.invalidate()
        timer = nil
        guard shown, !settled else { return }
        dismiss(animated: true)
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

    /// Whether a menu is up or coming.
    var armed: Bool { timer != nil || shown }

    private func show() {
        timer = nil
        guard !shown, let source, let window = source.window, let snapshot = source.snapshotView(afterScreenUpdates: false) else { return }
        shown = true
        let overlay = UIView(frame: window.bounds)
        overlay.isUserInteractionEnabled = false
        overlay.accessibilityViewIsModal = true

        // The page behind goes soft, as under a system context menu.
        let blur = UIVisualEffectView(effect: nil)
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

        // The lifted block, where it sits on the page, above the blur.
        let start = source.convert(source.bounds, to: window)
        snapshot.frame = start
        snapshot.isUserInteractionEnabled = false
        snapshot.layer.shadowColor = UIColor.black.cgColor
        snapshot.layer.shadowOpacity = 0.18
        snapshot.layer.shadowRadius = 20
        snapshot.layer.shadowOffset = CGSize(width: 0, height: 10)
        snapshot.accessibilityElementsHidden = true
        overlay.addSubview(snapshot)

        let host = UIHostingController(rootView: BlockHoldMenuView(close: { [weak self] in self?.close(keepSelection: $0) }))
        host.view.backgroundColor = .clear
        host.sizingOptions = []
        let width = min(BlockHoldMenuView.width, window.bounds.width - 2 * Tokens.screenMargin)
        let size = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        let place = Self.place(card: start, menu: CGSize(width: width, height: size.height), in: window.bounds.inset(by: window.safeAreaInsets))
        host.view.frame = place.menu
        overlay.addSubview(host.view)

        window.addSubview(overlay)
        self.overlay = overlay
        self.blur = blur
        self.card = snapshot
        self.menu = host

        Haptics.impact(.light)
        let reduce = UIAccessibility.isReduceMotionEnabled
        host.view.alpha = 0
        host.view.transform = reduce ? .identity : CGAffineTransform(scaleX: 0.92, y: 0.92)
        UIView.animate(springDuration: 0.32, bounce: 0.18) {
            blur.effect = UIBlurEffect(style: .systemUltraThinMaterial)
            snapshot.frame = place.card
            host.view.alpha = 1
            host.view.transform = .identity
        }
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
        UIView.animate(springDuration: 0.25, bounce: 0, animations: {
            blur?.effect = nil
            blur?.contentView.alpha = 0
            menu?.view.alpha = 0
            card?.alpha = 0
        }, completion: { _ in overlay.removeFromSuperview() })
    }
}

/// The menu itself: the four steps as tiles, then the verbs, Delete last in red.
struct BlockHoldMenuView: View {
    static let width: CGFloat = 256
    /// Closes the menu; true keeps the block selected (its bar stays).
    let close: (Bool) -> Void
    @State private var model = BlockSelectionModel.shared

    var body: some View {
        let state = model.state
        VStack(spacing: Tokens.space1) {
            HStack(spacing: Tokens.space1) {
                tile("Move up", "ArrowUp", enabled: state.canMoveUp) { $0.move(up: true) }
                tile("Move down", "ArrowDown", enabled: state.canMoveDown) { $0.move(up: false) }
                tile("Outdent", "IndentDecrease", enabled: state.canOutdent) { $0.indent(-1) }
                tile("Indent", "IndentIncrease", enabled: state.canIndent) { $0.indent(1) }
            }
            row("Turn into", "Replace") { _ in sheet(.turn) }
            row("Move to note", "FolderMove") { _ in sheet(.move) }
            row("Date", "CalendarClock", enabled: !state.hasPage) { _ in sheet(.date) }
            row(state.isPage ? "Open" : "Zoom", state.isPage ? "Note" : "Locate") { selector in close(true); selector.zoom() }
            row("Ask AI", "Sparkles") { selector in close(true); selector.askAI() }
            row("Duplicate", "Layers") { selector in selector.duplicate(); close(false) }
            row("Copy link", "Link") { selector in selector.copyLink(); close(false) }
            row("Delete", "Trash", danger: true) { selector in close(true); selector.remove() }
        }
        .padding(Tokens.space1 + 2)
        .frame(width: Self.width)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(token: Tokens.surface)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color(token: Tokens.border), lineWidth: 1))
        .shadow(color: Color(token: Tokens.scrim).opacity(0.22), radius: 20, y: 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("block-hold-menu")
    }

    /// Opens one of the action bar's sheets over the selected block.
    private func sheet(_ sheet: BlockActionBar.Sheet) {
        close(true)
        model.sheetRequest = sheet
    }

    private func run(_ action: (BlockSelector) -> Void) {
        // The hold selects its block as the card settles: a tap that comes
        // first waits for nothing and does nothing.
        guard let selector = model.owner else { return }
        Haptics.selection()
        action(selector)
    }

    private func tile(_ title: String, _ icon: String, enabled: Bool, action: @escaping (BlockSelector) -> Void) -> some View {
        Button {
            // A step keeps the block selected: its bar takes the next steps.
            run(action)
            close(true)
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

    private func row(_ title: String, _ icon: String, enabled: Bool = true, danger: Bool = false, action: @escaping (BlockSelector) -> Void) -> some View {
        Button { run(action) } label: {
            HStack(spacing: Tokens.space3) {
                KoreIcon(name: icon, size: 18)
                    .foregroundStyle(Color(token: danger ? Tokens.destructive : Tokens.textSecondary))
                Text(title)
                    .font(.kore(.control))
                    .foregroundStyle(Color(token: danger ? Tokens.destructive : Tokens.text))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Tokens.space3)
            .frame(minHeight: KoreLayout.target)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(BlockHoldRowStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
        .accessibilityIdentifier("block-menu-\(title)")
    }
}

/// A menu row pressed: one step up the surface ramp, never a colour.
private struct BlockHoldRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(token: configuration.isPressed ? Tokens.surfaceHover : .clear)))
    }
}
