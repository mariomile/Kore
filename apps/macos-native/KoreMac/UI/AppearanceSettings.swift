import SwiftUI

/// Settings > Appearance: the theme, the accent, the window's style, how
/// notes read and how the interface is sized. Every change shows at once, in
/// every open window.
struct AppearanceSettings: View {
    @AppStorage(MacAppearance.themeKey) private var theme = KoreTheme.system.rawValue
    @AppStorage(MacAppearance.accentKey) private var accent = KoreAccent.gray.rawValue
    @AppStorage(MacAppearance.customAccentKey) private var customAccent = MacAppearance.customAccentDefault
    @AppStorage(MacLook.key) private var look = MacLook.standard
    @AppStorage(GlassIntensity.key) private var glassIntensity = GlassIntensity.regular.rawValue
    @Environment(\.colorScheme) private var scheme

    /// The theme in use, for the style cards' pictures.
    private var current: KoreTheme { KoreTheme(rawValue: theme) ?? .system }
    private var currentDark: Bool { current.isDark ?? (scheme == .dark) }
    private var previewTheme: KoreTheme { current == .system ? (currentDark ? .dark : .light) : current }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) { sections }
    }

    @ViewBuilder private var sections: some View {
        SettingsSection("Theme") {
            SchemeCards(selected: theme) {
                theme = $0.rawValue
                MacAppearance.applyTheme()
            }
            .modifier(CardGridInset())
        }
        SettingsSection("Accent color") {
            AccentDots(selected: accent) {
                accent = $0.rawValue
                MacAppearance.accentChanged()
            }
            if accent == KoreAccent.custom.rawValue {
                LabeledRow("Your own color") {
                    ColorPicker("Your own color", selection: Binding(get: {
                        Color(nsColor: AccentMix.color(customAccent) ?? .systemIndigo)
                    }, set: { picked in
                        customAccent = AccentMix.hex(NSColor(picked))
                        MacAppearance.accentChanged()
                    }), supportsOpacity: false)
                    .labelsHidden()
                }
            }
        }
        SettingsSection("Style") {
            CardGrid {
                ForEach(MacLook.allCases) { style in
                    PreviewCard(style.label, lit: look == style, action: { look = style }) {
                        SchemePreview(theme: previewTheme, dark: currentDark, look: style)
                    }
                }
            }
            .modifier(CardGridInset())
            if look.isGlass {
                SettingsChoice("Glass intensity", GlassIntensity.allCases, detail: "How much of the desktop shows through.",
                               selected: $glassIntensity, label: \.label)
            }
        }
        NoteAppearanceSettings()
        InterfaceSettings(look: look)
    }
}

/// How a note reads: its size, face, spacing and measure.
private struct NoteAppearanceSettings: View {
    @AppStorage(MacAppearance.textSizeKey) private var textSize = NoteTextSize.medium.rawValue
    @AppStorage(MacAppearance.noteFontKey) private var font = NoteFont.sans.rawValue
    @AppStorage(MacAppearance.lineSpacingKey) private var spacing = LineSpacing.normal.rawValue
    @AppStorage(MacAppearance.fullWidthKey) private var fullWidth = false

    var body: some View {
        SettingsSection("Notes") {
            SettingsChoice("Text size", NoteTextSize.allCases, selected: $textSize, label: \.label)
            LabeledRow("Font") {
                SegmentedPicker(NoteFont.allCases, selected: $font, label: \.label,
                                face: { Font(MacAppearance.noteFont(MacTokens.scaled(MacTokens.text2xs), family: $0)) })
            }
            SettingsChoice("Line spacing", LineSpacing.allCases, selected: $spacing, label: \.label)
            SettingsSwitch("Full width", isOn: $fullWidth)
        }
        .onChange(of: textSize) { MacAppearance.changed() }
        .onChange(of: font) { MacAppearance.changed() }
        .onChange(of: spacing) { MacAppearance.changed() }
        .onChange(of: fullWidth) { MacAppearance.changed() }
    }
}

/// The app around the notes: text sizes, rows, corners, tabs and feedback.
private struct InterfaceSettings: View {
    let look: MacLook
    @AppStorage(UITextSize.key) private var uiText = UITextSize.default.rawValue
    @AppStorage(ChatTextSize.key) private var chatText = ChatTextSize.medium.rawValue
    @AppStorage(UIDensity.key) private var density = UIDensity.default.rawValue
    @AppStorage(UICorners.key) private var corners = UICorners.default.rawValue
    @AppStorage(MacAppearance.hapticsKey) private var haptics = true
    @Environment(MacSession.self) private var session

    var body: some View {
        SettingsSection("Interface") {
            SettingsChoice("Interface text", UITextSize.allCases, selected: $uiText, label: \.label)
            SettingsChoice("Chat text", ChatTextSize.allCases, selected: $chatText, label: \.label)
            SettingsChoice("Sidebar rows", UIDensity.allCases, selected: $density, label: \.label)
            // Liquid Glass keeps the system's corners.
            if !look.isGlass {
                SettingsChoice("Corners", UICorners.allCases, detail: look == .flat ? "Panels stay square in Flat." : nil,
                               selected: $corners, label: \.label)
            }
            SettingsSwitch("Tabs in the sidebar", "Open tabs become a list, and the tab bar goes away.", isOn: Bindable(session).sidebarTabs)
            SettingsSwitch("Trackpad feedback", "A light tap when a switch flips or a task is done.", isOn: $haptics)
        }
        .onChange(of: uiText) { MacAppearance.scaleChanged() }
        .onChange(of: chatText) { MacAppearance.scaleChanged() }
        .onChange(of: density) { MacAppearance.scaleChanged() }
        .onChange(of: corners) { MacAppearance.scaleChanged() }
    }
}

/// Picture cards on a section's card.
private struct CardGridInset: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.horizontal, MacTokens.space3).padding(.top, MacTokens.space3).padding(.bottom, MacTokens.space2)
    }
}

/// Kore's grey, the sixteen hues and the one picked by hand: one row of
/// dots, two where one has no room.
private struct AccentDots: View {
    let selected: String
    let pick: (KoreAccent) -> Void

    var body: some View {
        let all = KoreAccent.allCases, half = (all.count + 1) / 2
        ViewThatFits(in: .horizontal) {
            row(all[...])
            VStack(spacing: 0) {
                row(all[..<half])
                row(all[half...])
            }
        }
        .padding(.horizontal, MacTokens.space3)
        .padding(.vertical, 6)
    }

    /// The dots share out the card's width.
    private func row(_ accents: ArraySlice<KoreAccent>) -> some View {
        HStack(spacing: 0) {
            ForEach(accents) { accent in
                Dot(accent: accent, lit: accent.rawValue == selected) { pick(accent) }
            }
        }
    }

    private struct Dot: View {
        let accent: KoreAccent
        let lit: Bool
        let action: () -> Void
        @State private var hovering = false

        private var name: String { accent == .custom ? "Your own color" : accent.label }

        var body: some View {
            Button(action: action) {
                swatch
                    .frame(width: 22, height: 22)
                    .scaleEffect(hovering ? 1.12 : 1)
                    .frame(minWidth: 28, maxWidth: .infinity)
                    .frame(height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .onHover { hovering = $0 }
            .help(name)
            .accessibilityLabel(name)
            .accessibilityAddTraits(lit ? .isSelected : [])
            .animation(MacTokens.snappy, value: hovering)
        }

        /// Grey is half black and half white, so a check would be lost on it:
        /// picked, it wears a ring.
        @ViewBuilder private var swatch: some View {
            if accent == .gray {
                GraySwatch()
                    .decoration { Circle().inset(by: -3).strokeBorder(lit ? MacTokens.accent : .clear, lineWidth: 2) }
            } else {
                Circle().fill(fill)
                    .overlay { if lit { KoreIcon(name: "Check", size: 14).foregroundStyle(MacTokens.textOnAccent) } }
            }
        }

        /// Your own shows a colour wheel until it is picked, then its colour.
        private var fill: AnyShapeStyle {
            accent == .custom && !lit
                ? AnyShapeStyle(AngularGradient(colors: [.red, .orange, .green, .blue, .purple, .red], center: .center))
                : AnyShapeStyle(accent.swatch)
        }
    }
}
