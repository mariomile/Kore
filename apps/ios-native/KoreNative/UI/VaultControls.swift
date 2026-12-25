import SwiftUI

/// The pieces the vault screens share: a name field, the one solid button, a
/// quiet text button and a notice, all in Kore's shapes (rounded fields,
/// pills, tone steps; no lines).

/// A single-line field on a tone step, with a small label above it.
struct VaultTextField: View {
    let label: String
    @Binding var text: String
    var prompt = ""
    var invalid = false
    var disabled = false
    var autocapitalize = true
    var secure = false
    var submit: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            Text(label)
                .font(.inter(13, .medium))
                .foregroundStyle(Color(token: Tokens.textSecondary))
            Group {
                if secure {
                    SecureField("", text: $text, prompt: Text(prompt).foregroundStyle(Color(token: Tokens.textMuted)))
                } else {
                    TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Color(token: Tokens.textMuted)))
                }
            }
            .font(.inter(16))
            .foregroundStyle(Color(token: Tokens.text))
            .textInputAutocapitalization(autocapitalize ? .words : .never)
            .autocorrectionDisabled(!autocapitalize)
            .submitLabel(.go)
            .onSubmit(submit)
            .disabled(disabled)
            .padding(.horizontal, Tokens.space4)
            .frame(minHeight: 48)
            .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
            .overlay {
                if invalid {
                    RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).strokeBorder(Color(token: Tokens.destructive), lineWidth: 1.5)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityLabel(label)
        }
    }
}

/// The one solid action of a screen: the accent pill.
struct VaultPrimaryButton: View {
    let title: String
    var icon: String?
    var busy = false
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.space2) {
                if busy {
                    ProgressView().tint(Color(token: Tokens.textOnAccent))
                } else if let icon {
                    KoreIcon(name: icon, size: 20)
                }
                Text(title).font(.inter(16, .semibold))
            }
            .foregroundStyle(Color(token: Tokens.textOnAccent))
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Capsule().fill(Color(token: Tokens.accentFill)))
            .opacity(disabled ? 0.4 : 1)
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(disabled || busy)
    }
}

/// A quiet button: an icon and words, no fill.
struct VaultQuietButton: View {
    let title: String
    let icon: String
    var disabled = false
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.space2) {
                if busy { ProgressView() } else { KoreIcon(name: icon, size: 20) }
                Text(title).font(.inter(15, .medium))
            }
            .foregroundStyle(Color(token: Tokens.textSecondary))
            .padding(.horizontal, Tokens.space4)
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(disabled || busy)
        .opacity(disabled ? 0.5 : 1)
    }
}

/// A short message in a rounded block: an error, or a question.
struct VaultNotice<Actions: View>: View {
    enum Tone { case error, warning, info }

    let tone: Tone
    let text: Text
    @ViewBuilder var actions: Actions

    private var ink: UIColor {
        switch tone {
        case .error: Tokens.destructive
        case .warning: Tokens.warning
        case .info: Tokens.textSecondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space3) {
            text.font(.inter(14)).foregroundStyle(Color(token: tone == .info ? Tokens.textSecondary : Tokens.text))
            actions
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Tokens.space4)
        .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: ink).opacity(tone == .info ? 0 : 0.12)))
        .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surfaceHover)).opacity(tone == .info ? 1 : 0))
        .accessibilityElement(children: .combine)
    }
}

extension VaultNotice where Actions == EmptyView {
    init(tone: Tone, _ message: String) {
        self.init(tone: tone, text: Text(message)) { EmptyView() }
    }
}
