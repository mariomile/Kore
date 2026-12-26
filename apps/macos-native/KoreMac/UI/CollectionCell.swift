import SwiftUI

/// One field's value as its kind reads (collection-cell.tsx), in a table, on
/// a card or in a note's embedded view: options as coloured labels, days in
/// words, links as the names they point at.
struct CollectionCell: View {
    let value: FrontmatterValue?
    let property: SchemaProperty
    /// The colours of the field's options, worked out once by a table's column.
    var colors: [String: String]? = nil
    var font = MacTokens.secondary
    var ink = MacTokens.textSecondary
    /// A day in the past is overdue.
    var late = false

    var body: some View {
        switch property.type {
        case "checkbox":
            KoreIcon(name: checked ? "CheckCircle" : "Circle", size: 16)
                .foregroundStyle(checked ? MacTokens.accent : MacTokens.textMuted)
                .accessibilityLabel(property.name)
                .accessibilityValue(checked ? "On" : "Off")
        case "select", "status", "multiselect":
            let colors = colors ?? property.shownColors
            HStack(spacing: MacTokens.space1) {
                ForEach(Array((value?.items ?? []).filter { !$0.isEmpty }.enumerated()), id: \.offset) { _, item in
                    OptionBadge(option: item, colors: colors)
                }
            }
        default:
            Text(TypeLens.words(value, property.type))
                .font(font)
                .foregroundStyle(late && DayWords.isPast(stored: value?.text ?? "") ? MacTokens.destructive : ink)
                .monospacedDigit()
                .lineLimit(1)
        }
    }

    private var checked: Bool {
        if case let .bool(on) = value { return on }
        return value?.text.lowercased() == "true"
    }
}

/// A select option in its colour: a tinted label, radius 4.
struct OptionBadge: View {
    static let padding: CGFloat = 6

    let option: String
    var colors: [String: String] = [:]
    /// The colour itself, when whoever draws it knows it already.
    var color: OptionColor? = nil
    /// Truncates to the width it is offered (a card's chip) instead of
    /// keeping its whole text.
    var fits = false

    /// The width `option`'s badge takes when nothing holds it back.
    static func width(_ option: String) -> CGFloat {
        ceil((option as NSString).size(withAttributes: [.font: MacTokens.scaledInter(MacTokens.text2xs)]).width) + 2 * padding
    }

    var body: some View {
        let color = color ?? OptionColor.of(option, colors: colors)
        Text(option)
            .font(MacTokens.secondary)
            .foregroundStyle(MacTokens.optionInk(color))
            .lineLimit(1)
            .padding(.horizontal, Self.padding)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(MacTokens.optionWash(color)))
            .fixedSize(horizontal: !fits, vertical: true)
    }
}
