import SwiftUI

/// What a held tab offers: where it was lately, and in the last row, nearest
/// the finger, what it makes new.
struct HoldMenu {
    /// A row: what it opens or starts.
    struct Item: Identifiable {
        /// What the row opens (a path, a chat, a day): two rows may share a title.
        let id: String
        let title: String
        var icon = "Plus"
        /// The note it opens, whose picture stands in for the icon.
        var note: NoteSummary?
        let action: () -> Void
    }

    var heading = ""
    var rows: [Item] = []
    /// Said when there are no rows.
    var empty: String?
    /// The last row, with the round +.
    var add: Item?

    var items: [Item] { rows + [add].compactMap(\.self) }
}

/// The held tab's menu: its heading, its rows, the round + last.
struct HoldMenuCard: View {
    static let width: CGFloat = 280

    let menu: HoldMenu
    /// The row under the finger.
    let lit: String?
    let pick: (HoldMenu.Item) -> Void
    /// Where each row stands on screen, by its id.
    let placed: (String, CGRect) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(menu.heading)
                .font(.kore(.secondary))
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .padding(.horizontal, Tokens.space3)
                .padding(.top, Tokens.space2)
                .padding(.bottom, Tokens.space1)
                .accessibilityAddTraits(.isHeader)
            if menu.rows.isEmpty, let empty = menu.empty {
                Text(empty)
                    .font(.kore(.row))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .padding(.horizontal, Tokens.space3)
                    .frame(minHeight: KoreLayout.target)
            }
            ForEach(menu.items) { item in
                Button { pick(item) } label: { HoldMenuRow(item: item, adds: item.id == menu.add?.id, lit: lit == item.id) }
                    .buttonStyle(.plain)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { placed(item.id, $0) }
                    .accessibilityIdentifier("tab-hold-\(item.title)")
            }
        }
        .floatingMenuCard(width: Self.width, radius: 22)
        .accessibilityIdentifier("tab-hold-menu")
    }
}

/// A row of the menu: the icon, the note's picture or the round +, all on one
/// column, then the name, cut at its end when it is long.
private struct HoldMenuRow: View {
    let item: HoldMenu.Item
    let adds: Bool
    let lit: Bool

    /// The + and a picture are wider than the icons' column and stand on its middle.
    private static let disc: CGFloat = 28

    var body: some View {
        HStack(spacing: Tokens.space3) {
            mark
                .frame(width: Self.disc, height: Self.disc)
                .padding(.horizontal, (KoreLayout.glyphSize - Self.disc) / 2)
            Text(item.title)
                .font(.kore(.row))
                .foregroundStyle(Color(token: Tokens.text))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Tokens.space3)
        .frame(minHeight: KoreLayout.target)
        .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: lit ? Tokens.surfaceHover : .clear)))
        .contentShape(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous))
    }

    @ViewBuilder private var mark: some View {
        if adds {
            KoreIcon(name: item.icon, size: 18)
                .foregroundStyle(Color(token: Tokens.surfaceApp))
                .frame(width: Self.disc, height: Self.disc)
                .background(Circle().fill(Color(token: Tokens.text)))
        } else if let note = item.note {
            NoteLookReader(note: note) { look in
                if let picture = look?.picture {
                    CardPicture(file: picture.file)
                        .clipShape(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous))
                } else {
                    icon
                }
            }
        } else {
            icon
        }
    }

    private var icon: some View {
        KoreIcon(name: item.icon, size: KoreLayout.glyphSize).foregroundStyle(Color(token: Tokens.textSecondary))
    }
}
