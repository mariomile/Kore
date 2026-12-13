import SwiftUI

/// Settings > Appearance (Tauri's appearance-section.tsx): theme, accent,
/// note text size. Every change shows at once, in every open window.
struct AppearanceSettings: View {
    @AppStorage(MacAppearance.themeKey) private var theme = KoreTheme.system.rawValue
    @AppStorage(MacAppearance.accentKey) private var accent = KoreAccent.indigo.rawValue
    @AppStorage(MacAppearance.textSizeKey) private var textSize = NoteTextSize.medium.rawValue

    var body: some View {
        Section("Theme") {
            LabeledContent("Appearance") {
                let all = KoreTheme.allCases
                PillToggle(options: all.map(\.label), selected: all.firstIndex { $0.rawValue == theme } ?? 0) {
                    theme = all[$0].rawValue
                    MacAppearance.applyTheme()
                }
            }
            muted("System follows your Mac’s appearance.")
        }
        Section("Accent") {
            AccentGrid(selected: accent) {
                accent = $0.rawValue
                MacAppearance.changed()
            }
            muted("The highlight colour for buttons, selection, links and today.")
        }
        Section("Text size") {
            LabeledContent("Notes") {
                let all = NoteTextSize.allCases
                PillToggle(options: all.map(\.label), selected: all.firstIndex { $0.rawValue == textSize } ?? 1) {
                    textSize = all[$0].rawValue
                    MacAppearance.changed()
                }
            }
            muted("The reading size of the note editor.")
        }
    }

    private func muted(_ text: String) -> some View {
        Text(text).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Kore's sixteen accents as round swatches; the chosen one wears a ring.
private struct AccentGrid: View {
    let selected: String
    let pick: (KoreAccent) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 10), count: 8), alignment: .leading, spacing: 10) {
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

/// Settings > Writing (Tauri's editor-section.tsx): the editor's width and
/// spell check.
struct WritingSettings: View {
    @AppStorage(MacAppearance.fullWidthKey) private var fullWidth = false
    @AppStorage(MacAppearance.spellKey) private var spellCheck = true

    var body: some View {
        Section("Editor") {
            Toggle("Full width", isOn: $fullWidth)
                .toggleStyle(.switch)
                .onChange(of: fullWidth) { _, _ in MacAppearance.changed() }
            muted("Stretch note text across the window with a small edge margin.")
            Toggle("Check spelling", isOn: $spellCheck)
                .toggleStyle(.switch)
                .onChange(of: spellCheck) { _, _ in MacAppearance.changed() }
            muted("Underline misspelled words while you type.")
        }
    }

    private func muted(_ text: String) -> some View {
        Text(text).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            .fixedSize(horizontal: false, vertical: true)
    }
}
