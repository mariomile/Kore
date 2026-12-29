import SwiftUI

/// What the slash card lists and which command is lit.
@Observable
final class SlashModel {
    /// The vault's types, for the glyph over each one's views.
    @ObservationIgnored var types: [NoteType] = []
    var commands: [SlashCommand] = []
    var lit = LitRow()
    /// What each view shows, by its type's tag then its id, once read.
    var glances: [String: [String: ViewGlance]] = [:]
    @ObservationIgnored var pick: (SlashCommand) -> Void = { _ in }
}

/// The slash menu's card: a rounded surface of 32 pt rows, each its glyph,
/// its name and the Markdown it writes, muted on the right; a type's views
/// are cards with their first notes drawn small.
struct SlashList: View {
    let model: SlashModel
    static let columns = 3
    private static let gap = MacTokens.space2
    private static let headingHeight: CGFloat = 28
    private static let cardHeight: CGFloat = ViewGlancePicture.height + 36
    /// Taller lists scroll.
    private static let maxHeight: CGFloat = 392

    /// The card's size with `parts` in it.
    static func size(_ parts: [SlashPart]) -> CGSize {
        var height = 2 * TypedCard.inset, width: CGFloat = 264, rows = 0
        for part in parts {
            switch part {
            case .rows(let range):
                rows += range.count
                height += CGFloat(range.count) * TypedCard.rowHeight
            case .cards(_, let range):
                let lines = CGFloat((range.count + columns - 1) / columns)
                height += headingHeight + lines * cardHeight + (lines - 1) * gap + MacTokens.space1
                width = 436
            }
        }
        // Rows alone stop where the other typed cards do.
        let limit = width == 264 ? CGFloat(TypedCard.maxRows) * TypedCard.rowHeight + 2 * TypedCard.inset : maxHeight
        return CGSize(width: width, height: min(height, limit))
    }

    var body: some View {
        ScrollViewReader { proxy in
            PageScroll {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(SlashCommand.parts(model.commands).enumerated()), id: \.offset) { _, part in
                        switch part {
                        case .rows(let range): rows(range)
                        case .cards(let type, let range): cards(type, range)
                        }
                    }
                }
                .padding(TypedCard.inset)
            }
            .scrollIndicators(.never)
            .onChange(of: model.lit.index) { _, place in proxy.scrollTo(place) }
        }
        .background(MacTokens.surface, in: RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).strokeBorder(MacTokens.border).allowsHitTesting(false))
        .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
    }

    // MARK: Rows

    private func rows(_ range: Range<Int>) -> some View {
        ForEach(range, id: \.self) { place in
            // A shorter list can reach a row before it reaches the list around it.
            if model.commands.indices.contains(place) {
                row(model.commands[place], lit: place == model.lit.index)
                    .modifier(Pickable(model: model, command: model.commands[place], place: place))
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
            Text(command.hint)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(MacTokens.textMuted)
                .lineLimit(1)
        }
        .padding(.horizontal, MacTokens.space2)
        .frame(height: TypedCard.rowHeight)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(lit ? MacTokens.surfaceHover : .clear))
    }

    /// The Mac draws a callout with Tauri's glyph for its kind; a picture
    /// comes from disk, not Photos.
    static func icon(_ command: SlashCommand) -> String {
        if case .callout(let kind) = command { return MacBlock(kind: kind, first: true, last: true).icon }
        return command.icon
    }

    static func title(_ command: SlashCommand) -> String {
        if case .image = command { return "Image" }
        return command.title
    }

    // MARK: Views

    private func cards(_ type: SlashType, _ range: Range<Int>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if let own = model.types.first(where: { $0.tag == type.tag }) { TypeGlyph(type: own, size: 14) }
                Text(type.name).font(MacTokens.font(MacTokens.text2xs, .medium)).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
            }
            .padding(.horizontal, MacTokens.space2)
            .frame(height: Self.headingHeight)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.gap), count: Self.columns), spacing: Self.gap) {
                ForEach(range, id: \.self) { place in
                    if model.commands.indices.contains(place), case .view(let view) = model.commands[place] {
                        SlashViewCard(view: view, glance: model.glances[type.tag]?[view.id ?? ""], lit: place == model.lit.index)
                            .frame(height: Self.cardHeight)
                            .modifier(Pickable(model: model, command: .view(view), place: place))
                    }
                }
            }
            .padding(.bottom, MacTokens.space1)
        }
    }
}

/// A command under the pointer: lit by it, picked by a click.
private struct Pickable: ViewModifier {
    let model: SlashModel
    let command: SlashCommand
    let place: Int

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .id(place)
            .onTapGesture { model.pick(command) }
            .onContinuousHover { if case .active = $0, let lit = model.lit.pointed(at: place) { model.lit = lit } }
    }
}

/// One of a type's views: its first notes drawn small, over its name and
/// how many it holds.
private struct SlashViewCard: View {
    let view: SlashView
    let glance: ViewGlance?
    let lit: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewGlancePicture(glance: glance, look: .mac)
            HStack(spacing: 6) {
                KoreIcon(name: view.layout.icon, size: 14).foregroundStyle(MacTokens.textSecondary)
                Text(view.name).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: 0)
                if let glance { Text("\(glance.count)").font(MacTokens.secondary).monospacedDigit().foregroundStyle(MacTokens.textMuted) }
            }
            .padding(.horizontal, MacTokens.space1)
        }
        .padding(.horizontal, MacTokens.space1)
        .padding(.top, MacTokens.space1)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(lit ? MacTokens.surfaceActive : .clear))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("slash.view")
    }
}

extension ViewGlancePicture.Look {
    @MainActor static var mac: Self {
        Self(ground: MacTokens.surfaceApp, edge: MacTokens.border, text: MacTokens.textSecondary, mark: MacTokens.textSecondary,
             tile: MacTokens.surfaceActive, line: MacTokens.font(8.5), dot: MacTokens.optionDot)
    }
}
