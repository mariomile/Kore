import SwiftUI
import UIKit

// Kore Native's design system components (bench/spec/kore-native-design-system.md,
// sections 2 to 7 and 11). Pages use these names and the type roles, never raw
// sizes. Same names on the Mac.

// MARK: - Type roles

extension KoreTokensGen.Role {
    /// The UIKit text style each role scales with (Dynamic Type moves every role).
    var textStyle: UIFont.TextStyle {
        switch self {
        case .title: .title1
        case .headline: .headline
        case .body: .body
        case .row: .callout
        case .control: .subheadline
        case .secondary: .footnote
        case .meta: .caption1
        }
    }
}

extension Tokens {
    /// A role's Inter face at the current Dynamic Type size; `weight` overrides
    /// the role's own (a note title in a list is medium, a selected value medium).
    static func role(_ role: KoreTokensGen.Role, _ weight: Weight? = nil) -> UIFont {
        let spec = role.iPhone
        let base: Weight = switch spec.weight {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        }
        let size = UIFontMetrics(forTextStyle: role.textStyle).scaledValue(for: spec.size)
        return inter(min(size, spec.size * 2), weight ?? base)
    }
}

extension Font {
    /// A design-system type role: `.font(.kore(.row))`.
    static func kore(_ role: KoreTokensGen.Role, _ weight: Tokens.Weight? = nil) -> Font {
        Font(Tokens.role(role, weight))
    }
}

// MARK: - Layout (section 11)

enum KoreLayout {
    /// The system margin: card edges, search pill, first and last glass button.
    static let margin: CGFloat = Tokens.screenMargin
    /// Content inside a card, from its edge (32 from the screen).
    static let cardContent: CGFloat = Tokens.cardPadding
    /// The glyph slot and its gap to the text (text lands on 68).
    static let glyphSlot: CGFloat = 24
    static let glyphSize: CGFloat = 20
    static let glyphGap: CGFloat = Tokens.space3
    /// Row heights: one line, two lines, a note row.
    static let rowSingle: CGFloat = 44
    static let rowDouble: CGFloat = 56
    static let rowNote: CGFloat = 64
    /// The least a control is to the finger.
    static let target: CGFloat = 44
}

// MARK: - Press

/// Pressed is a step in the surface ramp and a little give (section 4): one
/// style for rows, cells and picker rows.
struct KorePressStyle: ButtonStyle {
    /// The pressed shape; rows inside a card use the card radius minus its inset.
    var shape: AnyShape = AnyShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(shape.fill(Color(token: configuration.isPressed ? Tokens.surfaceActive : .clear)))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.koreSnappy, value: configuration.isPressed)
    }
}

// MARK: - Card

/// A rounded group on `surface`: navigation and settings rows sit in one.
struct KoreCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0, content: content)
            .padding(Tokens.cardInset)
            .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
    }
}

// MARK: - Section label

/// A section's label: secondary role, sentence case, an optional count in
/// muted after a space ("Folders 4") and a trailing text action ("Edit").
struct SectionLabel: View {
    let text: String
    var count: Int? = nil
    var action: (title: String, run: () -> Void)? = nil

    var body: some View {
        HStack(spacing: Tokens.space1) {
            Text(text).foregroundStyle(Color(token: Tokens.textSecondary))
            if let count {
                Text("\(count)").monospacedDigit().foregroundStyle(Color(token: Tokens.textMuted))
            }
            Spacer(minLength: 0)
            if let action {
                Button(action.title, action: action.run)
                    .font(.kore(.secondary, .medium))
                    .foregroundStyle(Color(token: Tokens.accent))
                    .frame(minHeight: KoreLayout.target)
                    .contentShape(Rectangle())
            }
        }
        .font(.kore(.secondary))
        .textCase(nil)
        .contentTransition(.opacity)
    }
}

// MARK: - Glyph

/// A row's glyph: the Kore icon at 20 in a 24 slot, secondary ink. No disc.
struct KoreGlyph: View {
    let name: String
    var tint: UIColor = Tokens.textSecondary

    var body: some View {
        KoreIcon(name: name, size: KoreLayout.glyphSize)
            .foregroundStyle(Color(token: tint))
            .frame(width: KoreLayout.glyphSlot)
    }
}

// MARK: - Row

/// What a row shows on its trailing edge.
enum KoreRowAccessory {
    case none, chevron, check
    case value(String)
    case valueChevron(String)
}

/// A navigation or settings row: an optional glyph, a title and an optional
/// subtitle, and a value, chevron or check. Single rows are 44, two-line 56.
/// Selected is the accent check; the row itself stays neutral.
struct KoreRow: View {
    var glyph: String? = nil
    /// A custom leading view (a brand logo, an avatar) in the glyph slot.
    var leading: AnyView? = nil
    let title: String
    var subtitle: String? = nil
    var accessory: KoreRowAccessory = .none
    var tint: UIColor = Tokens.text
    var glyphTint: UIColor = Tokens.textSecondary
    /// A control on the trailing edge (a Toggle, a Picker, a Menu), after any accessory.
    var trailingView: AnyView? = nil
    /// More where the title is a sentence.
    var titleLines = 1

    var body: some View {
        HStack(spacing: KoreLayout.glyphGap) {
            if let leading {
                leading.frame(width: KoreLayout.glyphSlot)
            } else if let glyph {
                KoreGlyph(name: glyph, tint: glyphTint)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.kore(.row)).foregroundStyle(Color(token: tint)).lineLimit(titleLines).multilineTextAlignment(.leading)
                if let subtitle {
                    Text(subtitle).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary)).lineLimit(2)
                }
            }
            // A subtitle on two lines outgrows the row's height: the row grows with it.
            .padding(.vertical, Tokens.space1 + 2)
            Spacer(minLength: Tokens.space2)
            trailing
            if let trailingView { trailingView }
        }
        .frame(minHeight: subtitle == nil ? KoreLayout.rowSingle : KoreLayout.rowDouble)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var trailing: some View {
        switch accessory {
        case .none: EmptyView()
        case .chevron: chevron
        case .check:
            KoreIcon(name: "Check", size: 18).foregroundStyle(Color(token: Tokens.accent))
        case .value(let value):
            Text(value).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary)).lineLimit(1)
        case .valueChevron(let value):
            HStack(spacing: Tokens.space2) {
                Text(value).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary)).lineLimit(1)
                chevron
            }
        }
    }

    private var chevron: some View {
        KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
    }
}

// MARK: - Segmented

/// A segmented control in content: a surfaceHover track with the chosen
/// option raised on `surface`. Never glass (section 8).
struct KoreSegmented<Value: Hashable>: View {
    struct Option {
        let value: Value
        var title: String? = nil
        var icon: String? = nil
        var label: String
    }

    let options: [Option]
    @Binding var selection: Value
    /// Fill the width, options sharing it evenly.
    var fullWidth = false
    @Namespace private var thumb

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                Button {
                    withAnimation(.koreSnappy) { selection = option.value }
                } label: {
                    HStack(spacing: Tokens.space1 + 2) {
                        if let icon = option.icon { KoreIcon(name: icon, size: 18) }
                        if let title = option.title { Text(title).lineLimit(1) }
                    }
                    .font(.kore(.control, selection == option.value ? .medium : .regular))
                    .foregroundStyle(Color(token: selection == option.value ? Tokens.text : Tokens.textSecondary))
                    .padding(.horizontal, fullWidth ? Tokens.space1 : option.title == nil ? Tokens.space3 : Tokens.space4)
                    .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 36)
                    .background {
                        if selection == option.value {
                            Capsule().fill(Color(token: Tokens.surface))
                                .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
                                .matchedGeometryEffect(id: "thumb", in: thumb)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.label)
                .accessibilityAddTraits(selection == option.value ? .isSelected : [])
            }
        }
        .padding(Tokens.space1)
        .frame(minHeight: KoreLayout.target)
        .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
    }
}

// MARK: - Pill

/// A pill: default (surfaceHover), primary (the accent fill, the one primary
/// per screen) or a chip that turns accentSoft when active. Never outlined.
struct KorePill: View {
    /// `soft` is an answer or an action standing on its own: the quiet fill
    /// under full-strength words.
    enum Kind { case standard, soft, primary, chip(active: Bool) }

    let title: String
    var icon: String? = nil
    var count: Int? = nil
    var kind: Kind = .standard
    var menu = false
    /// As wide as its share of the row.
    var fullWidth = false
    /// 36 points to the eye beside a row's text, 44 to the finger.
    var compact = false
    /// Its work is running: a spinner where the words were.
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            KorePillLabel(title: title, icon: icon, count: count, kind: kind, menu: menu, fullWidth: fullWidth, compact: compact)
                .opacity(busy ? 0 : 1)
                .overlay { if busy { ProgressView() } }
        }
            .buttonStyle(PressScaleStyle())
            .disabled(busy)
            .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var isActive: Bool { if case .chip(let on) = kind { on } else { false } }
}

/// The pill's face, for a Menu label.
struct KorePillLabel: View {
    let title: String
    var icon: String? = nil
    /// A custom leading view (an avatar) in place of the icon.
    var leading: AnyView? = nil
    var count: Int? = nil
    var kind: KorePill.Kind = .standard
    var menu = false
    var fullWidth = false
    var compact = false

    var body: some View {
        HStack(spacing: Tokens.space1 + 2) {
            if let leading { leading } else if let icon { KoreIcon(name: icon, size: 18) }
            Text(title).lineLimit(1)
            if let count {
                Text("\(count)").font(.kore(.secondary)).monospacedDigit().foregroundStyle(Color(token: Tokens.textMuted))
            }
            if menu { KoreIcon(name: "ChevronDown", size: 14).opacity(0.7) }
        }
        .font(.kore(.control, .medium))
        .foregroundStyle(Color(token: ink))
        .minimumScaleFactor(fullWidth ? 0.8 : 1)
        .padding(.horizontal, fullWidth ? Tokens.space2 : compact ? Tokens.space3 : Tokens.space4)
        .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: compact ? 36 : KoreLayout.target)
        .background(Capsule().fill(Color(token: fill)))
        .frame(minHeight: KoreLayout.target)
        .contentShape(Capsule())
    }

    private var ink: UIColor {
        switch kind {
        case .standard: Tokens.textSecondary
        case .soft: Tokens.text
        case .primary: Tokens.textOnAccent
        case .chip(let on): on ? Tokens.accentSoftText : Tokens.textSecondary
        }
    }

    private var fill: UIColor {
        switch kind {
        case .standard, .soft: Tokens.surfaceHover
        case .primary: Tokens.accentFill
        case .chip(let on): on ? Tokens.accentSoft : Tokens.surfaceHover
        }
    }
}

extension View {
    /// The face of a chip that is on: the pill's shape, the accent's wash.
    func chipFace() -> some View {
        font(.kore(.control, .medium))
            .foregroundStyle(Color(token: Tokens.accentSoftText))
            .padding(.horizontal, Tokens.space3)
            .frame(minHeight: KoreLayout.target)
            .background(Capsule().fill(Color(token: Tokens.accentSoft)))
            .contentShape(Capsule())
    }
}

/// A filter that is on, said over what it filters: a tap takes it off.
struct KoreRemovableChip: View {
    let title: String
    /// What it is called aloud, when the title alone says too little.
    var name: String? = nil
    let remove: () -> Void

    var body: some View {
        Button(action: remove) {
            HStack(spacing: Tokens.space2) {
                Text(title).lineLimit(1)
                KoreIcon(name: "Close", size: 14)
            }
            .chipFace()
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Remove \(name ?? title)")
    }
}

// MARK: - Icon button

/// A round icon button. `.glass` floats in a header (44, neutral glass);
/// `.content` sits in a page (a 36 surfaceHover disc with a 44 hit area).
struct KoreIconButton: View {
    enum Kind { case glass, content }

    let icon: String
    let label: String
    var kind: Kind = .glass
    var tint: UIColor = Tokens.text
    /// Something behind the button is on (filters): the icon in the accent,
    /// and with a grey accent, which has no hue to say it, a soft disc too.
    var lit = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                switch kind {
                case .glass:
                    KoreIcon(name: icon, size: 20)
                        .frame(width: KoreLayout.target, height: KoreLayout.target)
                        .glassEffect(.regular.tint(lit && Appearance.isNeutral ? Color(token: Tokens.accentSoft) : nil).interactive(), in: Circle())
                case .content:
                    KoreIcon(name: icon, size: 18)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color(token: Tokens.surfaceHover)))
                        .frame(width: KoreLayout.target, height: KoreLayout.target)
                }
            }
            .foregroundStyle(Color(token: lit ? Tokens.accent : tint))
            .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(label)
    }
}

// MARK: - Text button

/// A text action: accent, or destructive (only Delete).
struct KoreTextButton: View {
    let title: String
    var destructive = false
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .font(.kore(.control, .medium))
            .foregroundStyle(Color(token: destructive ? Tokens.destructive : Tokens.accent))
            .frame(minHeight: KoreLayout.target)
            .contentShape(Rectangle())
    }
}

// MARK: - Sheet

/// The sheet template (section 7.4): grabber, centred headline title, an
/// optional leading text action, and ALWAYS a trailing close X (or a Done
/// check when the sheet stages changes). Height fits the content.
struct KoreSheet<Content: View>: View {
    let title: String
    var leading: (title: String, run: () -> Void)? = nil
    /// Greys the leading action out (Reset with nothing to reset).
    var leadingDisabled = false
    /// Done (a check) instead of Close (an X): the sheet stages changes.
    var done: (() -> Void)? = nil
    var doneDisabled = false
    @ViewBuilder var content: () -> Content
    @Environment(\.dismiss) private var dismiss
    @State private var height: CGFloat = 320

    var body: some View {
        NavigationStack {
            PageScroll {
                content()
                    .padding(.horizontal, KoreLayout.margin)
                    .padding(.bottom, Tokens.space6)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let leading {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(leading.title, action: leading.run).font(.kore(.control)).disabled(leadingDisabled)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if let done {
                        Button { done(); dismiss() } label: { Label("Done", image: "Check") }
                            .buttonStyle(.glassProminent)
                            .tint(Color(token: Tokens.accentFill))
                            .disabled(doneDisabled)
                    } else {
                        Button { dismiss() } label: { Label("Close", image: "Close") }
                    }
                }
            }
        }
        .presentationDragIndicator(.visible)
        .koreFittedDetent(height + 72)
    }
}

extension View {
    /// The one helper that fits a sheet to its content (no hand-typed heights).
    func koreFittedDetent(_ height: CGFloat) -> some View {
        presentationDetents([.height(min(max(height, 200), UIScreen.main.bounds.height * 0.9)), .large])
    }
}

// MARK: - Section

/// A page section: its label on the 32 column, the rows in one card, and an
/// optional footer in the secondary role.
struct KoreSection<Content: View>: View {
    var label: String? = nil
    var count: Int? = nil
    var action: (title: String, run: () -> Void)? = nil
    var footer: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            if let label {
                SectionLabel(text: label, count: count, action: action)
                    .padding(.horizontal, KoreLayout.cardContent)
            }
            KoreCard(content: content)
            if let footer {
                Text(footer)
                    .font(.kore(.secondary))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .padding(.horizontal, KoreLayout.cardContent)
            }
        }
    }
}

/// A KoreRow that pushes a page: a NavigationLink with the row press.
struct KoreLinkRow<Destination: View>: View {
    let row: KoreRow
    @ViewBuilder var destination: () -> Destination

    var body: some View {
        NavigationLink { destination().pageSurface() } label: { row.padding(.horizontal, Tokens.rowPadding) }
            .buttonStyle(KorePressStyle())
    }
}

/// A switch row: the title (and a subtitle) with the system switch tinted accent.
struct KoreToggleRow: View {
    var glyph: String? = nil
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        KoreRow(glyph: glyph, title: title, subtitle: subtitle, trailingView: AnyView(
            Toggle(title, isOn: $isOn).toggleStyle(.koreBare)
        ))
        .padding(.horizontal, Tokens.rowPadding)
    }
}
