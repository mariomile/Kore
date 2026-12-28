import SwiftUI

/// One line at the foot of a page that needs an answer, with its choices.
struct NoticeBar<Choices: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let choices: () -> Choices

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(MacTokens.headline).foregroundStyle(MacTokens.text)
                Text(detail).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: MacTokens.space2)
            choices()
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.vertical, MacTokens.space3)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceHover))
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surface))
        .panelWidth(upTo: 720)
        .padding(MacTokens.space4)
        .transition(MacTokens.reduceMotion ? .opacity : .offset(y: MacTokens.space6).combined(with: .opacity))
        .accessibilityElement(children: .contain)
    }
}

struct NoticeButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        SettingsButton(title: title) { withAnimation(MacTokens.snappy, action) }
    }
}
