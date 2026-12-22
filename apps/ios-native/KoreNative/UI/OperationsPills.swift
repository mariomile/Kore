import SwiftUI

/// Failed note operations, told once and quietly (Tauri's operations store and
/// mobile/operations-pill.tsx). A move, a delete or a refused write rolls the
/// screen back; without a line the note just seems to ignore you. Each entry
/// lingers a few seconds and a tap dismisses it early.
@MainActor @Observable
final class Operations {
    static let shared = Operations()

    struct Item: Identifiable, Equatable {
        let id: Int
        let label: String
        let message: String?
        /// Red for a failure, amber for a caveat.
        let failed: Bool

        /// The pill's line: the label, then what went wrong.
        var text: String { Operations.line(label, message) }
    }

    private(set) var items: [Item] = []
    private var nextID = 1
    /// Long enough to read, as in Tauri.
    static let linger: Duration = .seconds(8)

    nonisolated static func line(_ label: String, _ message: String?) -> String {
        guard let message, !message.isEmpty else { return label }
        return "\(label): \(message)"
    }

    func fail(_ label: String, _ message: String? = nil) { add(label, message, failed: true) }
    func warn(_ label: String, _ message: String? = nil) { add(label, message, failed: false) }

    func dismiss(_ id: Int) {
        withAnimation(.koreSnappy) { items.removeAll { $0.id == id } }
    }

    private func add(_ label: String, _ message: String?, failed: Bool) {
        let id = nextID
        nextID += 1
        withAnimation(.koreSnappy) {
            // The same line again takes the place of the one still up.
            items.removeAll { $0.label == label && $0.message == message && $0.failed == failed }
            items.append(Item(id: id, label: label, message: message, failed: failed))
        }
        Task { [weak self] in
            try? await Task.sleep(for: Self.linger)
            self?.dismiss(id)
        }
    }
}

/// The pills above the tab bar (mobile/operations-pill.tsx): one per entry,
/// newest last. Nothing while the queue is empty.
struct OperationsPills: View {
    @State private var operations = Operations.shared

    var body: some View {
        VStack(spacing: Tokens.space2) {
            ForEach(operations.items) { item in
                Button { operations.dismiss(item.id) } label: {
                    HStack(spacing: Tokens.space2) {
                        Circle()
                            .fill(Color(token: item.failed ? Tokens.destructive : Tokens.warning))
                            .frame(width: 6, height: 6)
                        Text(item.text)
                            .font(.inter(13, .medium))
                            .foregroundStyle(Color(token: Tokens.text))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(.horizontal, Tokens.space3)
                    .padding(.vertical, Tokens.space2)
                    .frame(minHeight: 36)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .padding(.horizontal, Tokens.space4)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .transition(.scale(scale: 0.9).combined(with: .opacity))
                .accessibilityIdentifier("operation-pill")
                .accessibilityHint("Dismisses this message")
            }
        }
    }
}
