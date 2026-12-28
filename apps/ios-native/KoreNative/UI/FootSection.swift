import SwiftUI

/// A section at the foot of a page: incoming backlinks, On this day. One
/// header line that folds it, all there is while it is folded, and rows that
/// fold on their own.
struct FootSection<Options: View, Rows: View>: View {
    let title: String
    let count: Int
    let isOpen: Bool
    let toggle: () -> Void
    /// The menu at the header's right end, while the section is open.
    @ViewBuilder let options: Options
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Button(action: toggle) {
                    HStack(spacing: Tokens.space2) {
                        Text(title).font(.kore(.control, .medium))
                        Text(count, format: .number).font(.kore(.control)).monospacedDigit()
                        FoldChevron(isOpen: isOpen)
                    }
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .frame(maxWidth: .infinity, minHeight: KoreLayout.target, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityValue("\(count), \(isOpen ? "Expanded" : "Collapsed")")
                .accessibilityAddTraits(.isHeader)
                options
                    .opacity(isOpen ? 1 : 0)
                    .allowsHitTesting(isOpen)
                    .accessibilityHidden(!isOpen)
            }
            if isOpen {
                VStack(alignment: .leading, spacing: 0) { rows }
                    .transition(.foldReveal)
            }
        }
        .padding(.horizontal, KoreLayout.margin)
        .padding(.top, FootMetrics.top)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension FootSection where Options == EmptyView {
    init(title: String, count: Int, isOpen: Bool, toggle: @escaping () -> Void, @ViewBuilder rows: () -> Rows) {
        self.init(title: title, count: count, isOpen: isOpen, toggle: toggle, options: { EmptyView() }, rows: rows)
    }
}

/// The measures the sections share.
private enum FootMetrics {
    /// From one section to the next, or to the page's last words: 28 pt with
    /// the gap already between the two.
    static let top = Tokens.space3
    /// How far a pressed row's tone reaches past the text's column.
    static let spill = Tokens.space2
    /// Where a row's title starts, and the lines under it.
    static let words = KoreLayout.glyphSize + KoreLayout.glyphGap
    static let quoteSize = CGFloat(KoreTokensGen.Role.control.iPhone.size)
    static let quoteLine: CGFloat = 23
}

/// Points down over what is open, right beside what is folded.
private struct FoldChevron: View {
    let isOpen: Bool

    var body: some View {
        KoreIcon(name: "ChevronDown", size: 16)
            .foregroundStyle(Color(token: Tokens.textMuted))
            .rotationEffect(.degrees(isOpen ? 0 : -90))
    }
}

/// "Show 12 more", under a row's lines or a section's rows.
struct FootMore: View {
    let count: Int
    let show: () -> Void

    var body: some View {
        Button(action: show) {
            Text("Show \(count) more")
                .font(.kore(.control, .medium))
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .frame(minHeight: KoreLayout.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, FootMetrics.words)
    }
}

/// One source: its icon, its name, a chevron, and its lines underneath. The
/// name opens it, a line opens it at that line, the rest of the row folds it.
struct FootRow: View {
    let item: FootItem
    let isOpen: Bool
    let toggle: () -> Void
    /// Opens the source, at a line of it or as it is.
    let open: (SourceQuote?) -> Void
    /// Makes the change that draws the lines past the first ones, as the page moves for it.
    let grow: (() -> Void) -> Void

    /// The lines of one source drawn at first: a daily note can link a
    /// project a hundred times.
    private static let few = 12
    /// How many of a source's lines it shows when it opens.
    static func shown(of lines: Int) -> Int { min(lines, few) }
    @State private var showsAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FootRowHead(item: item, isOpen: isOpen, toggle: toggle) { open(nil) }
            if isOpen, !item.quotes.isEmpty { lines.transition(.foldReveal) }
        }
    }

    private var lines: some View {
        let shown = showsAll ? item.quotes[...] : item.quotes.prefix(Self.few)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, quote in
                QuoteLine(quote: quote) { open(quote) }
            }
            if shown.count < item.quotes.count {
                FootMore(count: item.quotes.count - shown.count) { grow { showsAll = true } }
            }
        }
        .padding(.bottom, Tokens.space2)
    }
}

private struct FootRowHead: View {
    let item: FootItem
    let isOpen: Bool
    let toggle: () -> Void
    let open: () -> Void

    private var folds: Bool { !item.quotes.isEmpty }

    var body: some View {
        HStack(spacing: 0) {
            SourceIcon(look: item.look)
                .padding(.trailing, KoreLayout.glyphGap)
                .allowsHitTesting(false)
            if folds {
                Button(action: open) { title.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                FoldChevron(isOpen: isOpen)
                    .padding(.leading, 6)
                    .allowsHitTesting(false)
            } else {
                title
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: Tokens.space3)
            if !item.detail.isEmpty {
                Text(item.detail)
                    .font(.kore(.secondary))
                    .monospacedDigit()
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .fixedSize()
                    .allowsHitTesting(false)
            }
        }
        .frame(minHeight: KoreLayout.target)
        .padding(.horizontal, FootMetrics.spill)
        .background {
            Button(action: folds ? toggle : open) { Color.clear.contentShape(Rectangle()) }
                .buttonStyle(RowTone())
                .accessibilityLabel(folds ? "\(isOpen ? "Collapse" : "Expand") \(item.look.title)" : item.look.title)
        }
        .padding(.horizontal, -FootMetrics.spill)
    }

    private var title: some View {
        Text(item.look.title)
            .font(.kore(.row, .medium))
            .foregroundStyle(Color(token: Tokens.text))
            .lineLimit(1)
            .frame(minHeight: KoreLayout.target)
    }
}

/// A pressed row's tone, without the shrink: its lines stand still under it.
private struct RowTone: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous)
                .fill(Color(token: configuration.isPressed ? Tokens.surfaceHover : .clear)))
            .animation(.koreFade, value: configuration.isPressed)
    }
}

/// The icon of a source: a day's number, its type's own, or the note glyph.
private struct SourceIcon: View {
    let look: SourceLook

    var body: some View {
        Group {
            if let day = look.day {
                DayGlyph(day: day, size: KoreLayout.glyphSize)
            } else if let glyph = look.type?.glyph {
                Text(glyph).font(.kore(.row))
            } else {
                KoreIcon(name: look.type?.symbol ?? "Note", size: KoreLayout.glyphSize)
            }
        }
        .foregroundStyle(Color(token: Tokens.textSecondary))
        .frame(width: KoreLayout.glyphSize, height: KoreLayout.glyphSize)
        .accessibilityHidden(true)
    }
}

/// One line of a source, three lines of the page at most.
private struct QuoteLine: View {
    let quote: SourceQuote
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
                if let isDone = quote.isDone {
                    KoreIcon(name: isDone ? "CheckCircle" : "Circle", size: 16)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .onFirstTextLine(capHeight: Tokens.inter(FootMetrics.quoteSize).capHeight)
                }
                Text(Self.words(of: quote))
                    .font(.kore(.control))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .lineSpacing(FootMetrics.quoteLine - Tokens.inter(FootMetrics.quoteSize).lineHeight)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            .padding(.leading, FootMetrics.words)
            .padding(.trailing, Tokens.space3)
            .padding(.vertical, Tokens.space1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The line with the link to this page in the link colour.
    static func words(of quote: SourceQuote) -> AttributedString {
        quote.pieces.reduce(into: AttributedString()) { line, piece in
            switch piece {
            case let .words(words): line += AttributedString(words)
            case let .here(words):
                var here = AttributedString(words)
                here.foregroundColor = Color(token: Tokens.accent)
                line += here
            }
        }
    }
}
