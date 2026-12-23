import SwiftUI

/// One field of a note as a table or a list shows it: an option as a coloured
/// label, a day in words (red once a deadline is missed), a link by its
/// title, a tick as a circle. One line, whatever the value.
struct TypeValue: View {
    let row: TypeRow
    let property: SchemaProperty
    /// The note is over, so its dates are history and never late.
    let finished: Bool
    var role = KoreTokensGen.Role.control
    /// The options' colours, when the caller worked them out for all its rows.
    var colors: [String: String]?

    var body: some View {
        let value = TypeLens.value(row, property)
        let items = value?.items.filter { !$0.isEmpty } ?? []
        switch property.type {
        case "checkbox":
            let checked = TypeLens.cell(row, property).checked
            KoreIcon(name: checked ? "CheckCircle" : "Circle", size: 20)
                .foregroundStyle(Color(token: checked ? Tokens.accent : Tokens.textMuted))
        case "select", "status", "multiselect":
            let colors = colors ?? property.shownColors
            HStack(spacing: Tokens.space1) {
                ForEach(items, id: \.self) { OptionBadge(option: $0, colors: colors) }
            }
        default:
            Text(TypeLens.words(value, property.type))
                .font(.kore(role))
                .monospacedDigit()
                .foregroundStyle(Color(token: isLate(value) ? Tokens.destructive : Self.ink(property)))
                .lineLimit(1)
        }
    }

    /// What reads beside the title is quieter than what is looked up.
    static func ink(_ property: SchemaProperty) -> UIColor { ["text", "url", "email", "phone", "files"].contains(property.type) ? Tokens.textSecondary : Tokens.text }

    private func isLate(_ value: FrontmatterValue?) -> Bool {
        guard let value, !finished, property.type == "date", DayWords.isPast(stored: value.text) else { return false }
        return TypeTableModel.isDeadline(property)
    }
}

/// A select option as a coloured label: the option's colour as a wash with
/// its readable ink (select-colors.ts).
struct OptionBadge: View {
    let option: String
    var colors: [String: String] = [:]

    var body: some View {
        OptionLabel(text: option, color: OptionColor.of(option, colors: colors))
    }
}

/// The label itself, with a colour already picked.
struct OptionLabel: View {
    let text: String
    let color: OptionColor

    /// The wash on each side of the word.
    static let padding: CGFloat = 7
    /// And above and under it.
    static let rise: CGFloat = 2

    var body: some View {
        Text(text)
            .font(.kore(.secondary, .medium))
            .foregroundStyle(Color(token: Tokens.optionInk(color)))
            .lineLimit(1)
            .padding(.horizontal, Self.padding)
            .padding(.vertical, Self.rise)
            .background(RoundedRectangle(cornerRadius: Tokens.radiusMd, style: .continuous).fill(Color(token: Tokens.optionWash(color))))
    }
}

/// A group's name, a coloured label when it is an option, and its count.
struct TypeGroupLabel: View {
    let lane: BoardLane

    var body: some View {
        HStack(spacing: Tokens.space2) {
            if let color = lane.color {
                OptionLabel(text: lane.label, color: color)
            } else {
                Text(lane.label)
                    .font(.kore(.control, .semibold))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
            }
            Text("\(lane.rows.count)")
                .font(.kore(.secondary))
                .monospacedDigit()
                .foregroundStyle(Color(token: Tokens.textMuted))
        }
    }
}

/// The head of a group of notes: its fold chevron, its label and how many
/// notes it holds, then a + that starts a note already in the group.
struct TypeGroupHead: View {
    let lane: BoardLane
    let folded: Bool
    let toggle: () -> Void
    let add: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button {
                Haptics.selection()
                toggle()
            } label: {
                HStack(spacing: Tokens.space2) {
                    KoreIcon(name: "ChevronDown", size: 14)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .rotationEffect(.degrees(folded ? -90 : 0))
                    TypeGroupLabel(lane: lane)
                }
                .padding(.horizontal, Tokens.space2)
                .frame(minHeight: KoreLayout.target)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("\(lane.label), \(lane.rows.count)")
            .accessibilityValue(folded ? "Closed" : "Open")
            .accessibilityIdentifier("group-\(lane.label)")
            Spacer(minLength: 0)
            Button(action: add) {
                KoreIcon(name: "Plus", size: 18)
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .frame(width: KoreLayout.target, height: KoreLayout.target)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("New in \(lane.label)")
        }
        .padding(.leading, Tokens.space2)
    }
}

/// A pressed cell or row: a step in the surface ramp, nothing moves.
struct CellPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(Color(token: configuration.isPressed ? Tokens.surfaceActive : .clear))
    }
}

extension View {
    /// A table's hairline on one edge.
    func gridLine(_ edge: Edge, shown: Bool = true) -> some View {
        overlay(alignment: edge.gridAlignment) {
            Rectangle()
                .fill(Color(token: shown ? Tokens.border : .clear))
                .frame(width: edge == .leading || edge == .trailing ? 1 : nil,
                       height: edge == .top || edge == .bottom ? 1 : nil)
                .allowsHitTesting(false)
        }
    }
}

private extension Edge {
    var gridAlignment: Alignment {
        switch self {
        case .top: .top
        case .bottom: .bottom
        case .leading: .leading
        case .trailing: .trailing
        }
    }
}
