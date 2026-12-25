import Foundation

/// The map around one note: which of the notes near it have room for their
/// name, and where each stands. Its relations are close to it, side by side
/// under their name; other links further out; notes only like it at the edge.
struct NearMap: Equatable, Sendable {
    /// How much a map of one size shows, and how it is spaced.
    struct Style: Hashable, Sendable {
        /// Names around the centre, before the rest go behind "N more".
        let names: Int
        /// Of those, how many stay for links in the text however many relations there are.
        let links: Int
        let suggestions: Int
        /// The widest a name is drawn.
        let nameWidth: Double
        let centerWidth: Double
        /// How far relations stand, of the way to the edge.
        let relationReach: Double
        /// What the names leave of the width, and the space kept above and below.
        let spread: Double, margin: Double
        /// How far above the middle the centre stands, for the name under it.
        let lift: Double
        let writesRelations: Bool

        static let page = Style(names: 15, links: 3, suggestions: 3, nameWidth: 128, centerWidth: 150,
                                relationReach: 0.68, spread: 0.92, margin: 42, lift: 4, writesRelations: true)
        /// Beside a note, above the list.
        static let beside = Style(names: 7, links: 2, suggestions: 0, nameWidth: 128, centerWidth: 150,
                                  relationReach: 0.7, spread: 1, margin: 24, lift: 4, writesRelations: true)
        static let phone = Style(names: 6, links: 2, suggestions: 0, nameWidth: 100, centerWidth: 112,
                                 relationReach: 0.7, spread: 1, margin: 24, lift: 6, writesRelations: false)
    }

    struct Dot: Identifiable, Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case center
            /// Under a relation of the centre's or its own.
            case related
            case linked
            /// Like the centre, not linked with it.
            case suggested
            case tag
            /// The notes left out, by how many.
            case more(Int)
            /// Linked with a dot, not with the centre: no name.
            case further
        }

        /// The note's path, `#tag`, or `NearMap.moreID`.
        let id: String
        let title: String
        let kind: Kind
        /// Nothing there yet: no note of that name, or no link.
        let isHollow: Bool
        let group: RelationGroup.Kind?
        var at: CGPoint
    }

    struct Line: Equatable, Sendable {
        let from: String
        let to: String
        let isRelation: Bool
    }

    /// A relation's name, written between the centre and its notes.
    struct Name: Identifiable, Equatable, Sendable {
        let id: RelationGroup.Kind
        let title: String
        let at: CGPoint
    }

    static let moreID = "more"

    /// The room it was laid out for.
    let size: CGSize
    /// The widest a name is drawn.
    let nameWidth: Double
    private(set) var dots: [Dot] = []
    private(set) var lines: [Line] = []
    private(set) var names: [Name] = []
    /// Dots two steps away, and the notes there that did not fit.
    private(set) var further = 0
    private(set) var furtherLeftOut = 0

    func dot(_ id: String) -> Dot? { dots.first { $0.id == id } }

    /// The note whose dot or name is at `place`; the centre is none.
    func note(at place: CGPoint) -> String? {
        dots.filter { dot in
            let isSmall = dot.kind == .further
            let half = isSmall ? 8 : min(64, Double(dot.title.count) * 3.2 + 8)
            return dot.kind != .center && dot.id != Self.moreID && abs(place.x - dot.at.x) <= half
                && (isSmall ? -8...8 : -12...24).contains(place.y - dot.at.y)
        }.min { hypot($0.at.x - place.x, $0.at.y - place.y) < hypot($1.at.x - place.x, $1.at.y - place.y) }?.id
    }

    /// The groups with only the notes that have a name on the map: one of
    /// each relation first, as long as there is room, then the rest in turn,
    /// so no relation takes the room of another; what is left goes to the
    /// links in the text.
    static func shown(_ groups: [RelationGroup], _ style: Style) -> [RelationGroup] {
        let relations = groups.filter(\.isRelation).prefix(style.names)
        var share = relations.map { _ in 1 }
        var left = style.names - relations.count
        while left > 0, let next = share.indices.filter({ share[$0] < relations[$0].members.count }).min(by: { share[$0] < share[$1] }) {
            share[next] += 1
            left -= 1
        }
        var seen = Set<String>()
        var shown = zip(relations, share).map { group, count in
            group.keeping(group.members.prefix(count).filter { seen.insert($0.id).inserted })
        }
        left = max(left, style.links)
        for group in groups where !group.isRelation && left > 0 {
            let kept = group.members.prefix(left).filter { seen.insert($0.id).inserted }
            left -= kept.count
            shown.append(group.keeping(kept))
        }
        return shown.filter { !$0.members.isEmpty }
    }
}

extension NearMap {
    /// `tag` is the centre's, when tags are shown; `further` the notes linked
    /// with each one on the map, when two steps are.
    init(center: LinkedNote, groups: [RelationGroup], tag: String? = nil, suggestions: [RelationSuggestion] = [],
         further: [String: [LinkedNote]] = [:], style: Style, size: CGSize) {
        self.size = size
        nameWidth = style.nameWidth
        let shown = Self.shown(groups, style)
        let width = Double(size.width), height = Double(size.height)
        let middle = (x: width / 2, y: height / 2 - style.lift)

        var slots: [Dot?] = []
        if let tag { slots += [Self.dot("#" + tag, "#" + tag, .tag), nil] }
        for group in shown {
            slots += group.members.map { Self.dot($0.id, $0.title, group.isRelation ? .related : .linked, hollow: $0.linked == nil, group.kind) }
            // A gap between two groups, so each reads as one.
            if shown.count > 1 || tag != nil { slots.append(nil) }
        }
        let all = Set(groups.flatMap(\.members).map(\.id)).count
        let left = all - shown.reduce(0) { $0 + $1.members.count }
        if left > 0 { slots.append(Self.dot(Self.moreID, "\(left) more", .more(left))) }
        let offered = suggestions.prefix(style.suggestions)
        slots += offered.map { Self.dot($0.id, $0.note.note.displayTitle, .suggested, hollow: true) }
        if offered.isEmpty, slots.last == .some(nil) { slots.removeLast() }

        // Dots with their names are boxes, set on their ring and then pushed apart.
        var boxes = [Box(x: middle.x, y: middle.y + 13, width: style.centerWidth, height: 62, gives: 0)]
        var placed: [Dot] = []
        for (index, slot) in slots.enumerated() {
            guard let slot else { continue }
            let angle = -0.62 * .pi + 2 * .pi * Double(index) / Double(slots.count)
            let reach = switch slot.kind {
            case .related: style.relationReach
            case .suggested: all > 0 ? 1.04 : 0.6
            default: 1.0
            }
            placed.append(slot)
            let isMore = slot.id == Self.moreID
            boxes.append(Box(x: middle.x + cos(angle) * (width / 2 - style.nameWidth / 2 - 10) * reach * style.spread,
                             y: middle.y + sin(angle) * (height / 2 - style.margin) * reach + Self.nameDrop,
                             width: min(style.nameWidth, Double(slot.title.count) * 6.3 + 10) + 6, height: isMore ? 34 : 36, gives: 1))
        }
        let titled = style.writesRelations ? shown.filter { $0.kind != .link } : []
        for group in titled {
            let own = placed.indices.filter { placed[$0].group == group.kind }.map { boxes[$0 + 1] }
            let count = Double(max(own.count, 1))
            boxes.append(Box(x: (middle.x + own.reduce(0) { $0 + $1.x } / count) / 2,
                             y: (middle.y + own.reduce(0) { $0 + $1.y - Self.nameDrop } / count) / 2,
                             width: Double(group.title.count) * 6 + 16, height: 16, gives: 0.6))
        }
        Self.settle(&boxes, width: width, height: height)

        for index in placed.indices {
            placed[index].at = CGPoint(x: boxes[index + 1].x, y: boxes[index + 1].y - Self.nameDrop)
        }
        dots = [Dot(id: center.id, title: center.note.displayTitle, kind: .center, isHollow: false, group: nil, at: CGPoint(x: middle.x, y: middle.y))] + placed
        names = zip(titled, boxes.suffix(titled.count)).map { Name(id: $0.kind, title: $0.title, at: CGPoint(x: $1.x, y: $1.y)) }
        lines = placed.filter { $0.id != Self.moreID && $0.kind != .suggested }
            .map { Line(from: center.id, to: $0.id, isRelation: $0.kind == .related) }
        addFurther(further, middle: middle.x, width: width)
    }

    /// From the dot to the middle of the box it makes with the name under it.
    private static let nameDrop = 10.0

    private static func dot(_ id: String, _ title: String, _ kind: Dot.Kind, hollow: Bool = false, _ group: RelationGroup.Kind? = nil) -> Dot {
        Dot(id: id, title: title, kind: kind, isHollow: hollow, group: group, at: .zero)
    }

    /// Up to four dots fanned out from each note that has more links.
    private mutating func addFurther(_ further: [String: [LinkedNote]], middle: Double, width: Double) {
        guard !further.isEmpty else { return }
        var there = Set(dots.map(\.id))
        let around = there
        for dot in dots where dot.kind != .center {
            let side: Double = dot.at.x < middle ? -1 : 1
            for (index, note) in (further[dot.id] ?? []).filter({ !there.contains($0.id) }).prefix(4).enumerated() {
                there.insert(note.id)
                let angle = (-85 + Double(index) * 26) * .pi / 180
                let at = CGPoint(x: max(8, min(width - 8, dot.at.x + side * cos(angle) * 30)), y: max(8, dot.at.y + sin(angle) * 24))
                dots.append(Dot(id: note.id, title: note.note.displayTitle, kind: .further, isHollow: false, group: nil, at: at))
                lines.append(Line(from: dot.id, to: note.id, isRelation: false))
            }
        }
        self.further = there.count - around.count
        furtherLeftOut = Set(further.values.joined().map(\.id)).subtracting(there).count
    }

    // MARK: Room for the names

    private struct Box {
        var x: Double, y: Double
        let width: Double, height: Double
        /// How much of a push it takes: nothing for the centre.
        let gives: Double
    }

    /// Pushes boxes apart until none touch, each the shorter way.
    private static func settle(_ boxes: inout [Box], width: Double, height: Double) {
        for _ in 0..<900 {
            var touched = false
            for first in boxes.indices {
                for second in boxes.indices.dropFirst(first + 1) {
                    let across = boxes[second].x - boxes[first].x, down = boxes[second].y - boxes[first].y
                    let overX = (boxes[first].width + boxes[second].width) / 2 - abs(across)
                    let overY = (boxes[first].height + boxes[second].height) / 2 - abs(down)
                    guard overX > 0, overY > 0 else { continue }
                    touched = true
                    let give = max(boxes[first].gives + boxes[second].gives, 0.1)
                    // Names are wide and low: sideways only when it is far shorter.
                    if overX * 0.45 < overY {
                        let push = (across < 0 ? -1 : 1) * (overX + 0.5) / give
                        boxes[first].x -= push * boxes[first].gives
                        boxes[second].x += push * boxes[second].gives
                    } else {
                        let push = (down < 0 ? -1 : 1) * (overY + 0.5) / give
                        boxes[first].y -= push * boxes[first].gives
                        boxes[second].y += push * boxes[second].gives
                    }
                }
            }
            guard touched else { return }
            for index in boxes.indices where boxes[index].gives > 0 {
                let box = boxes[index]
                boxes[index].x = min(width - box.width / 2 - 4, max(box.width / 2 + 4, box.x))
                boxes[index].y = min(height - box.height / 2 - 6, max(box.height / 2 + 4, box.y))
            }
        }
    }
}

private extension RelationGroup {
    var isRelation: Bool { if case .relation = kind { true } else { false } }
    func keeping(_ members: [Member]) -> RelationGroup { RelationGroup(kind: kind, title: title, members: members) }
}
