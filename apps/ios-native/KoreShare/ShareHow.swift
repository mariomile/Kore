import SwiftUI

/// The "How" chips under a shared link.
struct ShareHow: View {
    let model: ShareModel
    let url: URL

    var body: some View {
        let kind = ShareLook.Kind.of(url)
        VStack(alignment: .leading, spacing: Tokens.space2) {
            Text("How")
                .font(.kore(.secondary, .medium))
                .foregroundStyle(Color(token: Tokens.textMuted))
                .padding(.horizontal, Tokens.space2)
            HStack(spacing: Tokens.space2) {
                ForEach(kind.looks(quoting: model.page?.quotable != nil, inFolder: model.destination == .new), id: \.self) { look in
                    let active = model.look == look
                    Button {
                        model.look = look
                        ShareLook.remember(look, for: kind, inFolder: model.destination == .new)
                    } label: {
                        Text(look.label(for: kind))
                            .font(.kore(.control, .medium))
                            .foregroundStyle(Color(token: active ? Tokens.accent : Tokens.text))
                            .padding(.horizontal, Tokens.space4)
                            .frame(height: 36)
                            .background(Capsule().fill(active ? Color(token: Tokens.accent).opacity(0.15) : Color(token: Tokens.surface)))
                            .frame(minHeight: 44)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .accessibilityIdentifier("share-how-\(look.rawValue)")
                }
            }
        }
    }
}
