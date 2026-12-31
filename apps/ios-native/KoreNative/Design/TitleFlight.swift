import SwiftUI

/// A page of notes changing from one layout to another: the new one is there
/// at once, and the titles both show travel from where they were to where they
/// are now. Off screen nothing exists to move, so only what is in sight flies.
///
/// The page holds one (`fliesTitles`), a layout marks its titles
/// (`flyingTitle`), and `change` is what switches. Titles say where they are
/// only while one is on its way.
@MainActor @Observable
final class TitleFlight {
    /// A title on its way, drawn over the page.
    struct Flyer: Identifiable, Equatable {
        let id: String
        var mark: Mark
    }

    /// A title as a layout draws it, in the page's own space.
    struct Mark: Equatable {
        let title: String
        let look: Look
        let frame: CGRect
    }

    /// A title a view draws by itself, and where in it.
    struct Drawn: Identifiable {
        let id: String
        let title: String
        let box: CGRect
    }

    /// A title's type, so it lands as the layout draws it.
    struct Look: Equatable {
        let font: Font
        var lines = 1
    }

    /// Past these a page full of cards would move more than an eye follows.
    static let limit = 40

    private enum Stage { case still, leaving, arriving }
    private var stage = Stage.still
    private(set) var flyers: [Flyer] = []
    /// The titles the layout leaves to the flyers.
    private(set) var away: Set<String> = []
    /// Moves with every change of layout, for the page to fade the new one in.
    private(set) var changes = 0
    /// Moves with every reading asked for, so an answer always comes.
    private(set) var reading = 0
    /// The first note in sight before the change, where the new layout opens.
    @ObservationIgnored private(set) var opening: String?
    /// A page is on screen to fly over.
    @ObservationIgnored var isHeld = false
    /// Moves the titles, then says they got there. A test holds them on the way.
    @ObservationIgnored var fly: (_ move: () -> Void, _ landed: @escaping () -> Void) -> Void = { move, landed in
        withAnimation(.koreSmooth, completionCriteria: .logicallyComplete, move, completion: landed)
    }
    /// Whether Reduce Motion is on. A test sets it.
    @ObservationIgnored var reducesMotion: () -> Bool = { ReduceMotion.isOn }
    @ObservationIgnored private var show: (() -> Void)?
    @ObservationIgnored private var keepsPlace = false
    /// The titles as the old layout had them: read again before the new one is
    /// laid out, they are not where to fly.
    @ObservationIgnored private var left: [String: Mark] = [:]
    /// Where the titles are flying to, once they know.
    @ObservationIgnored private var targets: [Flyer]?

    /// Whether the titles say where they are.
    var asks: Bool { stage != .still }

    /// Switches the layout with `show`. With Reduce Motion, or no page to fly
    /// over, it only shows, and the page does not fade: an ordered layout
    /// still reads the old titles first, for where the new one opens.
    /// `keepsPlace`: the old layout runs in the notes' order, so the new one
    /// can open where it was.
    func change(keepsPlace: Bool = false, _ show: @escaping () -> Void) {
        self.keepsPlace = keepsPlace
        opening = nil
        guard isHeld, keepsPlace || !reducesMotion() else { return show() }
        // A second pick before the first was read: only the last one shows.
        self.show = show
        stage = .leaving
        reading += 1
    }

    /// Where the titles are now: first in the old layout, then in the new one
    /// for as long as they fly, since it may settle in more than one pass.
    func read(_ marks: [String: Mark], in page: CGRect) {
        let sight = marks.filter { $0.value.frame.intersects(page) }
        switch stage {
        case .still: break
        case .leaving: leave(sight)
        case .arriving: arrive(sight)
        }
    }

    private func leave(_ marks: [String: Mark]) {
        // One still flying goes on from where it is.
        let flying = Set(flyers.map(\.id))
        let ordered = marks.sorted { ($0.value.frame.minY, $0.value.frame.minX) < ($1.value.frame.minY, $1.value.frame.minX) }
        if keepsPlace { opening = ordered.first?.key }
        guard !reducesMotion() else {
            stage = .still
            show?()
            show = nil
            return
        }
        let more = ordered.filter { !flying.contains($0.key) }
        flyers += more.prefix(max(0, Self.limit - flyers.count)).map { Flyer(id: $0.key, mark: $0.value) }
        away = Set(flyers.map(\.id))
        left = marks
        targets = nil
        stage = .arriving
        changes += 1
        // At once: a layout that fades out would still say where its titles are.
        var plain = Transaction()
        plain.disablesAnimations = true
        withTransaction(plain) { show?() }
        show = nil
        landAnyway(after: changes)
    }

    /// Nothing of the old layout is in sight in the new one.
    private func landAnyway(after run: Int) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, changes == run, stage == .arriving, targets == nil else { return }
            land()
        }
    }

    private func arrive(_ marks: [String: Mark]) {
        guard marks != left, flyers.contains(where: { marks[$0.id] != nil }) else { return }
        let run = changes, targets = flyers.compactMap { flyer in marks[flyer.id].map { Flyer(id: flyer.id, mark: $0) } }
        // Asked again on the way with nothing moved: they are going there already.
        guard targets != self.targets else { return }
        self.targets = targets
        away = Set(targets.map(\.id))
        fly({ self.flyers = targets }) { [weak self] in
            guard let self, changes == run, stage == .arriving, self.targets == targets else { return }
            land()
        }
    }

    private func land() {
        stage = .still
        targets = nil
        left = [:]
        opening = nil
        flyers = []
        away = []
    }
}

private extension GeometryProxy {
    /// The part of it the scrolls around it show, or all of it.
    var sight: CGRect {
        let whole = CGRect(origin: .zero, size: size)
        let down = bounds(of: .scrollView(axis: .vertical)) ?? whole, across = bounds(of: .scrollView(axis: .horizontal)) ?? whole
        return CGRect(x: across.minX, y: down.minY, width: across.width, height: down.height)
    }
}

/// Where the marked titles are, only while a flight asks.
private struct TitleMarks: PreferenceKey {
    struct Place { let title: String, look: TitleFlight.Look, box: Anchor<CGRect> }
    static let defaultValue: [String: Place] = [:]
    static func reduce(value: inout [String: Place], nextValue: () -> [String: Place]) {
        let next = nextValue()
        if !next.isEmpty { value.merge(next) { first, _ in first } }
    }
}

extension View {
    /// This title travels when its page changes layout.
    func flyingTitle(_ path: String, _ title: String, look: TitleFlight.Look) -> some View {
        modifier(FlyingTitle(path: path, title: title, look: look))
    }

    /// Marks titles this view draws itself: `boxes` places them from its top
    /// left corner, given its size and the part of it in sight.
    func flyingTitles(look: TitleFlight.Look, _ boxes: @escaping (_ size: CGSize, _ sight: CGRect) -> [TitleFlight.Drawn]) -> some View {
        modifier(DrawnTitles(look: look, boxes: boxes))
    }

    /// The page whose layouts `flight` flies the titles of.
    func fliesTitles(_ flight: TitleFlight, ink: Color) -> some View {
        modifier(TitleFlightPage(flight: flight, ink: ink))
    }
}

private struct FlyingTitle: ViewModifier {
    let path: String
    let title: String
    let look: TitleFlight.Look
    @Environment(TitleFlight.self) private var flight: TitleFlight?

    func body(content: Content) -> some View {
        content
            .opacity(flight?.away.contains(path) == true ? 0 : 1)
            .anchorPreference(key: TitleMarks.self, value: .bounds) { [asks = flight?.asks == true] box in
                asks ? [path: .init(title: title, look: look, box: box)] : [:]
            }
    }
}

private struct DrawnTitles: ViewModifier {
    let look: TitleFlight.Look
    let boxes: (CGSize, CGRect) -> [TitleFlight.Drawn]
    @Environment(TitleFlight.self) private var flight: TitleFlight?

    func body(content: Content) -> some View {
        content.background {
            if flight?.asks == true {
                GeometryReader { page in
                    ForEach(boxes(page.size, page.sight)) { drawn in
                        Color.clear.anchorPreference(key: TitleMarks.self, value: .rect(drawn.box)) {
                            [drawn.id: .init(title: drawn.title, look: look, box: $0)]
                        }
                    }
                }
            }
        }
    }
}

private struct TitleFlightPage: ViewModifier {
    let flight: TitleFlight
    let ink: Color

    private struct Reading: Equatable { let number: Int, marks: [String: TitleFlight.Mark], sight: CGRect }

    func body(content: Content) -> some View {
        content
            .environment(flight)
            // The new layout fades in under them.
            .keyframeAnimator(initialValue: 1.0, trigger: flight.changes) { page, opacity in
                page.opacity(opacity)
            } keyframes: { _ in
                MoveKeyframe(0)
                LinearKeyframe(1, duration: KoreTokensGen.Motion.fade)
            }
            .overlayPreferenceValue(TitleMarks.self) { places in
                GeometryReader { page in
                    let marks = places.mapValues { TitleFlight.Mark(title: $0.title, look: $0.look, frame: page[$0.box]) }
                    // Asked only during a flight: a page that scrolls moves its sight every frame.
                    let reading = Reading(number: flight.reading, marks: marks, sight: flight.asks ? page.sight : .zero)
                    ZStack(alignment: .topLeading) {
                        Color.clear
                        ForEach(flight.flyers) { flyer in
                            Text(flyer.mark.title)
                                .font(flyer.mark.look.font)
                                .foregroundStyle(ink)
                                .lineLimit(flyer.mark.look.lines)
                                .multilineTextAlignment(.leading)
                                // A hair more than it took: rounded down it would be cut.
                                .frame(width: flyer.mark.frame.width + 1, height: flyer.mark.frame.height, alignment: .leading)
                                .offset(x: flyer.mark.frame.minX, y: flyer.mark.frame.minY)
                                .transition(.identity)
                        }
                    }
                    // A task, not `onChange`: out of the pass that placed the titles, which can place them twice
                    // and would move them with no animation, as it does the layout.
                    .task(id: reading) { flight.read(reading.marks, in: reading.sight) }
                }
                .clipped()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .onAppear { flight.isHeld = true }
            .onDisappear { flight.isHeld = false }
    }
}
