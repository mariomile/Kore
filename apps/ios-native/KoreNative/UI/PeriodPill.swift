import SwiftUI

/// ‹ This week ›: one 44 pt capsule that steps a page by its period. The
/// words jump back to the current one, quiet when already there.
struct PeriodPill: View {
    let label: String
    let atCurrent: Bool
    let previous: String
    let next: String
    /// -1 or 1 steps, 0 goes to the current period.
    let go: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            step("ChevronLeft", previous, -1)
            Button { go(0) } label: {
                Text(label)
                    .font(.kore(.control))
                    .foregroundStyle(Color(token: atCurrent ? Tokens.textSecondary : Tokens.text))
                    .lineLimit(1)
                    .fixedSize()
                    // One width for "This month" and "Nov": the chevrons stay under the finger.
                    .frame(minWidth: 80)
                    .padding(.horizontal, 2)
                    .frame(minHeight: KoreLayout.target)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(atCurrent)
            step("ChevronRight", next, 1)
        }
        .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
    }

    private func step(_ icon: String, _ name: String, _ delta: Int) -> some View {
        Button { go(delta) } label: {
            KoreIcon(name: icon, size: 16)
                .foregroundStyle(Color(token: Tokens.text))
                .frame(width: 40, height: KoreLayout.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }
}
