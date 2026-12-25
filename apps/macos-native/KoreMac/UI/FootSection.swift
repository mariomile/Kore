import SwiftUI

/// A section at the foot of a page: incoming backlinks, unlinked mentions,
/// On this day. One header line that folds it, all there is while it is
/// folded, and rows that fold on their own.
struct FootSection<Rows: View>: View {
    let title: String
    let count: Int
    let isOpen: Bool
    var id = ""
    /// The menu at the header's right end, while the section is open.
    var options: [MenuAction] = []
    let toggle: () -> Void
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Button { PageFold.perform(.foot, toggle) } label: {
                    HStack(spacing: 6) {
                        Text(title).font(MacTokens.font(MacTokens.textSm, .medium))
                        Text(count, format: .number).font(MacTokens.font(MacTokens.textSm)).monospacedDigit().padding(.leading, 2)
                        FoldChevron(isOpen: isOpen)
                    }
                    .foregroundStyle(MacTokens.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: FootMetrics.header, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.korePlain)
                .accessibilityLabel("\(title) (\(count))")
                .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
                .accessibilityIdentifier(id)
                if !options.isEmpty {
                    FootOptions(items: options)
                        .opacity(isOpen ? 1 : 0)
                        .allowsHitTesting(isOpen)
                        .accessibilityHidden(!isOpen)
                }
            }
            if isOpen {
                VStack(alignment: .leading, spacing: 0) { if !FootTrial.has("norows") { rows } }
                    .modifier(TrialField())
                    .padding(.top, MacTokens.space1)
                    .transition(.foldReveal)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The measures the sections share.
enum FootMetrics {
    static let header = MacTokens.space8
    static let row: CGFloat = 34
    /// From the page's last words to the first section, past the gap every
    /// page leaves over its foot, and from one section to the next.
    static let top = MacTokens.space5
    static let between = MacTokens.space5
    /// How far a row's tone reaches past the text's column.
    static let spill = MacTokens.space2
    /// Where a row's title starts, and the lines under it.
    static let words = MacTokens.sidebarIcon + gap
    static let gap: CGFloat = 10
    static let pill: CGFloat = 26
}

/// Points down over what is open, right beside what is folded.
private struct FoldChevron: View {
    let isOpen: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        KoreIcon(name: "ChevronDown", size: 14)
            .foregroundStyle(MacTokens.textMuted)
            .rotationEffect(.degrees(isOpen ? 0 : -90))
            .animation(FoldPlace.row.animation(reduceMotion: reduceMotion), value: isOpen)
    }
}

/// The "⋯" at a header's end. A plain button popping an AppKit menu:
/// SwiftUI's Menu is an AppKit view, measured by Auto Layout on every layout
/// of the footer (most of the time opening a long list took).
private struct FootOptions: View {
    let items: [MenuAction]
    @State private var isHovered = false

    var body: some View {
        Button {
            let at = NSEvent.mouseLocation, items = items
            DispatchQueue.main.async { _ = NSMenu(items).popUp(positioning: nil, at: at, in: nil) }
        } label: {
            KoreIcon(name: "MoreHorizontal", size: 16)
                .foregroundStyle(MacTokens.textSecondary)
                .frame(width: FootMetrics.header, height: FootMetrics.header)
                .background(Circle().fill(isHovered ? MacTokens.surfaceHover : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.korePlain)
        .onPointer { isHovered = $0 }
        .toneFade(isHovered)
        .iconHelp("Backlinks options")
        .padding(.trailing, -FootMetrics.spill)
    }
}

// MARK: Rows

/// The mention's way into the backlinks, in place of its detail.
struct FootLink {
    enum Phase { case ready, linking, failed }
    let phase: Phase
    let act: () -> Void
}

/// One source: its icon, its name, a chevron, and its lines underneath. The
/// name opens it, a line opens it at that line, the rest of the row folds it.
struct FootRow: View {
    let item: FootItem
    let isOpen: Bool
    /// Just linked from this page: a wash points at it, once.
    var isFresh = false
    /// What this page's name is in the lines: a link, or words to link.
    var mark = QuoteLine.Mark.link
    var link: FootLink?
    var id = ""
    let toggle: () -> Void
    /// Opens the source, at a line of it or as it is.
    let open: (SourceQuote?) -> Void

    /// The lines of one source drawn at first: a daily note can link a
    /// project a hundred times.
    private static let few = 12
    @State private var showsAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FootRowHead(item: item, isOpen: isOpen, isFresh: isFresh, link: link, toggle: toggle) { open(nil) }
            if isOpen, !item.quotes.isEmpty { lines.transition(.foldReveal) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }

    private var lines: some View {
        let shown = showsAll ? item.quotes[...] : item.quotes.prefix(Self.few)
        return VStack(alignment: .leading, spacing: MacTokens.space2) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, quote in
                QuoteLine(quote: quote, mark: mark, id: id.isEmpty ? "" : id + ".words") { open(quote) }
            }
            if shown.count < item.quotes.count {
                Button("Show \(item.quotes.count - shown.count) more") { PageFold.perform(.row) { showsAll = true } }
                    .buttonStyle(.korePlain)
                    .font(MacTokens.font(MacTokens.textSm, .medium))
                    .foregroundStyle(MacTokens.textSecondary)
            }
        }
        .padding(.leading, FootMetrics.words)
        .padding(.trailing, MacTokens.space4)
        .padding(.bottom, FootMetrics.gap + MacTokens.space1)
    }
}

private struct FootRowHead: View {
    let item: FootItem
    let isOpen: Bool
    let isFresh: Bool
    let link: FootLink?
    let toggle: () -> Void
    let open: () -> Void

    /// What the pointer is on. One sensor reads it for the whole row: each is
    /// an AppKit view, and a long list has hundreds of rows.
    private enum Spot { case row, title, chevron }
    @State private var spot: Spot?
    @State private var places = Places()
    @FocusState private var linkFocused: Bool

    /// Where the row's parts end, for the sensor alone: no body reads it.
    private final class Places { var title: CGFloat = 0 }

    private static let chevron: CGFloat = 24
    private var folds: Bool { !item.quotes.isEmpty }

    var body: some View {
        HStack(spacing: FootMetrics.gap) {
            SourceIcon(look: item.look, size: MacTokens.sidebarIcon)
            HStack(spacing: MacTokens.space1) {
                Button(action: open) {
                    Text(item.look.title)
                        .font(MacTokens.font(MacTokens.textSm, .medium))
                        .foregroundStyle(MacTokens.text)
                        .underline(spot == .title, color: MacTokens.textMuted)
                        .lineLimit(1)
                        .frame(height: FootMetrics.row)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.korePlain)
                .modifier(TrialGeometry(space: Self.space) { places.title = $0 })
                if folds {
                    Button(action: toggle) {
                        FoldChevron(isOpen: isOpen)
                            .frame(width: Self.chevron, height: Self.chevron)
                            .background { if !FootTrial.has("noshape") { Circle().fill(spot == .chevron ? MacTokens.surfaceActive : .clear) } }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.korePlain)
                    .accessibilityLabel("\(isOpen ? "Collapse" : "Expand") \(item.look.title)")
                }
            }
            Spacer(minLength: MacTokens.space4 - FootMetrics.gap)
            if let link {
                linkPill(link)
            } else if !item.detail.isEmpty {
                Text(item.detail)
                    .font(MacTokens.font(MacTokens.text2xs))
                    .monospacedDigit()
                    .foregroundStyle(MacTokens.textSecondary)
                    .fixedSize()
            }
        }
        .frame(height: FootMetrics.row)
        .padding(.horizontal, FootMetrics.spill)
        .coordinateSpace(.named(Self.space))
        .contentShape(Rectangle())
        .onTapGesture { folds ? toggle() : open() }
        .trialPointer(move: { point in
            let now = point.map(spot(at:))
            if now != spot { spot = now }
        })
        .background { if !FootTrial.has("noshape") { tone } }
        .padding(.horizontal, -FootMetrics.spill)
        .toneFade(spot)
    }

    private static let space = "foot.row"

    private func spot(at point: CGPoint) -> Spot {
        let title = FootMetrics.spill + FootMetrics.words
        if (title...max(title, places.title)).contains(point.x) { return .title }
        let chevron = places.title + MacTokens.space1
        return folds && (chevron...(chevron + Self.chevron)).contains(point.x) ? .chevron : .row
    }

    @ViewBuilder private var tone: some View {
        let shape = RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous)
        if isFresh, !MacTokens.reduceMotion { FreshWash(shape: shape) }
        shape.fill(spot == nil ? .clear : MacTokens.surfaceHover)
    }

    private func linkPill(_ link: FootLink) -> some View {
        let isLit = spot != nil || linkFocused || link.phase != .ready
        return Button(action: link.act) {
            HStack(spacing: 5) {
                KoreIcon(name: "Link", size: 13)
                Text(link.phase == .linking ? "Linking…" : link.phase == .failed ? "Try again" : "Link")
                    .font(MacTokens.font(MacTokens.text2xs, .medium))
            }
            .foregroundStyle(link.phase == .failed ? MacTokens.destructive : isLit ? MacTokens.text : MacTokens.textSecondary)
            .padding(.leading, 9)
            .padding(.trailing, 11)
            .frame(height: FootMetrics.pill)
            .background(Capsule().fill(isLit ? MacTokens.surfaceActive : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .disabled(link.phase == .linking)
        .focused($linkFocused)
        .fixedSize()
        .accessibilityIdentifier("unlinked.link")
        .iconHelp(link.phase == .failed ? "Couldn’t link this mention. Try again" : "Link this mention")
    }
}

/// The accent's soft tone behind a row that has just come in, then gone.
private struct FreshWash<Outline: Shape>: View {
    let shape: Outline
    @State private var isGone = false

    var body: some View {
        shape.fill(MacTokens.accentSoft)
            .opacity(isGone ? 0 : 1)
            .task {
                try? await Task.sleep(for: .milliseconds(550))
                withAnimation(.easeInOut(duration: 0.65)) { isGone = true }
            }
    }
}

/// The icon of a source: a day's number, its type's own, or the note glyph.
struct SourceIcon: View {
    let look: SourceLook
    let size: CGFloat

    var body: some View {
        if let day = look.day {
            DayGlyph(day: day, size: size).foregroundStyle(MacTokens.textSecondary)
        } else if let type = look.type {
            TypeGlyph(type: type, size: size).frame(width: size)
        } else {
            KoreIcon(name: "Note", size: size).foregroundStyle(MacTokens.textSecondary)
        }
    }
}

/// One line of a source, three lines of the page at most.
struct QuoteLine: View {
    enum Mark { case link, mention }
    let quote: SourceQuote
    let mark: Mark
    let id: String
    let open: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                if let isDone = quote.isDone {
                    KoreIcon(name: isDone ? "CheckCircle" : "Circle", size: 14)
                        .foregroundStyle(MacTokens.textMuted)
                        .onFirstTextLine(MacTokens.textSm)
                }
                Text(Self.words(of: quote, mark: mark))
                    .font(MacTokens.font(MacTokens.textSm))
                    .foregroundStyle(isHovered ? MacTokens.text : MacTokens.textSecondary)
                    .lineSpacing(MacTokens.space1)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .trialPointer(change: { isHovered = $0 })
        .toneFade(isHovered)
        .accessibilityIdentifier(id)
    }

    /// The line with this page's name apart: a link in the link colour, a
    /// mention under a dotted line.
    static func words(of quote: SourceQuote, mark: Mark) -> AttributedString {
        quote.pieces.reduce(into: AttributedString()) { line, piece in
            switch piece {
            case let .words(words): line += AttributedString(words)
            case let .here(words):
                var here = AttributedString(words)
                switch mark {
                case .link:
                    here.foregroundColor = MacTokens.accent
                    here.underlineStyle = MacTokens.linkLine
                case .mention:
                    here.foregroundColor = MacTokens.text
                    here.underlineStyle = Text.LineStyle(pattern: .dot, color: MacTokens.textMuted)
                }
                line += here
            }
        }
    }
}

// MARK: Trial, never to ship: which part of a row costs what

/// `-KoreFootTrial nosense,noshape`: the rows without those parts.
enum FootTrial {
    static let words = Set((UserDefaults.standard.string(forKey: "KoreFootTrial") ?? "").split(separator: ",").map(String.init))
    static func has(_ word: String) -> Bool { words.contains(word) }
}

struct TrialGeometry: ViewModifier {
    let space: String
    let action: (CGFloat) -> Void
    func body(content: Content) -> some View {
        if FootTrial.has("nogeo") { content } else {
            let space = space
            content.onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(space)).maxX } action: { action($0) }
        }
    }
}

/// One sensor for the whole list, which knows where its rows stand.
@MainActor final class TrialPointers {
    var places: [UUID: CGRect] = [:]
    var ears: [UUID: (CGPoint?) -> Void] = [:]
    var on: UUID?

    func move(_ point: CGPoint?) {
        let now = point.flatMap { point in places.first { $0.value.contains(point) }?.key }
        if let on, on != now { ears[on]?(nil) }
        on = now
        if let now, let point, let place = places[now] { ears[now]?(CGPoint(x: point.x - place.minX, y: point.y - place.minY)) }
    }
}

extension EnvironmentValues {
    @Entry var trialPointers: TrialPointers? = nil
}

struct TrialField: ViewModifier {
    @State private var pointers = TrialPointers()
    func body(content: Content) -> some View {
        if FootTrial.has("field") {
            content.coordinateSpace(.named("foot.field"))
                .environment(\.trialPointers, pointers)
                .onPointerMove { pointers.move($0) }
        } else { content }
    }
}

struct TrialPointer: ViewModifier {
    let ear: (CGPoint?) -> Void
    @Environment(\.trialPointers) private var pointers
    @State private var id = UUID()
    func body(content: Content) -> some View {
        if FootTrial.has("nosense") { content } else if let pointers {
            content.onGeometryChange(for: CGRect.self) { $0.frame(in: .named("foot.field")) } action: { place in
                pointers.places[id] = place
                pointers.ears[id] = ear
            }
        } else { content.onPointerMove(ear) }
    }
}

extension View {
    func trialPointer(move: @escaping (CGPoint?) -> Void) -> some View { modifier(TrialPointer(ear: move)) }
    func trialPointer(change: @escaping (Bool) -> Void) -> some View { modifier(TrialPointer(ear: { change($0 != nil) })) }
}

extension MacNoteTextView {
    /// The new answers beside the old ones, printed by the bench.
    @objc func trialCheck() {
        for (name, section) in [("header", header), ("properties", titleAccessory), ("footer", footer)] {
            guard let section else { continue }
            print("[kore-check] \(name) frame \(section.frame.height) fitting \(section.fittingSize.height) intrinsic \(section.intrinsicContentSize.height)")
        }
        let asked = characterIndexForInsertion(at: NSPoint(x: visibleRect.midX, y: visibleRect.minY + visibleRect.height / 3))
        print("[kore-check] reading \(readingOffset ?? -1) asked \(asked)")
    }
}
