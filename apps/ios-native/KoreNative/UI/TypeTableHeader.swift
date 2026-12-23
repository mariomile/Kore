import SwiftUI
import UIKit

/// The columns' names. A tap opens the column's menu; the sorted one is in
/// full ink with its arrow.
struct TypeTableHeader: View {
    let plot: TypeTablePlot
    let lens: SavedView
    let commands: TypeViewCommands

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                title
                ForEach(plot.pinned) { cell($0) }
            }
            .background(Color(token: Tokens.surfaceApp))
            .pinnedToLeading(plot.titleStays)
            ForEach(plot.sliding) { cell($0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: TypeTablePlot.headerHeight)
        .background(alignment: .bottom) {
            // Reaches up behind the status bar, so no row shows above the names.
            Color(token: Tokens.surfaceApp).frame(height: TypeTablePlot.headerHeight + 120)
        }
        .gridLine(.bottom)
    }

    private var title: some View {
        let sort = sort(ViewSort.title)
        return ColumnName(name: "Title", key: "title", kind: "text", sort: sort, leading: Tokens.space4,
                          menu: [TypeViewMenu.sort(ViewSort.title, kind: "text", sort: sort, commands: commands)])
            .frame(width: TypeTablePlot.titleWidth, height: TypeTablePlot.headerHeight)
            .gridLine(.trailing, shown: !plot.columns.isEmpty)
    }

    private func cell(_ column: TypeTablePlot.Column) -> some View {
        let sort = sort(column.id)
        return ColumnName(name: column.property.name, key: column.id, kind: column.property.type, sort: sort, trailing: column.trailing,
                          menu: TypeViewMenu.column(column.property, sort: sort, commands: commands))
            .frame(width: column.width, height: TypeTablePlot.headerHeight)
            .gridLine(.trailing, shown: column != plot.columns.last)
    }

    /// The view's first sort, when it is by this column.
    private func sort(_ key: String) -> ViewSort? { lens.sorts.first.flatMap { $0.key == key ? $0 : nil } }
}

/// One column's name, a button that opens its menu. UIKit's, because a table
/// builds one per field as it opens and SwiftUI's `Menu` is a page of its own
/// inside a button.
private struct ColumnName: UIViewRepresentable {
    let name: String
    let key: String
    let kind: String
    let sort: ViewSort?
    var leading = TypeTablePlot.cellPadding
    var trailing = false
    let menu: [[TypeMenuItem]]

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(configuration: .plain())
        button.showsMenuAsPrimaryAction = true
        button.accessibilityIdentifier = "column-\(key)"
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        var look = UIButton.Configuration.plain()
        look.attributedTitle = AttributedString(name, attributes: AttributeContainer([.font: Tokens.role(.secondary, .medium)]))
        look.titleLineBreakMode = .byTruncatingTail
        look.baseForegroundColor = sort == nil ? Tokens.textSecondary : Tokens.text
        look.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: leading, bottom: 0, trailing: TypeTablePlot.cellPadding)
        if let sort {
            look.image = UIImage.kore(sort.ascending ? "ArrowUp" : "ArrowDown", size: 14)
            look.imagePlacement = .trailing
            look.imagePadding = Tokens.space1
        }
        button.configuration = look
        button.contentHorizontalAlignment = trailing ? .trailing : .leading
        button.menu = .lines(menu)
        button.accessibilityLabel = name
        let words = TypeLens.sortWords(kind)
        button.accessibilityValue = sort.map { $0.ascending ? words.ascending : words.descending } ?? ""
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIButton, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}
