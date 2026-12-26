import SwiftUI

// What every Settings page is made of: sections, rows and the words under
// them. The controls on their right are in SettingsControls.swift.

/// One section of a page: a quiet label, its rows on one sunken card and,
/// under it, a line that holds for all of them. `accessory` sits at the
/// label's end, for what acts on the whole section.
struct SettingsSection<Content: View, Accessory: View>: View {
    let title: String
    let footer: String?
    let content: Content
    let accessory: Accessory

    init(_ title: String, footer: String? = nil, @ViewBuilder content: () -> Content, @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.footer = footer
        self.content = content()
        self.accessory = accessory()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            HStack(spacing: MacTokens.space2) {
                Text(title).font(MacTokens.control).foregroundStyle(MacTokens.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: MacTokens.space2)
                accessory
            }
            SettingsCard { content }
            if let footer {
                Text(footer).font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, SettingsMetrics.sectionGap)
    }
}

extension SettingsSection where Accessory == EmptyView {
    init(_ title: String, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, footer: footer, content: content) { EmptyView() }
    }
}

enum SettingsMetrics {
    /// Between two sections of a page.
    static let sectionGap: CGFloat = 28
    /// A row's words and control from the card's edge.
    static let inset = MacTokens.space4
    /// Rows: one line, or two (also with a tile).
    static let row: CGFloat = 36
    static let tallRow = MacTokens.rowDouble
    /// About 52 characters: a longer detail wraps before it meets the control.
    static let detailWidth: CGFloat = 360
}

/// The sunken card a section's rows share.
struct SettingsCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.vertical, MacTokens.space1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceApp))
    }
}

/// Rows few people need, folded under their word until it is clicked
/// (Connect Agents' Advanced, About's Details).
struct SettingsDisclosure<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @State private var open = false
    @State private var hovering = false

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space1) {
            Button { withAnimation(MacTokens.snappy) { open.toggle() } } label: {
                HStack(spacing: 6) {
                    KoreIcon(name: "ChevronRight", size: 12).rotationEffect(.degrees(open ? 90 : 0))
                    Text(title).font(MacTokens.control)
                }
                .foregroundStyle(MacTokens.textSecondary)
                .padding(.leading, MacTokens.space2).padding(.trailing, MacTokens.space3)
                .frame(height: MacTokens.rowSingle)
                .background(Capsule().fill(hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
                .contentShape(Capsule())
            }
            .buttonStyle(.korePlain)
            .onHover { hovering = $0 }
            .accessibilityValue(open ? "Open" : "Closed")
            // Its chevron, not its hover tone, stands on the page's edge.
            .padding(.leading, -MacTokens.space2)
            if open { SettingsCard { content }.transition(.opacity) }
        }
        .padding(.bottom, SettingsMetrics.sectionGap)
    }
}

/// A setting with its control on the right, after its tile when it has one.
struct LabeledRow<Tile: View, Control: View>: View {
    let title: String
    let detail: String?
    let tile: Tile
    let control: Control

    init(_ title: String, _ detail: String? = nil, @ViewBuilder tile: () -> Tile, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.tile = tile()
        self.control = control()
    }

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            tile
            SettingsLabel(title: title, detail: detail)
            Spacer(minLength: 0)
            control
        }
        .modifier(SettingsRowFrame(tall: detail != nil || Tile.self != EmptyView.self))
    }
}

extension LabeledRow where Tile == EmptyView {
    init(_ title: String, _ detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.init(title, detail, tile: { EmptyView() }, control: control)
    }
}

/// A row's height and margins, for a row that lays out its own words.
struct SettingsRowFrame: ViewModifier {
    var tall = true

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, SettingsMetrics.inset)
            .padding(.vertical, MacTokens.space1)
            .frame(maxWidth: .infinity, minHeight: tall ? SettingsMetrics.tallRow : SettingsMetrics.row, alignment: .leading)
    }
}

/// A setting with its control under its words, for one too wide to sit beside them.
struct SettingsField<Control: View>: View {
    let title: String
    let detail: String?
    @ViewBuilder let control: Control

    init(_ title: String, _ detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            SettingsLabel(title: title, detail: detail, wide: true)
            control
        }
        .padding(.horizontal, SettingsMetrics.inset)
        .padding(.vertical, MacTokens.space2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A setting's name and the line on what it does.
struct SettingsLabel: View {
    let title: String
    let detail: String?
    /// The detail runs the width it has, with no control beside it.
    var wide = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(MacTokens.row).foregroundStyle(MacTokens.text)
            if let detail {
                Text(detail).font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: wide ? .infinity : SettingsMetrics.detailWidth, alignment: .leading)
            }
        }
    }
}

/// An on/off setting, the accent switch on the right.
struct SettingsSwitch: View {
    let title: String
    let detail: String?
    @Binding var isOn: Bool

    init(_ title: String, _ detail: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        self._isOn = isOn
    }

    var body: some View {
        LabeledRow(title, detail) { SettingsKnob(title, isOn: $isOn) }
    }
}

/// A choice of a few short words, as one pill track on the right.
struct SettingsChoice<Option: Identifiable & RawRepresentable>: View where Option.RawValue == String {
    let title: String
    let detail: String?
    let options: [Option]
    @Binding var selected: String
    let label: (Option) -> String

    init(_ title: String, _ options: [Option], detail: String? = nil, selected: Binding<String>, label: @escaping (Option) -> String) {
        self.title = title
        self.detail = detail
        self.options = options
        self._selected = selected
        self.label = label
    }

    var body: some View {
        LabeledRow(title, detail) { SegmentedPicker(options, selected: $selected, label: label) }
    }
}

/// The fields that make or change one row, on the card that row is in.
struct SettingsForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) { content }
            .padding(.horizontal, SettingsMetrics.inset)
            .padding(.vertical, MacTokens.space2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Quiet words on a card, in line with its rows.
struct SettingsNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, SettingsMetrics.inset)
            .padding(.vertical, MacTokens.space2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What went wrong, on a card, in the status ink.
struct SettingsProblem: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(MacTokens.secondary).foregroundStyle(MacTokens.destructive)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .padding(.horizontal, SettingsMetrics.inset)
            .padding(.vertical, MacTokens.space2)
    }
}

/// The last row of a list that takes one more, in the accent.
struct SettingsAddRow: View {
    let title: String
    /// The plus stands in a tile, as the rows above it.
    let tile: Bool
    let action: () -> Void
    @State private var hovering = false

    init(_ title: String, tile: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.tile = tile
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space3) {
                KoreIcon(name: "Plus", size: 16)
                    .frame(width: tile ? SettingsTile.size : nil, height: tile ? SettingsTile.size : nil)
                    .background { if tile { Circle().fill(MacTokens.accentSoft) } }
                Text(title).font(MacTokens.row)
            }
            .foregroundStyle(MacTokens.accent.opacity(hovering ? 0.8 : 1))
            .modifier(SettingsRowFrame(tall: tile))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
    }
}

/// A row that opens something: its words and a chevron, on the hover tone.
struct SettingsLinkRow<Leading: View>: View {
    let title: String
    let detail: String?
    let leading: Leading
    let action: () -> Void
    @State private var hovering = false

    init(_ title: String, _ detail: String? = nil, action: @escaping () -> Void, @ViewBuilder leading: () -> Leading) {
        self.title = title
        self.detail = detail
        self.action = action
        self.leading = leading()
    }

    var body: some View {
        Button(action: action) {
            LabeledRow(title, detail, tile: { leading }) {
                KoreIcon(name: "ChevronRight", size: 12).foregroundStyle(MacTokens.textSecondary)
            }
            .background {
                RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous)
                    .fill(hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering)
                    .padding(.horizontal, MacTokens.space1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
    }
}

/// The round 32 pt mark a row starts with: a logo, or one of Kore's icons.
struct SettingsTile: View {
    static let size: CGFloat = 32
    let icon: String?
    var image: String? = nil

    var body: some View {
        ZStack {
            Circle().fill(MacTokens.surfaceHover)
            if let image {
                Image(image).resizable().scaledToFit().frame(width: 16, height: 16).foregroundStyle(MacTokens.text)
            } else if let icon {
                KoreIcon(name: icon, size: 16).foregroundStyle(MacTokens.text)
            }
        }
        .frame(width: Self.size, height: Self.size)
        .accessibilityHidden(true)
    }
}

/// A status pill ("Connected").
struct SettingsPill: View {
    let text: String
    var icon: String? = "Check"
    var tone: Color = MacTokens.success

    var body: some View {
        HStack(spacing: MacTokens.space1) {
            if let icon { KoreIcon(name: icon, size: 12) }
            Text(text).font(MacTokens.font(MacTokens.textXs, .medium))
        }
        .foregroundStyle(tone)
        .padding(.horizontal, MacTokens.space2).frame(height: 24)
        .background(Capsule().fill(tone.opacity(0.12)))
    }
}
