import SwiftUI
import UIKit

/// The days of a month, a tile each, for MonthZoom. Drawn by UIKit: 42 tiles
/// of SwiftUI views have to be built and measured in the very frame the month
/// starts to grow, and take many frames' time; drawn, they are one picture each.
struct MonthTiles: UIViewRepresentable {
    let month: Date
    /// The day it zoomed out from.
    let origin: Date
    let digests: [Date: DayDigest]
    let open: (Date) -> Void
    /// Pinched open between two tiles.
    let close: () -> Void

    func makeUIView(context: Context) -> MonthTilesView { MonthTilesView() }

    func updateUIView(_ view: MonthTilesView, context: Context) {
        view.open = open
        view.close = close
        let calendar = Calendar.current
        view.show(MonthGrid.weeks(of: month).joined().map { day in
            MonthTile.Face(day: day, digest: digests[day],
                           inMonth: calendar.isDate(day, equalTo: month, toGranularity: .month),
                           isToday: calendar.isDateInToday(day),
                           isOrigin: calendar.isDate(day, inSameDayAs: origin))
        })
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MonthTilesView, context: Context) -> CGSize? {
        proposal.width.map { CGSize(width: $0, height: MonthTilesView.height(weeks: MonthGrid.weeks(of: month).count)) }
    }
}

final class MonthTilesView: UIView {
    var open: (Date) -> Void = { _ in }
    var close: () -> Void = {}
    private static let gap: CGFloat = 4
    private var tiles: [MonthTile] = []
    /// The tile a pinch is opening over, grown a little under the fingers.
    private weak var pinched: MonthTile?

    override init(frame: CGRect) {
        super.init(frame: frame)
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:))))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static func height(weeks: Int) -> CGFloat { CGFloat(weeks) * (MonthTile.height + gap) - gap }

    /// Another month, or what its days hold, fades in over what was there.
    func show(_ faces: [MonthTile.Face]) {
        guard faces != tiles.map(\.face) else { return }
        guard !tiles.isEmpty else { return set(faces) }
        UIView.transition(with: self, duration: KoreTokensGen.Motion.fade, options: [.transitionCrossDissolve, .allowUserInteraction]) {
            self.set(faces)
        }
    }

    private func set(_ faces: [MonthTile.Face]) {
        while tiles.count > faces.count { tiles.removeLast().removeFromSuperview() }
        for (index, face) in faces.enumerated() {
            if index < tiles.count { tiles[index].face = face } else { add(MonthTile(face)) }
        }
        setNeedsLayout()
    }

    private func add(_ tile: MonthTile) {
        tile.addAction(UIAction { [weak self, weak tile] _ in
            guard let tile else { return }
            Haptics.selection()
            self?.open(tile.face.day)
        }, for: .touchUpInside)
        tiles.append(tile)
        addSubview(tile)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = (bounds.width - 6 * Self.gap) / 7
        for (index, tile) in tiles.enumerated() {
            // Not the frame: a pressed tile is scaled.
            tile.bounds.size = CGSize(width: width, height: MonthTile.height)
            tile.center = CGPoint(x: CGFloat(index % 7) * (width + Self.gap) + width / 2,
                                  y: CGFloat(index / 7) * (MonthTile.height + Self.gap) + MonthTile.height / 2)
        }
    }

    /// Pinch open over a tile: that day. Between two: back to the day.
    @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            let point = gesture.location(in: self)
            pinched = tiles.first { $0.frame.contains(point) }
        case .changed:
            pinched?.isOpening = gesture.scale > 1.05
        default:
            let tile = pinched
            tile?.isOpening = false
            pinched = nil
            guard gesture.state == .ended, gesture.scale > 1.15 else { return }
            if let tile { open(tile.face.day) } else { close() }
        }
    }
}

/// A day of the month: its number, its first words, what was done and is due.
final class MonthTile: UIControl {
    struct Face: Equatable {
        let day: Date
        let digest: DayDigest?
        let inMonth: Bool
        let isToday: Bool
        let isOrigin: Bool
    }

    static let height: CGFloat = 72
    private static let radius: CGFloat = 10
    private static let padding: CGFloat = 5
    private static let gap: CGFloat = 2
    private static let numberFont = Tokens.inter(13, .semibold).tabular
    private static let previewFont = Tokens.inter(9)
    private static let countFont = Tokens.inter(9, .medium).tabular

    var face: Face { didSet { if face != oldValue { dress() } } }
    /// Under a pinch that opens it.
    var isOpening = false { didSet { if isOpening != oldValue { settle() } } }

    init(_ face: Face) {
        self.face = face
        super.init(frame: .zero)
        isOpaque = false
        contentMode = .redraw
        // 42 of them in the frame the month starts to grow: drawn off the main thread.
        layer.drawsAsynchronously = true
        layer.cornerRadius = Self.radius
        layer.cornerCurve = .continuous
        isAccessibilityElement = true
        dress()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func dress() {
        backgroundColor = face.digest.map { !$0.isEmpty } ?? false ? Tokens.surfaceHover : .clear
        alpha = face.inMonth ? 1 : 0.4
        accessibilityTraits = face.isToday ? [.button, .selected] : .button
        setNeedsDisplay()
    }

    // MARK: Pressed

    override var isHighlighted: Bool { didSet { if isHighlighted != oldValue { settle() } } }

    /// As PressScaleStyle: a press gives a little, a pinch swells it.
    private func settle() {
        let scale = isOpening ? 1.08 : isHighlighted ? 0.92 : 1
        let spring = KoreTokensGen.Motion.snappy
        UIView.koreAnimate(springDuration: spring.duration, bounce: 1 - spring.damping, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
    }

    // MARK: Drawn

    override func draw(_ rect: CGRect) {
        let inner = bounds.insetBy(dx: Self.padding, dy: Self.padding)
        let number = "\(Calendar.current.component(.day, from: face.day))"
        number.draw(at: inner.origin, withAttributes: [.font: Self.numberFont, .foregroundColor: face.isToday ? Tokens.accent : Tokens.text])
        let marks = face.digest?.marks.prefix(2) ?? []
        if let preview = face.digest?.preview, !preview.isEmpty {
            let lines: CGFloat = marks.isEmpty ? 3 : 2
            let room = CGRect(x: inner.minX, y: inner.minY + ceil(Self.numberFont.lineHeight) + Self.gap,
                              width: inner.width, height: ceil(Self.previewFont.lineHeight * lines))
            preview.draw(with: room, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                         attributes: [.font: Self.previewFont, .foregroundColor: Tokens.textMuted], context: nil)
        }
        draw(marks, along: inner)
        outline()
    }

    private func draw(_ marks: ArraySlice<DayDigest.Mark>, along inner: CGRect) {
        let line = ceil(Self.countFont.lineHeight), icon: CGFloat = 9
        var x = inner.minX
        for mark in marks {
            UIImage.kore(mark.icon, size: icon)?.withTintColor(Tokens.textMuted)
                .draw(in: CGRect(x: x, y: inner.maxY - (line + icon) / 2, width: icon, height: icon))
            x += icon + Self.gap
            let count = "\(mark.count)" as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: Self.countFont, .foregroundColor: Tokens.textMuted]
            count.draw(at: CGPoint(x: x, y: inner.maxY - line), withAttributes: attributes)
            x += ceil(count.size(withAttributes: attributes).width) + Self.gap
        }
    }

    /// Today in the accent, the day the month opened from in a quiet line.
    private func outline() {
        guard face.isToday || face.isOrigin else { return }
        let width: CGFloat = face.isToday ? 2 : 1
        let path = UIBezierPath(roundedRect: bounds.insetBy(dx: width / 2, dy: width / 2), cornerRadius: Self.radius - width / 2)
        path.lineWidth = width
        (face.isToday ? Tokens.accent : Tokens.textMuted.withAlphaComponent(0.4)).setStroke()
        path.stroke()
    }

    // MARK: Spoken, put into words only when something asks

    override var accessibilityIdentifier: String? {
        get { "month-day-\(TaskDates.iso.string(from: face.day))" }
        set {}
    }

    override var accessibilityLabel: String? {
        get {
            var parts = [face.day.formatted(.dateTime.weekday(.wide).day().month(.wide))]
            if let digest = face.digest {
                if !digest.preview.isEmpty { parts.append(digest.preview) }
                if digest.tasksDone > 0 { parts.append("\(digest.tasksDone) done") }
                if digest.tasksDue > 0 { parts.append("\(digest.tasksDue) due") }
                if digest.notesMade > 0 { parts.append("\(digest.notesMade) \(digest.notesMade == 1 ? "note" : "notes") made") }
            }
            return parts.joined(separator: ", ")
        }
        set {}
    }
}

private extension DayDigest {
    struct Mark { let icon: String; let count: Int }

    /// What the tile counts, the most telling first.
    var marks: [Mark] {
        let due = tasksDue > 0 ? tasksDue : tasksTotal - tasksDone
        return [Mark(icon: "CheckCircle", count: tasksDone), Mark(icon: "CalendarClock", count: due), Mark(icon: "NotePlus", count: notesMade)]
            .filter { $0.count > 0 }
    }
}

private extension UIFont {
    /// Digits all one width.
    var tabular: UIFont {
        let digits: [UIFontDescriptor.FeatureKey: Int] = [.type: kNumberSpacingType, .selector: kMonospacedNumbersSelector]
        return UIFont(descriptor: fontDescriptor.addingAttributes([.featureSettings: [digits]]), size: pointSize)
    }
}
