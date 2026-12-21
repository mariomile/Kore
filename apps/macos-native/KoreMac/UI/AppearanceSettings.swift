import SwiftUI

/// Settings > Appearance (Tauri's appearance-section.tsx): the theme style,
/// the colour scheme, the accent and the text size, in one section. Every
/// change shows at once, in every open window.
struct AppearanceSettings: View {
    @AppStorage(MacAppearance.themeKey) private var theme = KoreTheme.system.rawValue
    @AppStorage(MacAppearance.accentKey) private var accent = KoreAccent.indigo.rawValue
    @AppStorage(MacAppearance.customAccentKey) private var customAccent = MacAppearance.customAccentDefault
    @AppStorage(MacAppearance.textSizeKey) private var textSize = NoteTextSize.medium.rawValue
    @AppStorage(MacLook.key) private var look = MacLook.standard
    @AppStorage(GlassIntensity.key) private var glassIntensity = GlassIntensity.regular.rawValue
    @AppStorage(UITextSize.key) private var uiText = UITextSize.default.rawValue
    @AppStorage(ChatTextSize.key) private var chatText = ChatTextSize.medium.rawValue
    @AppStorage(UIDensity.key) private var density = UIDensity.default.rawValue
    @AppStorage(UICorners.key) private var corners = UICorners.default.rawValue
    @AppStorage(MacAppearance.hapticsKey) private var haptics = true

    @Environment(MacSession.self) private var session
    @Environment(\.colorScheme) private var scheme

    /// The scheme in use, for the style cards' pictures.
    private var current: KoreTheme { KoreTheme(rawValue: theme) ?? .system }
    private var currentDark: Bool { current.isDark ?? (scheme == .dark) }
    private var previewTheme: KoreTheme { current == .system ? (currentDark ? .dark : .light) : current }

    var body: some View {
        SettingsSection("Appearance") {
            SettingsField("Theme", "Changes Kore’s surfaces and materials as one coherent style.") {
                HStack(spacing: MacTokens.space3) {
                    ForEach(MacLook.allCases) { style in
                        PreviewCard(style.label, lit: look == style, action: { look = style }) {
                            SchemePreview(theme: previewTheme, dark: currentDark, look: style)
                        }
                    }
                    // Three cards on a five-column rhythm: they keep the scheme cards' width.
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                }
            }
            SettingsField("Color scheme", "System follows your Mac’s appearance.") {
                SchemeCards(selected: theme) {
                    theme = $0.rawValue
                    MacAppearance.applyTheme()
                }
            }
            SettingsField("Accent color", "The highlight color for buttons, selection, and today’s date.") {
                HStack(spacing: MacTokens.space3) {
                    AccentGrid(selected: accent) {
                        accent = $0.rawValue
                        MacAppearance.accentChanged()
                    }
                    if accent == KoreAccent.custom.rawValue {
                        // Tauri's colour well beside the swatches.
                        ColorPicker("Custom accent color", selection: Binding(get: {
                            Color(nsColor: AccentMix.color(customAccent) ?? .systemIndigo)
                        }, set: { picked in
                            customAccent = AccentMix.hex(NSColor(picked))
                            MacAppearance.accentChanged()
                        }), supportsOpacity: false)
                        .labelsHidden()
                        .help("Custom accent color")
                    }
                }
            }
        }
        SettingsSection("Text and layout") {
            LabeledRow("Interface text", "The sidebar, lists and menus.") {
                SegmentedPicker(UITextSize.allCases, selected: Binding(get: { uiText }, set: {
                    uiText = $0
                    MacAppearance.scaleChanged()
                }), label: \.label)
            }
            LabeledRow("Note text", "Prose in the editor; headings keep their steps above it.") {
                SegmentedPicker(NoteTextSize.allCases, selected: Binding(get: { textSize }, set: {
                    textSize = $0
                    MacAppearance.changed()
                }), label: \.label)
            }
            LabeledRow("Chat text", "Messages in Kore’s AI chat.") {
                SegmentedPicker(ChatTextSize.allCases, selected: Binding(get: { chatText }, set: {
                    chatText = $0
                    MacAppearance.scaleChanged()
                }), label: \.label)
            }
            LabeledRow("Density", "How tightly rows are packed in the sidebar.") {
                SegmentedPicker(UIDensity.allCases, selected: Binding(get: { density }, set: {
                    density = $0
                    MacAppearance.scaleChanged()
                }), label: \.label)
            }
            // Liquid Glass keeps the system's corners (Tauri hides Corners there too).
            if look != .liquidGlass {
                LabeledRow("Corners", look == .flat ? "Rounds controls, cards, and dialogs. Workspace panels stay square in Flat."
                                                    : "How round cards, rows and buttons are.") {
                    SegmentedPicker(UICorners.allCases, selected: Binding(get: { corners }, set: {
                        corners = $0
                        MacAppearance.scaleChanged()
                    }), label: \.label)
                }
            }
            if look == .liquidGlass {
                LabeledRow("Glass intensity", "How much of the desktop shows through the sidebar and the window's ground.") {
                    SegmentedPicker(GlassIntensity.allCases, selected: $glassIntensity, label: \.label)
                }
            }
        }
        SettingsSection("Window") {
            SettingsSwitch("Tabs in sidebar", "Show open tabs as a list in the sidebar and drop the tab bar, so pages use the full height. With the sidebar collapsed the bar comes back.",
                           isOn: Bindable(session).sidebarTabs)
            SettingsSwitch("Haptic feedback", "Trackpad knocks when a switch flips, a task is done or a column snaps back. Needs a Force Touch trackpad.", isOn: $haptics)
        }
    }
}

/// Kore's sixteen accents as round swatches; the chosen one wears a ring.
private struct AccentGrid: View {
    let selected: String
    let pick: (KoreAccent) -> Void

    var body: some View {
        // As many swatches as the pane fits, the rest on the next line: one
        // fixed row was wider than a small window's pane and pushed the whole
        // card past its frame.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 28, maximum: 28), spacing: 12)], alignment: .leading, spacing: 10) {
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
                    .fill(fill)
                    .frame(width: 20, height: 20)
                    .overlay { if lit { KoreIcon(name: "Check", size: 12).foregroundStyle(MacTokens.textOnAccent) } }
                    .padding(3)
                    .overlay(Circle().strokeBorder(lit ? accent.swatch : hovering ? MacTokens.textMuted.opacity(0.4) : .clear, lineWidth: 2).allowsHitTesting(false))
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(.korePlain)
            .onHover { hovering = $0 }
            .help(accent.label)
            .accessibilityLabel(accent.label)
            .accessibilityAddTraits(lit ? .isSelected : [])
            .animation(MacTokens.snappy, value: lit)
        }

        /// Custom shows a colour wheel until it is picked, then its colour.
        private var fill: AnyShapeStyle {
            accent == .custom && !lit
                ? AnyShapeStyle(AngularGradient(colors: [.red, .orange, .green, .blue, .purple, .red], center: .center))
                : AnyShapeStyle(accent.swatch)
        }
    }
}
