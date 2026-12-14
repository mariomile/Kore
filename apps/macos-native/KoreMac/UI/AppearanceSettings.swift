import SwiftUI

/// Settings > Appearance (Tauri's appearance-section.tsx): the theme style,
/// the colour scheme, the accent and the text size, in one section. Every
/// change shows at once, in every open window.
struct AppearanceSettings: View {
    @AppStorage(MacAppearance.themeKey) private var theme = KoreTheme.system.rawValue
    @AppStorage(MacAppearance.accentKey) private var accent = KoreAccent.indigo.rawValue
    @AppStorage(MacAppearance.textSizeKey) private var textSize = NoteTextSize.medium.rawValue
    @AppStorage(MacGlass.key) private var glass = false
    @AppStorage(UITextSize.key) private var uiText = UITextSize.default.rawValue
    @AppStorage(ChatTextSize.key) private var chatText = ChatTextSize.medium.rawValue
    @AppStorage(UIDensity.key) private var density = UIDensity.default.rawValue
    @AppStorage(UICorners.key) private var corners = UICorners.default.rawValue
    @AppStorage(MacAppearance.hapticsKey) private var haptics = true

    private func row<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            Text(title).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.textSecondary)
            content()
        }
    }

    var body: some View {
        SettingsSection("Appearance") {
            SettingsField("Theme", "Changes Kore’s surfaces and materials as one coherent style.") {
                StyleCards(glass: $glass)
            }
            SettingsField("Color scheme", "System follows your Mac’s appearance.") {
                OptionCards(KoreTheme.allCases, selected: Binding(get: { theme }, set: {
                    theme = $0
                    MacAppearance.applyTheme()
                }), columns: 4, label: \.label, icon: { $0.icon })
            }
            SettingsField("Accent color", "The highlight color for buttons, selection, and today’s date.") {
                AccentGrid(selected: accent) {
                    accent = $0.rawValue
                    MacAppearance.changed()
                }
            }
            SettingsField("Text size", "How big type renders: the interface, the note editor, and the AI chat each get their own step.") {
                VStack(alignment: .leading, spacing: MacTokens.space3) {
                    row("Interface") {
                        OptionCards(UITextSize.allCases, selected: Binding(get: { uiText }, set: {
                            uiText = $0
                            MacAppearance.scaleChanged()
                        }), columns: 3, label: \.label)
                    }
                    row("Notes") {
                        OptionCards(NoteTextSize.allCases, selected: Binding(get: { textSize }, set: {
                            textSize = $0
                            MacAppearance.changed()
                        }), columns: 3, label: \.label)
                    }
                    row("Chat") {
                        OptionCards(ChatTextSize.allCases, selected: Binding(get: { chatText }, set: {
                            chatText = $0
                            MacAppearance.scaleChanged()
                        }), columns: 3, label: \.label)
                    }
                }
            }
            SettingsField("Density", "How tightly rows are packed in the sidebar.") {
                OptionCards(UIDensity.allCases, selected: Binding(get: { density }, set: {
                    density = $0
                    MacAppearance.scaleChanged()
                }), columns: 3, label: \.label)
            }
            SettingsField("Corners", "How round cards, rows and buttons are.") {
                OptionCards(UICorners.allCases, selected: Binding(get: { corners }, set: {
                    corners = $0
                    MacAppearance.scaleChanged()
                }), columns: 4, label: \.label)
            }
            SettingsSwitch("Haptic feedback", "Trackpad knocks when a switch flips. Needs a Force Touch trackpad.", isOn: $haptics)
        }
    }
}

/// Default or Liquid Glass, each card with a small picture of its shape.
private struct StyleCards: View {
    @Binding var glass: Bool

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            card(lit: !glass, label: "Default") {
                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 2).fill(.primary.opacity(0.3)).frame(width: 12)
                    RoundedRectangle(cornerRadius: 2).fill(.primary.opacity(0.15))
                }
                .padding(4)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary, lineWidth: 1))
            } action: { glass = false }
            card(lit: glass, label: "Liquid Glass") {
                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 6).fill(.primary.opacity(0.25)).frame(width: 12)
                    RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.4), lineWidth: 1)
                }
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 10).fill(LinearGradient(colors: [.primary.opacity(0.25), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary, lineWidth: 1))
            } action: { glass = true }
        }
    }

    private func card<Preview: View>(lit: Bool, label: String, @ViewBuilder preview: () -> Preview, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                preview().frame(width: 56, height: 32)
                Text(label).font(MacTokens.font(MacTokens.textXs, .medium))
            }
            .foregroundStyle(lit ? MacTokens.accentSoftText : MacTokens.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(lit ? MacTokens.accentSoft : MacTokens.surface))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(lit ? MacTokens.accent.opacity(0.7) : MacTokens.textMuted.opacity(0.18), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(lit ? .isSelected : [])
        .animation(MacTokens.swift, value: lit)
    }
}

/// Kore's sixteen accents as round swatches; the chosen one wears a ring.
private struct AccentGrid: View {
    let selected: String
    let pick: (KoreAccent) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 12), count: 16), alignment: .leading, spacing: 10) {
            ForEach(KoreAccent.allCases) { accent in
                Swatch(accent: accent, lit: accent.rawValue == selected) { pick(accent) }
            }
        }
        .padding(.vertical, 4)
    }

    private struct Swatch: View {
        let accent: KoreAccent
        let lit: Bool
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                Circle()
                    .fill(accent.swatch)
                    .frame(width: 20, height: 20)
                    .padding(3)
                    .overlay(Circle().strokeBorder(lit ? accent.swatch : hovering ? MacTokens.textMuted.opacity(0.4) : .clear, lineWidth: 2))
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(accent.label)
            .accessibilityLabel(accent.label)
            .accessibilityAddTraits(lit ? .isSelected : [])
            .animation(MacTokens.swift, value: lit)
        }
    }
}
