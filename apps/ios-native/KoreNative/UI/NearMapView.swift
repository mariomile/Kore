import SwiftUI

/// Draws a `NearMap` on both apps: dots with their names, the lines from the
/// centre and the relations written on them. Dots glide to their places when
/// the map changes, from where they stood on the one before.
struct NearMapView: View {
    /// Each app's own tones and type.
    struct Look {
        let surface: Color, text: Color, quiet: Color, line: Color, faintLine: Color, chip: Color
        let name: Font, center: Font, relation: Font
        /// How tall a dot with its name is to the pointer or a finger.
        let target: CGFloat
    }

    /// The dots of the map before this one, to glide from.
    struct Arrival: Equatable {
        let id = UUID()
        let places: [String: CGPoint]
    }

    let map: NearMap
    let look: Look
    let color: (String) -> Color
    /// The dots pointed at; the others recede.
    var lit: Set<String> = []
    var litRelation: RelationGroup.Kind?
    var arrival: Arrival?
    let pick: (NearMap.Dot) -> Void

    @State private var places: [String: CGPoint] = [:]
    /// Dots that were on no map before: they fade in on the way.
    @State private var fresh: Set<String> = []
    @State private var isGliding = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(map.lines, id: \.to) { line in
                NearLine(from: place(line.from), to: place(line.to))
                    .stroke(isLit(line) ? look.text : line.isRelation ? look.line : look.faintLine, lineWidth: isLit(line) ? 1.5 : 1)
                    .opacity(fresh.contains(line.to) ? 0 : isDimmed && !isLit(line) ? 0.25 : 1)
            }
            .accessibilityHidden(true)
            ForEach(map.names) { name in
                Text(name.title)
                    .font(look.relation)
                    .foregroundStyle(look.quiet)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 6)
                    .background(Capsule().fill(look.surface))
                    .position(name.at)
                    .opacity(isGliding ? 0 : isDimmed && litRelation != name.id ? 0.28 : 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            ForEach(map.dots) { dot in
                NearDotView(dot: dot, look: look, nameWidth: map.nameWidth, color: color(dot.id), isLit: lit.contains(dot.id)) { pick(dot) }
                    .position(place(dot.id))
                    .opacity(fresh.contains(dot.id) ? 0 : isDimmed && dot.kind != .center && !lit.contains(dot.id) ? 0.28 : 1)
            }
        }
        .frame(width: map.size.width, height: map.size.height)
        .animation(.koreFade, value: lit)
        .onChange(of: arrival, initial: true) { _, new in move(from: new?.places) }
        // A new width is followed at once; new notes glide in.
        .onChange(of: map) { old, new in move(from: old.size == new.size ? places : nil) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Map")
        .accessibilityIdentifier("graph.near")
    }

    private var isDimmed: Bool { !lit.isEmpty }
    private func isLit(_ line: NearMap.Line) -> Bool { lit.contains(line.to) }
    private func place(_ id: String) -> CGPoint { places[id] ?? map.dot(id)?.at ?? .zero }

    private func move(from start: [String: CGPoint]?) {
        let targets = Dictionary(map.dots.map { ($0.id, $0.at) }, uniquingKeysWith: { first, _ in first })
        guard let start, !start.isEmpty, let middle = map.dots.first?.at else {
            places = targets
            fresh = []
            isGliding = false
            return
        }
        // With Reduce Motion the dots stand in their places and the new ones fade in.
        places = reduceMotion ? targets : targets.reduce(into: [:]) { $0[$1.key] = start[$1.key] ?? middle }
        fresh = Set(targets.keys).subtracting(start.keys)
        isGliding = true
        // Once the start is on screen, or there is nothing to glide from.
        DispatchQueue.main.async {
            withAnimation(.koreSmooth.reduced(reduceMotion)) {
                places = targets
                fresh = []
            } completion: {
                isGliding = false
            }
        }
    }
}

/// A line whose two ends move with their dots.
private struct NearLine: Shape {
    var from: CGPoint
    var to: CGPoint

    var animatableData: AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData> {
        get { AnimatablePair(from.animatableData, to.animatableData) }
        set { from.animatableData = newValue.first; to.animatableData = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: from)
            path.addLine(to: to)
        }
    }
}

/// One dot, its middle at the middle of the view, its name under it.
private struct NearDotView: View {
    let dot: NearMap.Dot
    let look: NearMapView.Look
    let nameWidth: CGFloat
    let color: Color
    let isLit: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                switch dot.kind {
                case .more:
                    Text(dot.title)
                        .font(look.name)
                        .foregroundStyle(look.quiet)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(look.chip))
                        .fixedSize()
                default:
                    mark.scaleEffect(isLit && dot.kind != .center ? 1.35 : 1)
                    if dot.kind != .further { name }
                }
            }
            .frame(width: width, height: look.target * 2)
            // From just above the dot to the end of its name.
            .contentShape(Rectangle().size(width: width, height: isSmall ? 16 : look.target)
                .offset(y: isSmall ? look.target - 8 : isMore ? look.target / 2 : look.target - 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(dot.kind == .center ? "graph.center" : "graph.dot")
        .accessibilityHidden(isSmall)
    }

    private var isSmall: Bool { dot.kind == .further }
    private var isMore: Bool { if case .more = dot.kind { true } else { false } }
    private var width: CGFloat { isSmall ? 16 : dot.kind == .center ? 180 : nameWidth }

    private var label: String {
        switch dot.kind {
        case .center: "\(dot.title), at the centre"
        case .suggested: "\(dot.title), not linked yet"
        case .related, .linked: dot.isHollow ? "\(dot.title), no note yet" : dot.title
        default: dot.title
        }
    }

    private var diameter: CGFloat {
        switch dot.kind {
        case .center: 20
        case .related: 12
        case .further: 6
        default: 9
        }
    }

    @ViewBuilder private var mark: some View {
        if dot.kind == .tag || dot.isHollow {
            Circle().strokeBorder(color, lineWidth: 1.5)
                .background(Circle().fill(look.surface))
                .frame(width: diameter, height: diameter)
        } else {
            Circle().fill(color)
                .frame(width: diameter, height: diameter)
                .opacity(isSmall && !isLit ? 0.55 : 1)
                .background {
                    if dot.kind == .center {
                        Circle().fill(look.surface).padding(-2.5)
                            .background(Circle().fill(look.text).padding(-4))
                    }
                }
        }
    }

    private var name: some View {
        let isCenter = dot.kind == .center
        return Text(dot.title)
            .font(isCenter ? look.center : look.name)
            .foregroundStyle(isCenter || isLit || dot.kind == .related && !dot.isHollow ? look.text : look.quiet)
            .lineLimit(1)
            .padding(.horizontal, 3)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(look.surface))
            .frame(height: 16)
            .offset(y: isCenter ? 22 : 14)
    }
}

/// While the first read runs, once it has taken long enough to be noticed.
struct GraphLoading: View {
    var title = "Loading graph\u{2026}"
    @State private var isShown = false

    var body: some View {
        ProgressView(title)
            .controlSize(.small)
            .opacity(isShown ? 1 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task {
                try? await Task.sleep(for: .milliseconds(300))
                withAnimation(.koreFade) { isShown = true }
            }
    }
}
