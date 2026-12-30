import SwiftUI

/// Draws a `ViewGlance` on both apps: a view's first notes in its layout,
/// small enough for a card that offers the view.
struct ViewGlancePicture: View {
    /// Each app's own tones and type.
    struct Look {
        let ground: Color, edge: Color, text: Color, mark: Color, tile: Color
        let line: Font
        let dot: (OptionColor) -> Color
    }

    static let height: CGFloat = 76
    /// Nil while its notes are read: the ground alone, at the same size.
    let glance: ViewGlance?
    let look: Look
    var height = Self.height

    var body: some View {
        drawing
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(height: height, alignment: .topLeading)
            .background(look.ground)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .decoration { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(look.edge) }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var drawing: some View {
        switch glance?.picture {
        case .lines(let lines): self.lines(lines)
        case .lanes(let lanes): self.lanes(lanes)
        case .cards(let count): tiles(count)
        case .days(let days): self.days(days)
        case .bars(let bars): self.bars(bars)
        case nil: Color.clear
        }
    }

    private func lines(_ lines: [ViewGlance.Line]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(lines.indices, id: \.self) { index in
                HStack(spacing: 5) {
                    Circle().fill(lines[index].color.map(look.dot) ?? look.tile).frame(width: 5, height: 5)
                    Text(lines[index].title).font(look.line).foregroundStyle(look.text).lineLimit(1)
                }
                .frame(height: 15)
            }
        }
    }

    private func lanes(_ lanes: [ViewGlance.Lane]) -> some View {
        HStack(alignment: .top, spacing: 4) {
            ForEach(lanes.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 4) {
                    Circle().fill(lanes[index].color.map(look.dot) ?? look.mark).frame(width: 5, height: 5)
                    ForEach(0..<lanes[index].cards, id: \.self) { _ in tile(radius: 3).frame(height: 11) }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    private func tiles(_ count: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 5) {
            ForEach(0..<count, id: \.self) { _ in tile(radius: 4).frame(height: 28) }
        }
    }

    private func days(_ days: [Bool]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 3) {
            ForEach(days.indices, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(days[index] ? look.mark : look.tile).frame(height: 12)
            }
        }
    }

    private func bars(_ bars: [ViewGlance.Bar]) -> some View {
        GeometryReader { area in
            VStack(alignment: .leading, spacing: 6) {
                ForEach(bars.indices, id: \.self) { index in
                    tile(radius: 3.5)
                        .frame(width: area.size.width * bars[index].width, height: 7)
                        .padding(.leading, area.size.width * bars[index].start)
                }
            }
        }
    }

    private func tile(radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(look.tile)
    }
}
