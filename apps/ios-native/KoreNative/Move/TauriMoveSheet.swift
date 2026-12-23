import Contacts
import SwiftUI

/// "Bring in your old Kore": what the old iPhone app handed over, one line
/// per kind of thing, each with its check once it is in. It can't be closed
/// halfway; closed before starting, it is offered again at the next launch.
struct TauriMoveSheet: View {
    let move: TauriMove
    @Environment(VaultSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var height: CGFloat = 480

    private var running: Bool { move.phase == .running }

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: Tokens.space6) {
                header
                KoreCard { ForEach(move.lines, id: \.line) { row($0.line, $0.value) } }
                notice
                VaultPrimaryButton(title: action, disabled: running) {
                    if move.phase == .done { dismiss() } else { start() }
                }
                .accessibilityIdentifier("old-kore-action")
            }
            .padding(.horizontal, KoreLayout.margin)
            .padding(.top, Tokens.space6)
            .padding(.bottom, Tokens.space4)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color(token: Tokens.surfaceApp))
        .koreFittedDetent(height)
        .interactiveDismissDisabled(running)
        .animation(.koreSnappy, value: move.phase)
        .animation(.koreSnappy, value: move.finished)
        .onChange(of: running) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
    }

    // MARK: Words

    private var title: String {
        switch move.phase {
        case .offered, .failed: "Bring in your old Kore"
        case .running: "Bringing it in"
        case .done: "It’s all here"
        }
    }

    private var detail: String {
        switch move.phase {
        case .offered, .failed: "Everything the old app had goes into this one. What you already set up here stays as it is."
        case .running: "Keep Kore open until every line has its check."
        case .done: "Every line matches what the old app handed over. You can delete it."
        }
    }

    private var action: String {
        switch move.phase {
        case .offered, .running: "Bring it in"
        case .failed: "Try again"
        case .done: "Done"
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: Tokens.space2) {
            VStack(alignment: .leading, spacing: Tokens.space2) {
                Text(title).font(.kore(.title)).foregroundStyle(Color(token: Tokens.text))
                    .accessibilityAddTraits(.isHeader)
                Text(detail).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .contentTransition(.opacity)
            Spacer(minLength: 0)
            KoreIconButton(icon: "Close", label: "Close", kind: .content) { dismiss() }
                .disabled(running)
                .opacity(running ? 0 : 1)
        }
        .padding(.leading, Tokens.cardInset)
    }

    @ViewBuilder private var notice: some View {
        if case .failed(let message) = move.phase {
            VaultNotice(tone: .error, message).accessibilityIdentifier("old-kore-error")
        } else if move.phase == .done, !move.withoutKey.isEmpty {
            VaultNotice(tone: .warning, "The old app no longer had a key for \(move.withoutKey.formatted(.list(type: .and))). Add it again in Settings.")
        }
    }

    // MARK: Lines

    private func row(_ line: TauriMove.Line, _ value: String) -> some View {
        KoreRow(glyph: line.glyph, title: line.title, accessory: value.isEmpty ? .none : .value(value),
                trailingView: move.phase == .offered ? nil : AnyView(state(line)))
            .padding(.horizontal, Tokens.space3)
            .accessibilityElement(children: .combine)
            .accessibilityValue(move.finished.contains(line) ? "\(value) Done" : value)
    }

    private func state(_ line: TauriMove.Line) -> some View {
        ZStack {
            if move.finished.contains(line) {
                KoreIcon(name: "Check", size: 20).foregroundStyle(Color(token: Tokens.success))
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
            } else if running, line == move.lines.first(where: { !move.finished.contains($0.line) })?.line {
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: KoreLayout.glyphSlot)
    }

    // MARK: Running

    private func start() {
        Task {
            await move.run(in: session)
            guard move.phase == .done else { return Haptics.notify(.error) }
            Haptics.notify(.success)
            await askForWhatCameOn()
        }
    }

    /// iOS gives each app its own permissions: the ones the brought-in
    /// settings rely on are asked for here, once.
    private func askForWhatCameOn() async {
        if DatePrefs.taskReminders { await TaskReminders.requestIfNeeded() }
        if UserDefaults.standard.bool(forKey: ContactSuggestions.key), CNContactStore.authorizationStatus(for: .contacts) == .notDetermined {
            _ = try? await CNContactStore().requestAccess(for: .contacts)
        }
    }
}

private extension TauriMove.Line {
    var glyph: String {
        switch self {
        case .cloud: "Cloud"
        case .files: "Lock"
        case .chats: "Chat"
        case .settings: "Settings"
        case .keys: "Sym-key"
        }
    }

    var title: String {
        switch self {
        case .cloud: "Kore Cloud"
        case .files: "Notes only on this iPhone"
        case .chats: "Chats"
        case .settings: "Settings"
        case .keys: "Keys and sign-ins"
        }
    }
}
