import SwiftUI

/// One line at the foot of a page that needs an answer, with its choices.
struct NoticeBar<Choices: View>: View {
    let icon: String
    let text: String
    @ViewBuilder let choices: () -> Choices

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            KoreIcon(name: icon, size: 16).foregroundStyle(MacTokens.accent)
            Text(text)
                .font(MacTokens.font(MacTokens.textSm, .medium))
                .foregroundStyle(MacTokens.text)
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
        .transition(.offset(y: MacTokens.space6).combined(with: .opacity))
        .accessibilityElement(children: .contain)
    }
}

struct NoticeButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button { withAnimation(MacTokens.snappy, action) } label: {
            Text(title)
                .font(MacTokens.font(MacTokens.textSm, .semibold))
                .foregroundStyle(MacTokens.text)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, MacTokens.space3)
                .frame(height: 28)
                .background(Capsule().fill(MacTokens.surface))
        }
        .buttonStyle(.korePlain)
    }
}
