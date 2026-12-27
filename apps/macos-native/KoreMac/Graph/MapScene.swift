import Foundation

/// Everything the vault's map shows from one camera: which lines and names,
/// where, and how strong. The painter draws it; the pointer and the arrow
/// keys ask it what is where.
struct MapScene {
    /// The text a name is written in, for measuring and drawing.
    enum Lettering: Hashable { case group, count, exit, note, pointed }

    /// What the page is doing with the map.
    struct State: Equatable {
        var scope = MapScope.whole
        /// What ties the two groups that are open.
        var crossing: VaultMap.Crossing?
        var spot: MapSpot?
        /// The notes in full while the others fade: a lens, or what the pointed note is linked with.
        var lit: Set<Int>?
        /// The whole view, and the part of it the panel leaves free.
        var size = CGSize.zero, room = CGSize.zero
        /// The scale that shows the whole map, and the one that shows the scope.
        var fitted = 1.0, scopeFitted = 1.0
    }

    /// The line between two groups.
    struct Line {
        let bond: VaultMap.Bond
        let start: CGPoint, bend: CGPoint, end: CGPoint
        let opacity: Double, width: Double

        func point(at share: Double) -> CGPoint {
            let left = 1 - share, first = left * left, second = 2 * share * left, third = share * share
            return CGPoint(x: first * start.x + second * bend.x + third * end.x, y: first * start.y + second * bend.y + third * end.y)
        }
    }

    /// A group's name, over it or where its line leaves the map.
    struct Tag {
        let group: Int
        let name: String, detail: String
        /// The words, without the ground around them.
        let box: CGRect
        /// Where the detail starts.
        let split: Double
        let isExit: Bool
        let isFaded: Bool
    }

    /// A note's name, under its dot.
    struct Name {
        let note: Int
        let text: String
        let lettering: Lettering
        let box: CGRect
    }

    let map: VaultMap
    let camera: MapCamera
    let state: State
    private(set) var lines: [Line] = []
    private(set) var tags: [Tag] = []
    private(set) var names: [Name] = []
    /// Each group's notes on screen.
    let boxes: [CGRect]
    /// How much closer than the whole map this is.
    let zoom: Double

    /// The groups the pointer, or the part that is open, keeps in full.
    private(set) var full: [Bool]
    private let measure: (String, Lettering) -> Double

    init(_ map: VaultMap, camera: MapCamera, state: State, measure: @escaping (String, Lettering) -> Double) {
        self.map = map
        self.camera = camera
        self.state = state
        self.measure = measure
        zoom = camera.scale / state.fitted
        boxes = map.geometry.boxes.map(camera.screen)
        full = Self.full(state, on: map)
        addLines()
        var taken = Taken()
        if map.isGrouped {
            addGroupTags(&taken)
            addExits(&taken)
        }
        addNames(&taken)
    }

    // MARK: What is in full

    /// The ground around a group's dots.
    static func pad(at scale: Double) -> Double { max(5, ground * scale) }
    /// The same in the map's units.
    static let ground = 15.0

    /// How large a dot is: a little smaller once names stand beside it.
    static func dotShare(at zoom: Double) -> Double { zoom > 1.4 ? 0.74 : 0.86 }
    static let smallestDot = 1.25

    func dot(_ note: Int) -> Double { max(Self.smallestDot, map.radii[note] * camera.scale * Self.dotShare(at: zoom)) }

    var pointedNote: Int? { if case .note(let note) = state.spot { note } else { nil } }
    var pointedGroup: Int? { if case .group(let group) = state.spot { group } else { nil } }
    private var pointedBond: (Int, Int)? { if case .bond(let first, let second) = state.spot { (first, second) } else { nil } }

    private static func full(_ state: State, on map: VaultMap) -> [Bool] {
        switch state.spot {
        case .group(let pointed):
            var full = map.groups.indices.map { $0 == pointed }
            for bond in map.bonds where bond.links > fewestPointedLinks { if let other = bond.other(than: pointed) { full[other] = true } }
            return full
        case .bond(let first, let second): return map.groups.indices.map { $0 == first || $0 == second }
        case .note, nil:
            let open = state.scope.groups
            return map.groups.indices.map { open.isEmpty || open.contains($0) }
        }
    }

    func isFull(note: Int) -> Bool { state.lit?.contains(note) ?? true && (pointedNote != nil || full[map.group(of: note)]) }

    private static let fewestPointedLinks = 2

    private func links(between one: Int, _ other: Int) -> Int { map.bonds.first { $0.other(than: one) == other }?.links ?? 0 }

    func isOnScreen(_ group: Int) -> Bool { boxes[group].intersects(CGRect(origin: .zero, size: state.size)) }

    // MARK: Lines

    private mutating func addLines() {
        guard map.isGrouped, let strongest = map.bonds.first?.links else { return }
        let open = state.scope.groups, pointedGroup = pointedGroup, pointedBond = pointedBond
        let hasPointed = pointedGroup != nil || pointedBond != nil
        let isAlone = open.count == 1 && !hasPointed
        let rest = open.isEmpty ? max(0.3, min(1, 1.6 - zoom * 0.5)) : 0.45
        let centres = map.geometry.centres.map(camera.screen)
        for (place, bond) in map.bonds.enumerated() {
            let isPointed: Bool = if let pointedGroup {
                bond.other(than: pointedGroup) != nil && bond.links > Self.fewestPointedLinks
            } else if let pointedBond {
                bond.other(than: pointedBond.0) == pointedBond.1
            } else {
                !open.isEmpty && open.allSatisfy { bond.other(than: $0) != nil }
            }
            guard isPointed || map.geometry.shownBonds.contains(place) else { continue }
            // Between two open groups the notes' own links are drawn.
            if open.count == 2, isPointed, pointedBond == nil { continue }
            let start = centres[bond.first], end = centres[bond.second], share = (Double(bond.links) / Double(strongest)).squareRoot()
            let opacity: Double = if pointedNote != nil || state.lit != nil && pointedGroup == nil {
                0.12
            } else if isPointed {
                isAlone ? 0.3 : 0.75
            } else if hasPointed || !open.isEmpty {
                0.1
            } else {
                0.2 + 0.35 * share
            }
            lines.append(Line(bond: bond, start: start,
                              bend: CGPoint(x: (start.x + end.x) / 2 - (end.y - start.y) * 0.09, y: (start.y + end.y) / 2 + (end.x - start.x) * 0.09),
                              end: end, opacity: isPointed ? opacity : opacity * rest, width: (1 + 7.5 * share) * (isAlone ? 0.6 : 1)))
        }
    }

    // MARK: Names of groups

    private static let tagHeight = 18.0
    /// Under this width only the largest groups must have their name.
    private static let narrow = 700.0

    private mutating func addGroupTags(_ taken: inout Taken) {
        let open = state.scope.groups
        guard open.count != 1 else { return }
        let bySize = map.groups.indices.sorted { (map.groups[$1].members.count, $0) < (map.groups[$0].members.count, $1) }
        let isNarrow = state.room.width < Self.narrow && open.isEmpty, largest = Set(bySize.prefix(8))
        let shown = bySize.filter { isOnScreen($0) && (open.isEmpty || open.contains($0)) }
        // The one pointed at has the first choice of place, then those it is linked with.
        let inTurn = shown.filter { $0 == pointedGroup } + shown.filter { $0 != pointedGroup && full[$0] } + shown.filter { $0 != pointedGroup && !full[$0] }
        for group in inTurn {
            var tied = 0
            if let pointedGroup, group != pointedGroup, full[group] { tied = links(between: group, pointedGroup) }
            if let pointedBond, full[group] { tied = links(between: pointedBond.0, pointedBond.1) }
            let name = Self.cut(map.groups[group].name, 24), detail = tied > 0 ? Self.links(tied) : map.groups[group].members.count.formatted()
            let split = measure(name, .group) + 6, width = split + measure(detail, .count)
            let mustShow = group == pointedGroup || tied > 0, canCover = !isNarrow || largest.contains(group)
            guard let box = place(width, over: group, canCover: canCover, taken: taken) ?? (mustShow ? forced(width, over: group) : nil) else { continue }
            taken.add(box.insetBy(dx: -4, dy: 0))
            tags.append(Tag(group: group, name: name, detail: detail, box: box, split: split, isExit: false, isFaded: !full[group] || pointedNote != nil))
        }
    }

    /// Above the group or below it, a little to a side if it must; first
    /// where it covers no other group.
    private func place(_ width: Double, over group: Int, canCover: Bool, taken: Taken) -> CGRect? {
        let ground = boxes[group].insetBy(dx: 0, dy: -Self.pad(at: camera.scale))
        for covers in canCover ? [false, true] : [false] {
            for top in [ground.minY - 7 - 13, ground.maxY + 2] where top > 1 && top < state.room.height - 13 {
                for aside in [0.0, -26, 26, -52, 52] {
                    let box = CGRect(x: across(ground.midX + aside, width) - width / 2, y: top, width: width, height: Self.tagHeight), clear = box.insetBy(dx: -4, dy: 0)
                    let isOver = !covers && boxes.indices.contains { other in
                        other != group && boxes[other].insetBy(dx: boxes[other].width * 0.12, dy: 0).intersects(clear)
                    }
                    if !isOver, taken.isFree(clear) { return box }
                }
            }
        }
        return nil
    }

    private func forced(_ width: Double, over group: Int) -> CGRect {
        CGRect(x: across(boxes[group].midX, width) - width / 2, y: max(3, boxes[group].minY - Self.pad(at: camera.scale) - 20), width: width, height: Self.tagHeight)
    }

    private func across(_ middle: Double, _ width: Double) -> Double { max(width / 2 + 12, min(state.room.width - width / 2 - 12, middle)) }

    /// The groups an open one is linked with, named where their line leaves the map.
    private mutating func addExits(_ taken: inout Taken) {
        guard case .group(let open) = state.scope, pointedGroup == nil, pointedBond == nil, pointedNote == nil else { return }
        let leaving = lines.filter { $0.bond.other(than: open) != nil }.prefix(state.size.width < Self.narrow ? 4 : 7)
        for line in leaving {
            guard let group = line.bond.other(than: open) else { continue }
            let name = Self.cut(map.groups[group].name, 22), detail = Self.links(line.bond.links)
            let split = measure(name, .exit) + 6, width = split + measure(detail, .count)
            let inner = CGRect(x: width / 2 + 22, y: 26, width: max(0, state.room.width - width - 44), height: max(0, state.room.height - 40))
            let isForward = line.bond.first == open
            let away = stride(from: 0.06, to: 1, by: 0.01).first { !inner.contains(line.point(at: isForward ? $0 : 1 - $0)) } ?? 1
            let edge = line.point(at: isForward ? away : 1 - away)
            let middle = CGPoint(x: max(width / 2 + 18, min(state.room.width - width / 2 - 18, edge.x)), y: max(20, min(state.room.height - 14, edge.y - 3)))
            let box = CGRect(x: middle.x - width / 2, y: middle.y - 12, width: width, height: 24), ground = box.insetBy(dx: -10, dy: -1)
            guard taken.isFree(ground) else { continue }
            taken.add(ground)
            tags.append(Tag(group: group, name: name, detail: detail, box: box, split: split, isExit: true, isFaded: false))
        }
    }

    // MARK: Names of notes

    private static let nameHeight = 16.0

    private mutating func addNames(_ taken: inout Taken) {
        let open = state.scope.groups, pointed = pointedNote
        guard pointed != nil || zoom > 1.6 || open.count == 2 || !map.isGrouped else { return }
        let share = min(1, state.room.width * state.room.height / 300_000)
        let most: Double = if pointed != nil {
            24
        } else if !map.isGrouped {
            Double(VaultMap.ungrouped)
        } else if !open.isEmpty {
            min(60, 12 * pow(max(1, camera.scale / state.scopeFitted), 1.8))
        } else {
            min(40, 6 + zoom * 4)
        }
        let limit = Int((most * (map.isGrouped ? share : 1)).rounded())
        let area = CGRect(x: 4, y: 4, width: state.room.width - 8, height: state.room.height + 36)
        for note in (pointed.map { [$0] } ?? []) + map.byDegree {
            guard names.count < limit else { return }
            let isPointed = note == pointed
            if isPointed, !names.isEmpty { continue }
            guard isPointed || isFull(note: note) && state.crossing?.notes.contains(note) != false else { continue }
            let at = camera.screen(map.point(of: note))
            guard area.contains(at) else { continue }
            let lettering = isPointed ? Lettering.pointed : .note, text = Self.cut(map.notes[note].title, isPointed ? 44 : 24)
            let width = measure(text, lettering), radius = dot(note)
            let middle = max(width / 2 + 6, min(state.room.width - width / 2 - 6, at.x))
            var box = CGRect(x: middle - width / 2, y: at.y + radius + (isPointed ? 5 : 2), width: width, height: Self.nameHeight)
            // Every note of a small vault has its name: over the dot or beside it where there is no room under it.
            if !map.isGrouped, !isPointed, !taken.isFree(box) {
                let others = [CGPoint(x: box.minX, y: at.y - radius - 2 - Self.nameHeight), CGPoint(x: at.x + radius + 4, y: at.y - 8), CGPoint(x: at.x - radius - 4 - width, y: at.y - 8)]
                box = others.lazy.map { CGRect(origin: $0, size: box.size) }.first { taken.isFree($0) && $0.minX > 4 && $0.maxX < state.room.width - 4 } ?? box
            }
            let clear = box.insetBy(dx: -3, dy: 0)
            guard isPointed || taken.isFree(clear) else { continue }
            taken.add(clear)
            taken.add(CGRect(x: at.x - radius, y: at.y - radius, width: 2 * radius, height: 2 * radius))
            names.append(Name(note: note, text: text, lettering: lettering, box: box))
        }
    }

    static func cut(_ text: String, _ length: Int) -> String {
        text.count > length ? text.prefix(length - 1).trimmingCharacters(in: .whitespaces) + "\u{2026}" : text
    }

    static func links(_ count: Int) -> String { count.formatted() + (count == 1 ? " link" : " links") }

    // MARK: Pointer and keys

    /// What a click at `point` would open. `anyNote`: a note is asked for,
    /// however small it is drawn.
    func spot(at point: CGPoint, anyNote: Bool) -> MapSpot? {
        let place = camera.place(point)
        var nearest: Int?, gap = Double.infinity
        for note in map.notes.indices {
            let distance = hypot(map.arrangement.x[note] - place.x, map.arrangement.y[note] - place.y) - map.radii[note]
            if distance < gap { (nearest, gap) = (note, distance) }
        }
        gap *= camera.scale
        if let nearest, gap < 5, anyNote || state.scope != .whole || zoom > 1.8 || !map.isGrouped { return .note(nearest) }
        guard map.isGrouped else { return nil }
        let under = gap < 3 ? nearest.map(map.group) : nil
        if let tag = tags.first(where: { $0.box.insetBy(dx: -6, dy: 0).contains(point) }), under == nil || under == tag.group { return .group(tag.group) }
        if let nearest, gap < max(6, 16 * camera.scale) {
            let group = map.group(of: nearest)
            return state.scope.groups.contains(group) ? nil : .group(group)
        }
        guard state.scope == .whole else { return nil }
        return lines.first { line in
            stride(from: 0.04, to: 1, by: 0.03).contains { share in
                let on = line.point(at: share)
                return hypot(on.x - point.x, on.y - point.y) < 6
            }
        }.map { .bond($0.bond.first, $0.bond.second) }
    }

    /// Where an arrow key leads: from group to group on the whole map, else
    /// among the most linked notes of what is open.
    func next(toward way: CGSize) -> MapSpot? {
        let byGroup = map.isGrouped && state.scope.groups.isEmpty && zoom < 1.8, open = state.scope.groups
        let stops: [(spot: MapSpot, at: CGPoint)] = if byGroup {
            map.geometry.centres.enumerated().map { (.group($0), camera.screen($1)) }
        } else {
            map.byDegree.lazy.filter { open.isEmpty || open.contains(map.group(of: $0)) }.prefix(60).map { (.note($0), camera.screen(map.point(of: $0))) }
        }
        guard let from = stops.first(where: { $0.spot == state.spot }) else { return stops.first?.spot }
        let reach = { (at: CGPoint) -> Double in
            let step = CGSize(width: at.x - from.at.x, height: at.y - from.at.y)
            let along = step.width * way.width + step.height * way.height, across = abs(step.width * way.height) + abs(step.height * way.width)
            return along > 3 ? along + 2 * across : .infinity
        }
        return stops.map { (spot: $0.spot, reach: reach($0.at)) }.filter { $0.reach < .infinity }.min { $0.reach < $1.reach }?.spot
    }
}

/// The places names have on screen already.
private struct Taken {
    private var boxes: [CGRect] = []

    func isFree(_ box: CGRect) -> Bool { !boxes.contains { $0.intersects(box) } }
    mutating func add(_ box: CGRect) { boxes.append(box) }
}
