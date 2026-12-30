import CoreText
import UIKit

/// One cell, drawn as `TypeValue` draws it.
final class TypeCellView: UIView {
    /// All it draws, so a cell that says the same is not drawn again.
    private struct Look: Equatable {
        enum Value: Equatable {
            case title(String)
            case words(String, UIColor)
            case labels([Label])
            case tick(Bool)
        }

        struct Label: Equatable {
            let text: String
            let color: OptionColor
        }

        let value: Value
        var trailing = false
        /// The line on its right edge.
        let line: Bool
    }

    /// The field it shows; nil for the title.
    private(set) var property: SchemaProperty?
    private var look: Look? { didSet { if look != oldValue { setNeedsDisplay() } } }
    /// A step in the surface ramp, nothing moves.
    var isPressed = false { didSet { backgroundColor = isPressed ? Tokens.surfaceActive : .clear } }

    /// The title is flying to its place (TitleFlight).
    var isAway = false { didSet { if isAway != oldValue { setNeedsDisplay() } } }

    /// What VoiceOver offers in place of the long press.
    var menu: () -> [TypeMenuItem] = { [] }

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            menu().map { item in
                UIAccessibilityCustomAction(name: item.title) { _ in
                    item.run()
                    return true
                }
            }
        }
        set {}
    }

    /// A long text shows its start: drawing all of it would cost a frame.
    private static let longest = 160
    /// Text in a box a hair too low is not drawn at all.
    private static let slack: CGFloat = 4
    private static let digits: [UIFontDescriptor.FeatureKey: Int] = [.type: kNumberSpacingType, .selector: kMonospacedNumbersSelector]

    init() {
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityTraits = .button
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) { (cell: TypeCellView, _) in cell.setNeedsDisplay() }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(titleOf row: TypeRow, line: Bool) {
        let title = row.note.displayTitle
        property = nil
        look = Look(value: .title(title), line: line)
        accessibilityLabel = title
    }

    func show(_ row: TypeRow, _ column: TypeTablePlot.Column, in plot: TypeTablePlot) {
        let property = column.property, title = row.note.displayTitle
        self.property = property
        look = Look(value: Self.value(row, column, finished: plot.finished.contains(row.id)), trailing: column.trailing, line: column.id != plot.columns.last?.id)
        accessibilityLabel = "\(title), \(property.name)"
        accessibilityValue = row.values[property.key].map { $0.items.map(NoteField.linkLabel).joined(separator: ", ") } ?? ""
        accessibilityIdentifier = "cell-\(title)-\(property.key)"
    }

    private static func value(_ row: TypeRow, _ column: TypeTablePlot.Column, finished: Bool) -> Look.Value {
        let property = column.property, value = TypeLens.value(row, property)
        switch property.type {
        case "checkbox":
            return .tick(TypeLens.cell(row, property).checked)
        case "select", "status", "multiselect":
            let options = value?.items.filter { !$0.isEmpty } ?? []
            return .labels(options.map { Look.Label(text: $0, color: OptionColor.of($0, colors: column.colors)) })
        default:
            let late = column.deadline && !finished && value.map { DayWords.isPast(stored: $0.text) } == true
            let words = TypeLens.words(value, property.type).prefix(longest).replacingOccurrences(of: "\n", with: " ")
            return .words(words, late ? Tokens.destructive : TypeValue.ink(property))
        }
    }

    // MARK: Drawing

    override func draw(_ rect: CGRect) {
        guard let look else { return }
        switch look.value {
        case .title(let text): draw(title: text)
        case .words(let text, let ink): draw(words: text, ink, trailing: look.trailing)
        case .labels(let labels): draw(labels)
        case .tick(let on):
            let color = on ? Tokens.accent : Tokens.textMuted
            UIImage.kore(on ? "CheckCircle" : "Circle", size: 20)?.withTintColor(color.resolvedColor(with: traitCollection))
                .draw(in: CGRect(x: TypeTablePlot.cellPadding, y: (bounds.height - 20) / 2, width: 20, height: 20))
        }
        if look.line {
            Tokens.border.setFill()
            UIBezierPath(rect: CGRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height)).fill()
        }
    }

    private static let titleOptions: NSStringDrawingOptions = [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
    private static func words(ofTitle title: String) -> NSAttributedString {
        NSAttributedString(string: title, attributes: [.font: Tokens.role(.control, .medium), .foregroundColor: Tokens.text])
    }

    /// Where a title's words go in a cell of `size`.
    static func titleBox(_ title: String, in size: CGSize) -> CGRect {
        let room = CGSize(width: size.width - Tokens.space4 - TypeTablePlot.cellPadding, height: Tokens.role(.control, .medium).lineHeight * CGFloat(TypeTablePlot.titleLines) + slack)
        let height = min(room.height, words(ofTitle: title).boundingRect(with: room, options: titleOptions, context: nil).height.rounded(.up))
        return CGRect(x: Tokens.space4, y: (size.height - height) / 2, width: room.width, height: height)
    }

    private func draw(title: String) {
        guard !isAway else { return }
        Self.words(ofTitle: title).draw(with: Self.titleBox(title, in: bounds.size), options: Self.titleOptions, context: nil)
    }

    private func draw(words text: String, _ ink: UIColor, trailing: Bool) {
        let font = Tokens.role(.control)
        let descriptor = font.fontDescriptor.addingAttributes([.featureSettings: [Self.digits]])
        let line = CGRect(x: TypeTablePlot.cellPadding, y: 0, width: bounds.width - 2 * TypeTablePlot.cellPadding, height: bounds.height)
        draw(text, UIFont(descriptor: descriptor, size: font.pointSize), ink, in: line, trailing ? .right : .natural)
    }

    private func draw(_ labels: [Look.Label]) {
        let font = Tokens.role(.secondary, .medium)
        var left = TypeTablePlot.cellPadding
        for label in labels {
            let room = bounds.width - TypeTablePlot.cellPadding - left - 2 * OptionLabel.padding
            guard room > font.pointSize else { break }
            let width = min(room, (label.text as NSString).size(withAttributes: [.font: font]).width.rounded(.up))
            let height = font.lineHeight.rounded(.up) + 2 * OptionLabel.rise
            let wash = CGRect(x: left, y: ((bounds.height - height) / 2).rounded(), width: width + 2 * OptionLabel.padding, height: height)
            Tokens.optionWash(label.color).setFill()
            UIBezierPath(roundedRect: wash, cornerRadius: Tokens.radiusMd).fill()
            draw(label.text, font, Tokens.optionInk(label.color), in: wash.insetBy(dx: OptionLabel.padding, dy: 0), .natural)
            left = wash.maxX + Tokens.space1
        }
    }

    /// One line, centred up and down in `box`, cut with an ellipsis.
    private func draw(_ text: String, _ font: UIFont, _ ink: UIColor, in box: CGRect, _ alignment: NSTextAlignment) {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = .byTruncatingTail
        let line = CGRect(x: box.minX, y: box.midY - font.lineHeight / 2, width: box.width, height: font.lineHeight + Self.slack)
        (text as NSString).draw(in: line, withAttributes: [.font: font, .foregroundColor: ink, .paragraphStyle: style])
    }
}
