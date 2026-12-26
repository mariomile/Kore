import SwiftUI

/// Settings, Appearance (mobile/settings-appearance-group.tsx): theme, accent,
/// how notes read, corners and haptics. Theme and accent repaint this sheet
/// at once; the pages under it follow on close.
struct AppearancePage: View {
    var body: some View {
        KorePage { AppearanceControls() }
            .koreCollectionTitle("Appearance")
    }
}

/// Appearance's sections, on their page and inline in Settings search.
struct AppearanceControls: View {
    @State private var theme = Appearance.theme
    @State private var accent = Appearance.accent
    @State private var textSize = EditorPrefs.textSize
    @State private var font = Appearance.font
    @State private var spacing = Appearance.spacing
    @State private var corners = Appearance.corners
    @State private var haptics = Appearance.haptics
    private let signal = AppearanceSignal.shared

    private static let sizes = EditorPrefs.choices.map { (value: $0.size, title: $0.title) }

    var body: some View {
        Group {
            KoreSection(label: "Theme") {
                LazyVGrid(columns: Self.themeColumns, spacing: Tokens.space3) {
                    ForEach(ThemeChoice.allCases) { choice in themeCard(choice) }
                }
                .padding(.horizontal, Tokens.space2)
                .padding(.top, Tokens.space2)
                .padding(.bottom, Tokens.space1)
            }
            KoreSection(label: "Accent color") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: KoreLayout.target), spacing: 0)], spacing: 0) {
                    ForEach(AccentChoice.allCases) { choice in swatch(choice) }
                }
            }
            KoreSection(label: "Notes", footer: "Text also follows the size set in iPhone Settings.") {
                KoreMenuRow(title: "Text size", options: Self.sizes, selection: $textSize)
                    .onChange(of: textSize) { _, size in EditorPrefs.textSize = size; signal.apply() }
                menu("Font", FontChoice.self, $font) { Appearance.font = $0 }
                menu("Line spacing", SpacingChoice.self, $spacing) { Appearance.spacing = $0 }
            }
            KoreSection(label: "Interface") {
                menu("Corners", CornerChoice.self, $corners) { Appearance.corners = $0 }
                KoreToggleRow(title: "Haptic feedback", isOn: $haptics)
                    .onChange(of: haptics) { _, on in
                        Appearance.haptics = on
                        signal.apply()
                        Haptics.selection()
                    }
            }
        }
    }

    private static let themeColumns = Array(repeating: GridItem(.flexible(), spacing: Tokens.space2), count: 5)

    private func menu<Choice: AppearanceChoice & CaseIterable>(_ title: String, _ choices: Choice.Type, _ selection: Binding<Choice>,
                                                set: @escaping (Choice) -> Void) -> some View {
        KoreMenuRow(title: title, options: Array(choices.allCases).map { (value: $0, title: $0.title) }, selection: selection)
            .onChange(of: selection.wrappedValue) { _, value in set(value); signal.apply() }
    }

    private func themeCard(_ choice: ThemeChoice) -> some View {
        let selected = theme == choice
        return Button {
            theme = choice
            Appearance.theme = choice
            signal.apply(repaintSheet: true)
            Haptics.selection()
        } label: {
            VStack(spacing: Tokens.space2) {
                ThemePicture(theme: choice, selected: selected)
                Text(choice.title)
                    .font(.kore(.meta))
                    .foregroundStyle(Color(token: selected ? Tokens.text : Tokens.textSecondary))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(choice.title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func swatch(_ choice: AccentChoice) -> some View {
        let selected = accent == choice
        return Button {
            accent = choice
            Appearance.accent = choice
            signal.apply(repaintSheet: true)
            Haptics.selection()
        } label: {
            ZStack {
                if choice == .gray {
                    GraySwatch().frame(width: 28, height: 28)
                        .decoration { Circle().inset(by: -3).strokeBorder(Color(token: selected ? Tokens.accent : .clear), lineWidth: 2) }
                } else {
                    Circle().fill(Color(uiColor: Palette.swatch(choice))).frame(width: 28, height: 28)
                    if selected { KoreIcon(name: "Check", size: 16).foregroundStyle(.white) }
                }
            }
            .frame(maxWidth: .infinity, minHeight: KoreLayout.target)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(choice.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A theme as a small picture of the app in it: the page on its background,
/// a few lines and a button in the accent. System shows light and dark, cut
/// on a slant.
private struct ThemePicture: View {
    let theme: ThemeChoice
    let selected: Bool

    private static let height: CGFloat = 58
    /// Read each time: Corners changes it.
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous) }

    var body: some View {
        ZStack {
            if theme == .system {
                Screen(theme: .light)
                Screen(theme: .dark).clipShape(SlantedHalf())
            } else {
                Screen(theme: theme)
            }
        }
        .frame(height: Self.height)
        .clipShape(shape)
        .decoration { shape.strokeBorder(Color(token: Tokens.border), lineWidth: 1) }
        .decoration {
            if selected {
                RoundedRectangle(cornerRadius: Tokens.radiusLg + Tokens.space1, style: .continuous)
                    .strokeBorder(Color(token: Tokens.accent), lineWidth: 2)
                    .padding(-Tokens.space1)
            }
        }
    }

    private struct Screen: View {
        let theme: ThemeChoice

        var body: some View {
            // Every named theme is light or dark by itself: the traits decide nothing.
            let colors = Palette.palette(UITraitCollection(), theme: theme)
            VStack(alignment: .leading, spacing: Tokens.space1) {
                line(colors.text, 0.7)
                line(colors.textMuted, 1)
                line(colors.textMuted, 0.8)
                Spacer(minLength: 0)
                Capsule().fill(color(colors.accentFill)).frame(width: 16, height: 6)
            }
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(UnevenRoundedRectangle(topLeadingRadius: Tokens.radiusMd, topTrailingRadius: Tokens.radiusMd, style: .continuous).fill(color(colors.surface)))
            .padding([.top, .horizontal], 6)
            .background(color(colors.surfaceApp))
        }

        private func line(_ ink: KoreRGBA, _ share: CGFloat) -> some View {
            Capsule().fill(color(ink)).frame(height: 3).scaleEffect(x: share, anchor: .leading)
        }

        private func color(_ value: KoreRGBA) -> Color { Color(uiColor: Palette.ui(value)) }
    }

    /// The right part of the picture, from a little past the middle at the
    /// top to a little before it at the bottom.
    private struct SlantedHalf: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX + rect.width * 0.62, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.38, y: rect.maxY))
                path.closeSubpath()
            }
        }
    }
}
