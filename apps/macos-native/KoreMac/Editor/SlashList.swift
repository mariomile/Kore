import SwiftUI

/// What the slash card lists and which command is lit.
@Observable
final class SlashModel {
    /// The vault's types, for the glyph over each one's views.
    @ObservationIgnored var types: [NoteType] = []
    var commands: [SlashCommand] = []
    var lit = LitRow() {
        didSet { if lit.index != oldValue.index { onLit() } }
    }
    /// The window has room for the preview beside the list.
    var showsPreview = true
    /// What each view shows, by its type's tag then its id, once read.
    var glances: [String: [String: ViewGlance]] = [:]
    /// What each template would write, by its path, once lit.
    var templates: [String: String] = [:]
    @ObservationIgnored var pick: (SlashCommand) -> Void = { _ in }
    @ObservationIgnored var onLit: () -> Void = {}

    var litCommand: SlashCommand? { commands.indices.contains(lit.index) ? commands[lit.index] : nil }
}

/// The slash menu's card: a rounded surface of 32 pt rows under their
/// headings, each its glyph, its name and the Markdown it writes, muted on
/// the right; beside them, what the lit one makes.
struct SlashList: View {
    let model: SlashModel
    static let width: CGFloat = 264
    private static let headingHeight: CGFloat = 28
    /// Taller lists scroll; with a preview the card keeps room for it.
    private static let heights: ClosedRange<CGFloat> = 224...392

    /// The card's size with `sections` in it.
    static func size(_ sections: [SlashSection], showsPreview: Bool) -> CGSize {
        let rows = sections.reduce(0) { $0 + $1.range.count }
        let height = 2 * TypedCard.inset + CGFloat(sections.count) * headingHeight + CGFloat(rows) * TypedCard.rowHeight
        return CGSize(width: showsPreview ? width + SlashPreview.width : width,
                      height: min(max(height, showsPreview ? heights.lowerBound : 0), heights.upperBound))
    }

    var body: some View {
        HStack(spacing: 0) {
            list.frame(width: Self.width)
            if model.showsPreview {
                SlashPreview(model: model).frame(width: SlashPreview.width)
            }
        }
        .background(MacTokens.surface, in: RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).strokeBorder(MacTokens.border).allowsHitTesting(false))
        .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
    }

    private var list: some View {
        ScrollViewReader { proxy in
            PageScroll {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(SlashCommand.sections(model.commands).enumerated()), id: \.offset) { _, section in
                        heading(section.group).id(Self.heading(over: section.range.lowerBound))
                        rows(section.range)
                    }
                }
                .padding(TypedCard.inset)
            }
            .scrollIndicators(.never)
            .onChange(of: model.lit.index) { _, place in
                // The first row of a group brings its heading along.
                let starts = SlashCommand.sections(model.commands).contains { $0.range.lowerBound == place }
                if starts { proxy.scrollTo(Self.heading(over: place)) }
                proxy.scrollTo(place)
            }
        }
    }

    private static func heading(over place: Int) -> String { "heading-\(place)" }

    private func heading(_ group: SlashGroup) -> some View {
        HStack(spacing: 6) {
            if case .views(let type) = group, let own = model.types.first(where: { $0.tag == type.tag }) { TypeGlyph(type: own, size: 14) }
            Text(group.title).font(MacTokens.font(MacTokens.text2xs, .medium)).foregroundStyle(MacTokens.textMuted).lineLimit(1)
        }
        .padding(.horizontal, MacTokens.space2)
        .frame(height: Self.headingHeight)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("slash.heading")
    }

    // MARK: Rows

    private func rows(_ range: Range<Int>) -> some View {
        ForEach(range, id: \.self) { place in
            // A shorter list can reach a row before it reaches the list around it.
            if model.commands.indices.contains(place) {
                let command = model.commands[place]
                row(command, lit: place == model.lit.index)
                    .contentShape(Rectangle())
                    .id(place)
                    .onTapGesture { model.pick(command) }
                    .onContinuousHover { if case .active = $0, let lit = model.lit.pointed(at: place) { model.lit = lit } }
            }
        }
    }

    private func row(_ command: SlashCommand, lit: Bool) -> some View {
        HStack(spacing: MacTokens.space3) {
            KoreIcon(name: Self.icon(command), size: 16)
                .foregroundStyle(lit ? MacTokens.accent : MacTokens.textSecondary)
            Text(Self.title(command))
                .font(MacTokens.font(MacTokens.textSm))
                .foregroundStyle(MacTokens.text)
                .lineLimit(1)
            Spacer(minLength: MacTokens.space2)
            Text(Self.hint(command))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(MacTokens.textMuted)
                .lineLimit(1)
        }
        .padding(.horizontal, MacTokens.space2)
        .frame(height: TypedCard.rowHeight)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(lit ? MacTokens.surfaceHover : .clear))
        .accessibilityElement(children: .combine)
        .accessibilityHint(command.about)
        .accessibilityIdentifier(Self.identifier(command))
    }

    private static func identifier(_ command: SlashCommand) -> String {
        if case .view = command { "slash.view" } else { "slash.row" }
    }

    /// The Mac draws a callout with Tauri's glyph for its kind; a picture
    /// comes from disk, not Photos.
    static func icon(_ command: SlashCommand) -> String {
        if case .callout(let kind) = command { return MacBlock(kind: kind, first: true, last: true).icon }
        return command.icon
    }

    /// Under its heading a callout is its kind alone.
    static func title(_ command: SlashCommand) -> String {
        switch command {
        case .image: "Image"
        case .callout(let kind): kind.capitalized
        default: command.title
        }
    }

    /// The heading already says what a template and a type are.
    private static func hint(_ command: SlashCommand) -> String {
        switch command {
        case .template, .type: ""
        default: command.hint
        }
    }
}

extension ViewGlancePicture.Look {
    @MainActor static var mac: Self {
        Self(ground: MacTokens.surfaceApp, edge: MacTokens.border, text: MacTokens.textSecondary, mark: MacTokens.textSecondary,
             tile: MacTokens.surfaceActive, line: MacTokens.font(8.5), dot: MacTokens.optionDot)
    }
}
