import SwiftUI

/// Kore's dialog on Mac, as Tauri's Dialog (components/ui/dialog.tsx): a card
/// over the whole window, which stays readable under a light scrim and a
/// soft focus, appearing in place (fade, 95 → 100%). Every dialog of the app
/// goes through it, from any page, so they all look and move the same; the
/// system sheet that drops from the title bar is never used.
struct KoreDialogItem: Identifiable {
    let id: UUID
    let view: AnyView
    let close: () -> Void
    let guardian: KoreDialogGuard

    init(id: UUID, guardian: KoreDialogGuard, close: @escaping () -> Void, content: some View) {
        self.id = id
        self.guardian = guardian
        self.close = close
        view = AnyView(content.environment(\.koreDismiss, KoreDismiss(action: close)).environment(\.koreDialogGuard, guardian))
    }

    /// The backdrop, Escape: closes unless the dialog holds edits it asks about first.
    func requestClose() {
        if guardian.shouldClose?() ?? true { close() }
    }
}

/// What a dialog says before it is put away from outside (the backdrop,
/// Escape): Tauri's useDiscardGuard. A dialog with unsaved edits sets
/// `shouldClose` to ask first and answer false.
final class KoreDialogGuard {
    var shouldClose: (() -> Bool)?
}

/// Puts the dialog away; what `dismiss` is to a system sheet.
struct KoreDismiss {
    var action: () -> Void = {}
    func callAsFunction() { action() }
}

extension EnvironmentValues {
    @Entry var koreDismiss = KoreDismiss()
    @Entry var koreDialogGuard = KoreDialogGuard()
}

extension View {
    /// Shows `content` as a Kore dialog while `isPresented` is true.
    func koreDialog<D: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> D) -> some View {
        modifier(KoreDialogPresenter(shown: isPresented.wrappedValue, close: { isPresented.wrappedValue = false }, content: content))
    }

    /// Shows a Kore dialog for `item` while it is set.
    func koreDialog<Item: Identifiable, D: View>(item: Binding<Item?>, @ViewBuilder content: @escaping (Item) -> D) -> some View {
        modifier(KoreDialogPresenter(shown: item.wrappedValue != nil, key: item.wrappedValue.map { AnyHashable($0.id) }, close: { item.wrappedValue = nil },
                                     content: { if let value = item.wrappedValue { content(value) } }))
    }
}

private struct KoreDialogPresenter<D: View>: ViewModifier {
    let shown: Bool
    var key: AnyHashable? = nil
    let close: () -> Void
    @ViewBuilder let content: () -> D
    @Environment(MacSession.self) private var session
    @State private var id = UUID()
    @State private var guardian = KoreDialogGuard()

    func body(content view: Content) -> some View {
        view
            .onChange(of: shown, initial: true) { _, _ in sync() }
            .onChange(of: key) { _, _ in sync() }
            .onDisappear { if session.dialog?.id == id { session.dialog = nil } }
    }

    private func sync() {
        if shown {
            withAnimation(MacTokens.smooth) { session.dialog = KoreDialogItem(id: id, guardian: guardian, close: close, content: content()) }
        } else if session.dialog?.id == id {
            withAnimation(MacTokens.smooth) { session.dialog = nil }
        }
    }
}

/// What sits between the window and a card over it (Settings, a dialog):
/// Tauri's bg-scrim/25 (50 in dark) with backdrop-blur-sm. The soft focus is
/// the system's own material at part strength, composited by the window
/// server; the window's content is never blurred by SwiftUI frame by frame.
struct KoreBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).opacity(0.5)
            MacTokens.scrim.opacity(scheme == .dark ? 0.5 : 0.25)
        }
    }
}

extension EnvironmentValues {
    /// Whether the dialog drawn here is on screen, false while it comes and goes.
    @Entry var koreDialogShown = true
}

/// How a dialog comes and goes: the layer is told which way it is heading,
/// so the scrim fades while the card settles into place and sinks back out
/// of it. The same spring carries both ways, and turns around mid-flight.
struct KoreDialogTransition: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content.environment(\.koreDialogShown, phase.isIdentity)
    }
}

/// The card a dialog is drawn on.
struct KoreDialogSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(MacTokens.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(MacTokens.textMuted.opacity(0.16), lineWidth: 1).allowsHitTesting(false))
            .shadow(color: .black.opacity(0.18), radius: 28, y: 12)
    }
}

/// The window-wide layer that draws the open dialog (MainWindow).
struct KoreDialogLayer: View {
    let item: KoreDialogItem
    @Environment(\.koreDialogShown) private var shown

    var body: some View {
        ZStack {
            KoreBackdrop()
                .opacity(shown ? 1 : 0)
                .contentShape(Rectangle())
                .onTapGesture { item.requestClose() }
            item.view
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("kore.dialog")
                .modifier(KoreDialogSurface())
                .padding(32)
                .scaleEffect(shown || MacTokens.reduceMotion ? 1 : 0.95)
                .opacity(shown ? 1 : 0)
        }
        .ignoresSafeArea()
        .background {
            Button("Close") { item.requestClose() }.keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
        }
    }
}
