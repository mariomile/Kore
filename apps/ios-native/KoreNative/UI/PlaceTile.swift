import SwiftUI

/// A place as a tile, two to a row: its icon or its note's picture, its name,
/// and what it holds under it.
struct PlaceTile: View {
    var icon = "Folder"
    var glyph: String? = nil
    let title: String
    var subtitle: String? = nil
    /// The pinned note it stands for, whose picture takes the icon's place.
    var note: NoteSummary? = nil
    @Environment(\.colorScheme) private var scheme

    /// Between two tokens, as on the approved page.
    static let height: CGFloat = 64
    private static let slot: CGFloat = 40

    var body: some View {
        HStack(spacing: Tokens.space3) {
            mark
                .frame(width: Self.slot, height: Self.slot)
                .background(Color(token: Tokens.surfaceHover))
                .clipShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.kore(.control, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(subtitle == nil ? 2 : 1)
                    .multilineTextAlignment(.leading)
                if let subtitle {
                    Text(subtitle)
                        .font(.kore(.secondary))
                        .monospacedDigit()
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Tokens.space3)
        .frame(maxWidth: .infinity, minHeight: Self.height)
        .background(Self.shape.fill(Color(token: Tokens.surface)))
        .decoration { if scheme == .dark { Self.shape.strokeBorder(Color(token: Tokens.border)) } }
        .contentShape(Self.shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(subtitle.map { "\(title), \($0)" } ?? title)
    }

    static var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Tokens.radius2xl * 1.25, style: .continuous) }

    @ViewBuilder private var mark: some View {
        if let note {
            NoteLookReader(note: note) { look in
                if let picture = look?.picture { CardPicture(file: picture.file) } else { sign }
            }
        } else {
            sign
        }
    }

    private var sign: some View { PlaceGlyph(symbol: icon, glyph: glyph) }
}

/// Tiles two to a row, all of one row as tall as its tallest; an odd last one
/// takes the whole row.
struct TilePairs: Layout {
    var spacing: CGFloat = Tokens.space3

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        let heights = rows(subviews, width: width).map(\.height)
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(0, heights.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var top = bounds.minY
        for row in rows(subviews, width: proposal.width ?? bounds.width) {
            var left = bounds.minX
            for tile in row.tiles {
                tile.place(at: CGPoint(x: left, y: top), proposal: ProposedViewSize(width: row.width, height: row.height))
                left += row.width + spacing
            }
            top += row.height + spacing
        }
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> [(tiles: [LayoutSubview], width: CGFloat, height: CGFloat)] {
        stride(from: 0, to: subviews.count, by: 2).map { start in
            let tiles = Array(subviews[start..<min(start + 2, subviews.count)])
            let each = max(0, tiles.count == 1 ? width : (width - spacing) / 2)
            let height = tiles.map { $0.sizeThatFits(ProposedViewSize(width: each, height: nil)).height }.max() ?? 0
            return (tiles, each, height)
        }
    }
}
