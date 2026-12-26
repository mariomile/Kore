import AppKit
import SwiftUI

/// What ties a row to the map beside it: each lights the other. Read in the
/// row, so a pointer on the map redraws the rows it changes and not the list.
struct GraphLight {
    let isLit: () -> Bool
    let set: (Bool) -> Void
}

/// A row of the lists beside the Graph's maps.
struct GraphRow: View {
    enum Face {
        case dot(Color)
        /// Nothing there yet, or a tag.
        case ring(Color)
        case icon(String)
    }

    let title: String
    let face: Face
    var trailing: String? = nil
    var isMissing = false
    var isLocked = false
    /// What it stands for is picked on the map.
    var isPicked = false
    var light: GraphLight? = nil
    var menu: (() -> [MenuAction])? = nil
    /// Nil opens the menu: there is no page to go to.
    let action: (() -> Void)?
    @State private var isHovering = false
    @State private var spot = MenuAnchor.Spot()

    var body: some View {
        let isLit = isHovering || light?.isLit() == true
        Button { if let action { action() } else { popUp() } } label: {
            HStack(spacing: MacTokens.space2) {
                switch face {
                case .dot(let color): GraphRowDot(color: color, isRing: false)
                case .ring(let color): GraphRowDot(color: color, isRing: true)
                case .icon(let name): KoreIcon(name: name, size: 14).foregroundStyle(MacTokens.textSecondary)
                }
                Text(title).font(MacTokens.row).foregroundStyle(isMissing ? MacTokens.textSecondary : MacTokens.text).lineLimit(1)
                if isLocked { KoreIcon(name: "Lock", size: 12, spoken: "Private").foregroundStyle(MacTokens.textMuted) }
                Spacer(minLength: MacTokens.space1)
                if let trailing {
                    Text(trailing).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).monospacedDigit().fixedSize()
                }
            }
            .padding(.leading, MacTokens.space2)
            .padding(.trailing, menu == nil ? MacTokens.space2 : 32)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous)
                .fill(isPicked ? MacTokens.surfaceActive : isLit ? MacTokens.surfaceHover : .clear).toneFade(isLit))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .rowFocusRing(radius: MacTokens.radiusMd)
        .overlay(alignment: .trailing) {
            if menu != nil {
                QuietRowButton(icon: "MoreHorizontal", size: 14, help: "Options", isFull: isHovering, action: popUp)
                    .background(MenuAnchor(spot: spot))
                    .padding(.trailing, 2)
            }
        }
        .onPointer { inside in
            isHovering = inside
            light?.set(inside)
        }
        .contextMenu { if let menu { MenuItems(items: menu()) } }
        .accessibilityLabel(isMissing ? "\(title), no note yet" : title)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityIdentifier("graph.row")
    }

    /// Under the row's button, whether the pointer or a key asked for it.
    private func popUp() { if let menu { spot.pop(NSMenu(menu())) } }
}

/// A row for a note not linked yet: its name and what brings it here.
struct GraphIdeaLabel: View {
    let title: String
    let detail: String
    let color: Color

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            GraphRowDot(color: color, isRing: true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(MacTokens.row).foregroundStyle(MacTokens.text)
                Text(detail).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.leading, MacTokens.space2)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
    }
}

/// Rows under a quiet heading.
struct GraphSection<Rows: View>: View {
    let title: String
    var count: Int? = nil
    var light: ((Bool) -> Void)? = nil
    @ViewBuilder let rows: () -> Rows

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space1) {
            HStack(spacing: MacTokens.space2) {
                Text(title).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
                if let count { Text(count.formatted()).foregroundStyle(MacTokens.textMuted).monospacedDigit() }
            }
            .font(MacTokens.meta)
            .padding(.leading, MacTokens.space2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onPointer { light?($0) }
            VStack(alignment: .leading, spacing: 0, content: rows)
        }
    }
}

/// A sentence where rows would be.
struct GraphWords: View {
    let words: String

    init(_ words: String) { self.words = words }

    var body: some View {
        Text(words).font(MacTokens.row).foregroundStyle(MacTokens.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, MacTokens.space2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A row's own button: always there, faint until the row or the button is
/// pointed at or the keyboard is on it.
struct QuietRowButton: View {
    let icon: String
    let size: CGFloat
    let help: String
    let isFull: Bool
    let action: () -> Void
    @FocusState private var hasKeys: Bool

    var body: some View {
        StripButton(icon: icon, size: size, muted: true, help: help, action: action)
            .focused($hasKeys)
            .rowFocusRing(radius: 14)
            .opacity(isFull || hasKeys ? 1 : 0.45)
            .toneFade(isFull || hasKeys)
    }
}

private struct GraphRowDot: View {
    let color: Color
    let isRing: Bool

    var body: some View {
        Circle().strokeBorder(color, lineWidth: 1.5)
            .background(Circle().fill(isRing ? Color.clear : color))
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }
}
