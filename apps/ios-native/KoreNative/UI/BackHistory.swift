import SwiftUI

/// The note's back button (Tauri iPhone's): a tap goes back one screen, a
/// long press lists every screen behind it, nearest first, and picking one
/// goes straight there. The screens and their names are the navigation
/// stack's own, read from UIKit as the menu opens.
struct BackHistoryButton: View {
    @Environment(\.dismiss) private var dismiss
    @State private var probe = StackProbe()
    @State private var behind: [(id: ObjectIdentifier, title: String)] = []

    var body: some View {
        Menu {
            ForEach(behind, id: \.id) { entry in
                Button(entry.title) { probe.pop(to: entry.id) }
            }
        } label: {
            // The bar draws the round glass around a bare icon, as on ⋯; a
            // label with a width of its own comes out a wide capsule.
            KoreIcon(name: "ChevronLeft")
                .foregroundStyle(Color(token: Tokens.text))
        } primaryAction: {
            dismiss()
        }
        .onAppear { behind = probe.behind() }
        // Refreshed just before a long press can open it.
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.15).onEnded { _ in behind = probe.behind() })
        // On appear the button is not in the window yet, so the stack reads
        // empty, and an empty menu never opens: read it again once it is.
        .background(StackProbeView(probe: probe) { behind = probe.behind() }.frame(width: 0, height: 0))
        .accessibilityLabel("Back")
        .accessibilityHint(behind.count > 1 ? "Hold for the notes behind" : "")
        .accessibilityIdentifier("back-history")
    }
}

/// Finds the navigation controller the button sits in.
@MainActor final class StackProbe {
    weak var view: UIView?

    private var nav: UINavigationController? {
        var responder: UIResponder? = view
        while let r = responder {
            if let nav = r as? UINavigationController { return nav }
            responder = r.next
        }
        return nil
    }

    /// The screens under the top one, nearest first, each by its title.
    func behind() -> [(id: ObjectIdentifier, title: String)] {
        guard let stack = nav?.viewControllers, stack.count > 1 else { return [] }
        return stack.dropLast().reversed().map { vc in
            let title = vc.navigationItem.title ?? vc.title ?? ""
            return (ObjectIdentifier(vc), title.isEmpty ? "Back" : title)
        }
    }

    func pop(to id: ObjectIdentifier) {
        guard let nav, let target = nav.viewControllers.first(where: { ObjectIdentifier($0) == id }) else { return }
        nav.popToViewController(target, animated: true)
    }
}

private struct StackProbeView: UIViewRepresentable {
    let probe: StackProbe
    let onWindow: () -> Void
    func makeUIView(context: Context) -> WindowView {
        let view = WindowView()
        view.isUserInteractionEnabled = false
        view.onWindow = onWindow
        probe.view = view
        return view
    }
    func updateUIView(_ view: WindowView, context: Context) { view.onWindow = onWindow }

    final class WindowView: UIView {
        var onWindow: (() -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in self?.onWindow?() }
        }
    }
}
