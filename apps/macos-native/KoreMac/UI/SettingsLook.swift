import SwiftUI

/// A choice of a few short words as one pill track, the chosen one a raised
/// surface that glides to the next pick (Settings' text sizes, density,
/// corners). One shape, so a row of three never reads as three slabs.
struct SegmentedPicker<Option: Identifiable & RawRepresentable>: View where Option.RawValue == String {
    let options: [Option]
    @Binding var selected: String
    /// Shares out the width it is given instead of taking its own.
    let fills: Bool
    let label: (Option) -> String
    /// Each word in a face of its own (the note's fonts).
    let face: ((Option) -> Font)?
    /// How many things a choice holds, quiet after its word.
    let count: ((Option) -> Int?)?
    /// An icon in place of the word, which is then its tooltip.
    let icon: ((Option) -> String)?
    @Namespace private var thumb

    init(_ options: [Option], selected: Binding<String>, fills: Bool = false, label: @escaping (Option) -> String, face: ((Option) -> Font)? = nil,
         count: ((Option) -> Int?)? = nil, icon: ((Option) -> String)? = nil) {
        self.options = options
        self._selected = selected
        self.fills = fills
        self.label = label
        self.face = face
        self.count = count
        self.icon = icon
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options) { option in
                Segment(title: label(option), icon: icon?(option), count: count?(option), face: face?(option), lit: option.rawValue == selected, fills: fills, thumb: thumb) {
                    withAnimation(MacTokens.snappy) { selected = option.rawValue }
                }
            }
        }
        .padding(2)
        .background(Capsule().fill(MacTokens.surfaceHover))
        .fixedSize(horizontal: !fills, vertical: true)
    }

    private struct Segment: View {
        let title: String
        let icon: String?
        let count: Int?
        let face: Font?
        let lit: Bool
        let fills: Bool
        let thumb: Namespace.ID
        let action: () -> Void
        @Environment(\.colorScheme) private var scheme
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let icon {
                        KoreIcon(name: icon, size: 14).help(title)
                    } else {
                        Text(title).font(face ?? MacTokens.secondary)
                    }
                    if let count {
                        Text("\(count)").font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).monospacedDigit()
                    }
                }
                .foregroundStyle(lit || hovering ? MacTokens.text : MacTokens.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, fills ? MacTokens.space1 : MacTokens.space3)
                .frame(maxWidth: fills ? .infinity : nil)
                .frame(height: 24)
                .background {
                    if lit {
                        Capsule().fill(scheme.raised)
                            .shadow(color: .black.opacity(0.08), radius: 1.5, y: 1)
                            .matchedGeometryEffect(id: "thumb", in: thumb)
                    }
                }
                .contentShape(Capsule())
            }
            .buttonStyle(.korePlain)
            .onPointer { hovering = $0 }
            // An icon says nothing to VoiceOver, so the button carries its word.
            .accessibilityLabel(Text(title), isEnabled: icon != nil)
            .accessibilityAddTraits(lit ? .isSelected : [])
        }
    }
}

/// A small window painted in a colour scheme's own inks: the sunken ground
/// with its sidebar lines, the page card with a title, two lines and an
/// accent button, built as `look` builds the window.
struct SchemePreview: View {
    let theme: KoreTheme
    let dark: Bool
    var look = MacLook.standard

    private func ink(_ ink: MacTokens.Ink) -> Color { MacTokens.ink(ink, theme: theme, dark: dark) }

    var body: some View {
        HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 4) {
                Circle().fill(ink(.textMuted).opacity(0.5)).frame(width: 5, height: 5)
                    .padding(.bottom, 2)
                ForEach([16.0, 12, 14], id: \.self) { width in
                    Capsule().fill(ink(.textMuted).opacity(0.55)).frame(width: width, height: 3)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 7)
            .padding(.leading, 7)
            .frame(width: 24, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Capsule().fill(ink(.text)).frame(width: 30, height: 4)
                Capsule().fill(ink(.textSecondary).opacity(0.6)).frame(width: 44, height: 3)
                Capsule().fill(ink(.textSecondary).opacity(0.6)).frame(width: 34, height: 3)
                Spacer(minLength: 0)
                Capsule().fill(ink(.accentFill)).frame(width: 20, height: 7)
            }
            .padding(look == .flat ? 13 : 7)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                let card = RoundedRectangle(cornerRadius: 6, style: .continuous)
                switch look {
                case .flat:
                    ink(.surface).overlay(alignment: .leading) { ink(.text).opacity(0.14).frame(width: 1).allowsHitTesting(false) }
                case .liquidGlass:
                    card.fill(LinearGradient(colors: [ink(.surface).opacity(0.85), ink(.surface).opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(card.strokeBorder(ink(.text).opacity(0.14), lineWidth: 0.5).allowsHitTesting(false))
                        .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
                case .standard:
                    card.fill(ink(.surface))
                        .shadow(color: .black.opacity(dark ? 0.3 : 0.06), radius: 1.5, y: 0.5)
                }
            }
            .padding(.vertical, look == .flat ? 0 : 6)
            .padding(.trailing, look == .flat ? 0 : 6)
        }
        .background {
            if look.isGlass {
                LinearGradient(colors: [ink(.accentSoft), ink(.surfaceApp)], startPoint: .topLeading, endPoint: .bottomTrailing)
            } else {
                ink(.surfaceApp)
            }
        }
    }
}

/// One picture card: the preview in a rounded frame, its name under it; the
/// chosen one wears an accent ring a little outside the frame (no fill), a
/// hovered one a faint one.
struct PreviewCard<Preview: View>: View {
    let label: String
    let lit: Bool
    let action: () -> Void
    @ViewBuilder let preview: Preview
    @State private var hovering = false

    init(_ label: String, lit: Bool, action: @escaping () -> Void, @ViewBuilder preview: () -> Preview) {
        self.label = label
        self.lit = lit
        self.action = action
        self.preview = preview()
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: MacTokens.space2) {
                let frame = RoundedRectangle(cornerRadius: 10, style: .continuous)
                preview
                    .frame(height: 62)
                    .frame(maxWidth: .infinity)
                    .clipShape(frame)
                    .overlay(frame.strokeBorder(MacTokens.text.opacity(0.08), lineWidth: 1).allowsHitTesting(false))
                    .padding(4)
                    .decoration(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(lit ? MacTokens.accent : hovering ? MacTokens.textMuted.opacity(0.35) : .clear, lineWidth: lit ? 2 : 1))
                Text(label)
                    .font(MacTokens.secondary)
                    .foregroundStyle(lit ? MacTokens.text : MacTokens.textSecondary)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(KorePress(scale: 0.98))
        .onHover { hovering = $0 }
        .accessibilityLabel(label)
        .accessibilityAddTraits(lit ? .isSelected : [])
        .animation(MacTokens.snappy, value: lit)
    }
}

/// Picture cards in columns of one width: five on a full page, fewer where
/// five would lie over each other.
struct CardGrid<Cards: View>: View {
    @ViewBuilder let cards: Cards

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: MacTokens.space3)], spacing: MacTokens.space4) { cards }
    }
}

/// The colour schemes as pictures of themselves; System shows light and
/// dark side by side, as it follows the Mac.
struct SchemeCards: View {
    let selected: String
    let pick: (KoreTheme) -> Void

    var body: some View {
        CardGrid {
            ForEach(KoreTheme.allCases) { theme in
                PreviewCard(theme.label, lit: theme.rawValue == selected, action: { pick(theme) }) {
                    if theme == .system {
                        SchemePreview(theme: .light, dark: false)
                            .overlay { SchemePreview(theme: .dark, dark: true).mask(HalfMask()) }
                    } else {
                        SchemePreview(theme: theme, dark: theme.isDark ?? false)
                    }
                }
            }
        }
    }

    /// The right half, cut on a slant.
    private struct HalfMask: Shape {
        func path(in rect: CGRect) -> Path {
            Path { p in
                p.move(to: CGPoint(x: rect.midX + 8, y: rect.minY))
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                p.addLine(to: CGPoint(x: rect.midX - 8, y: rect.maxY))
                p.closeSubpath()
            }
        }
    }
}
