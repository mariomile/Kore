import Foundation

/// Gives every note a place: the groups first, so that linked ones are near,
/// then the notes inside each, linked ones together and none on another.
struct MapLayout {
    /// The space kept between two notes, more when they are of different parts of a group.
    private static let gap = 4.6, partGap = 10.0
    /// How far apart two groups stay, and the room for a name when one is above the other.
    private static let groupGap = 30.0, nameRoom = 34.0
    /// The map is wider than tall, as the window is.
    private static let aspect = 1.55
    /// A vault with no groups has room for the name of every note, wide more than tall.
    private static let named = SIMD2(3.4, 2.0)
    /// The angle that spreads things evenly around a centre.
    private static let turn = 2.4

    private let links: VaultLinks
    private let groups: [Int]
    private let pull: Pull
    private let before: [SIMD2<Double>?]?
    private let radii: [Double]
    /// How far the notes are drawn from one another, against how they are packed.
    private let spread: SIMD2<Double>

    init(_ links: VaultLinks, groups: [Int], pull: Pull, before: [SavedArrangement.Place?]? = nil) {
        self.links = links
        self.groups = groups
        self.pull = pull
        let spread = links.notes.count < VaultMap.ungrouped ? Self.named : SIMD2(1, 1)
        self.spread = spread
        self.before = before?.map { place in place.map { SIMD2($0.x, $0.y) / spread } }
        radii = pull.degrees.map(VaultMap.radius)
    }

    // MARK: From scratch

    /// Places everything. Nil when the task is cancelled.
    func arranged() -> VaultArrangement? {
        let count = (groups.max() ?? -1) + 1
        var members = [[Int]](repeating: [], count: count), inside = [[(tie: VaultLinks.Link, weight: Double)]](repeating: [], count: count)
        var position = [Int](repeating: 0, count: groups.count)
        for (note, group) in groups.enumerated() { position[note] = members[group].count; members[group].append(note) }
        var between: [VaultLinks.Link: Int] = [:]
        for (link, weight) in zip(links.links, pull.links) {
            let one = groups[link.first], other = groups[link.second]
            if one == other {
                inside[one].append((VaultLinks.Link(position[link.first], position[link.second]), weight))
            } else {
                between[VaultLinks.Link(one, other), default: 0] += 1
            }
        }
        let sizes = members.map { ($0.reduce(0) { $0 + pow(radii[$1] + Self.gap, 2) } * 1.5).squareRoot() + 10 }
        let bonds = between.map { (link: $0.key, count: $0.value) }.sorted { ($1.count, $0.link.first, $0.link.second) < ($0.count, $1.link.first, $1.link.second) }
        let centres = centres(members, sizes: sizes, bonds: bonds)

        var places = [SIMD2<Double>](repeating: .zero, count: groups.count)
        for (group, notes) in members.enumerated() {
            guard !Task.isCancelled else { return nil }
            let inner = GroupLayout(notes.map { radii[$0] }, degrees: notes.map { pull.degrees[$0] }, links: inside[group], within: sizes[group]).places()
            for (place, note) in notes.enumerated() {
                places[note] = centres[group] + inner[place]
            }
        }
        return arrangement(places)
    }

    private func arrangement(_ places: [SIMD2<Double>], drift: Int = 0) -> VaultArrangement {
        VaultArrangement(groups: groups, x: places.map { $0.x * spread.x }, y: places.map { $0.y * spread.y }, drift: drift)
    }

    /// Groups with links between them end up near, and none touches another.
    /// They start from where their notes were, so a change moves them little.
    private func centres(_ members: [[Int]], sizes: [Double], bonds: [(link: VaultLinks.Link, count: Int)]) -> [SIMD2<Double>] {
        var centres = members.enumerated().map { group, notes -> SIMD2<Double> in
            let known = notes.compactMap { before?[$0] }
            if !known.isEmpty { return known.reduce(.zero, +) / Double(known.count) }
            let angle = Double(group) * Self.turn + 0.6, distance = (Double(group) + 0.3).squareRoot() * 170
            return SIMD2(cos(angle) * distance * Self.aspect, sin(angle) * distance)
        }
        let areas = sizes.map { $0 * $0 }, steps = before == nil ? 800 : 380
        for step in 0..<steps {
            let heat = (before == nil ? 1 : 0.6) * (1 - Double(step) / Double(steps))
            for (link, count) in bonds {
                let (one, other) = (link.first, link.second)
                let way = centres[other] - centres[one], distance = max(length(way), 0.01)
                let space = distance - (sizes[one] + sizes[other] + Self.nameRoom)
                guard space > 0 else { continue }
                let force = way * (heat * 0.035 * min(1, Double(count) / 40) * space / distance)
                let share = areas[other] / (areas[one] + areas[other])
                centres[one] += force * share
                centres[other] -= force * (1 - share)
            }
            for group in centres.indices { centres[group] *= SIMD2(1 - 0.012 * heat, 1 - 0.084 * heat) }
            for _ in 0..<4 {
                for one in centres.indices {
                    for other in centres.indices.dropFirst(one + 1) {
                        var way = centres[other] - centres[one]
                        if way == .zero { way.x = 0.1 }
                        let distance = length(way)
                        let overlap = sizes[one] + sizes[other] + Self.groupGap + Self.nameRoom * abs(way.y / distance) - distance
                        guard overlap > 0 else { continue }
                        let push = way * (overlap / distance / 2), share = areas[other] / (areas[one] + areas[other])
                        centres[one] -= push * share
                        centres[other] += push * (1 - share)
                    }
                }
            }
        }
        return centres
    }

    // MARK: After a change

    /// Every note that has a place keeps it; each other one takes the free
    /// place nearest to a note of its group that it is linked with, or that shares its folder.
    func settled(drift: Int) -> VaultArrangement {
        var places = before ?? Array(repeating: nil, count: groups.count)
        var taken: [SIMD2<Int>: [Int]] = [:]
        let cell = 48.0
        func square(_ place: SIMD2<Double>) -> SIMD2<Int> { SIMD2(Int((place.x / cell).rounded(.down)), Int((place.y / cell).rounded(.down))) }
        func isFree(_ place: SIMD2<Double>, for note: Int) -> Bool {
            let centre = square(place)
            for column in -1...1 {
                for row in -1...1 {
                    for other in taken[centre &+ SIMD2(column, row)] ?? [] {
                        let space = groups[other] == groups[note] ? Self.gap : Self.groupGap / 2
                        if let there = places[other], length(there - place) < radii[note] + radii[other] + space { return false }
                    }
                }
            }
            return true
        }
        for (note, place) in places.enumerated() { if let place { taken[square(place), default: []].append(note) } }

        var open = places.indices.filter { places[$0] == nil }, linked: [Int: [(note: Int, weight: Double)]] = [:]
        let isOpen = places.map { $0 == nil }
        for (link, weight) in zip(links.links, pull.links) where groups[link.first] == groups[link.second] {
            if isOpen[link.first] { linked[link.first, default: []].append((link.second, weight)) }
            if isOpen[link.second] { linked[link.second, default: []].append((link.first, weight)) }
        }
        // The most linked first: the others gather around them.
        open.sort { (pull.degrees[$1], $0) < (pull.degrees[$0], $1) }
        for note in open {
            let neighbour = linked[note]?.filter { places[$0.note] != nil }.max { ($0.weight, $1.note) < ($1.weight, $0.note) }?.note
            let anchor = neighbour ?? places.indices.first { places[$0] != nil && groups[$0] == groups[note] && links.notes[$0].folder == links.notes[note].folder }
                ?? places.indices.first { places[$0] != nil && groups[$0] == groups[note] }
            let start = anchor.flatMap { places[$0] } ?? .zero
            var place = start, step = 0.0
            while !isFree(place, for: note) {
                step += 1
                place = start + SIMD2(cos(step * Self.turn), sin(step * Self.turn)) * (4 * step.squareRoot())
            }
            places[note] = place
            taken[square(place), default: []].append(note)
        }
        return arrangement(places.map { $0 ?? .zero }, drift: drift)
    }

    // MARK: Inside a group

    /// The notes of one group around its centre, by their place in the group.
    private struct GroupLayout {
        typealias Tie = (tie: VaultLinks.Link, weight: Double)

        let radii: [Double], degrees: [Double]
        let links: [Tie]
        let radius: Double
        /// What holds together inside the group, drawn as one part of it.
        let parts: [Int]

        init(_ radii: [Double], degrees: [Int], links: [Tie], within radius: Double) {
            self.radii = radii
            self.degrees = degrees.map(Double.init)
            self.links = links
            self.radius = radius
            parts = Communities.find(among: radii.count, ties: links.map { .init(first: $0.tie.first, second: $0.tie.second, weight: $0.weight) }, resolution: 1.1)
        }

        func places() -> [SIMD2<Double>] {
            var places = start()
            let steps = radii.count > 400 ? 110 : 140
            var grid = Grid(count: radii.count, radius: radius)
            // Each link's length and its share of the pull: the more linked end moves less.
            let springs = links.map { link, _ in
                let one = degrees[link.first], other = degrees[link.second]
                return (one: link.first, other: link.second, length: radii[link.first] + radii[link.second] + 9,
                        strength: 0.5 / min(one, other).squareRoot() * (parts[link.first] == parts[link.second] ? 1 : 0.18), share: other / (one + other))
            }
            let sizes = parts.reduce(into: [Double](repeating: 0, count: (parts.max() ?? -1) + 1)) { $0[$1] += 1 }
            for step in 0..<steps {
                let heat = 1 - Double(step) / Double(steps)
                var middles = [SIMD2<Double>](repeating: .zero, count: sizes.count)
                for note in places.indices { middles[parts[note]] += places[note] }
                for part in middles.indices { middles[part] /= sizes[part] }
                for spring in springs {
                    let way = places[spring.other] - places[spring.one], distance = max(length(way), 0.01)
                    let force = way * (heat * spring.strength * (distance - spring.length) / distance)
                    places[spring.one] += force * spring.share
                    places[spring.other] -= force * (1 - spring.share)
                }
                for note in places.indices {
                    // The most linked notes go to the middle, where they are found.
                    let weight = min(1, degrees[note] / 60)
                    places[note] += (middles[parts[note]] - places[note]) * ((0.012 + 0.05 * weight) * heat)
                    places[note] -= places[note] * ((0.012 + 0.09 * weight) * heat)
                }
                for _ in 0..<(step > steps - 12 ? 4 : 2) { separate(&places, &grid) }
                for note in places.indices {
                    let distance = length(places[note]), excess = distance - radius + radii[note]
                    if excess > 0 { places[note] *= 1 - excess / distance * (0.6 + 0.4 * step.fraction(of: steps)) }
                }
            }
            // A full group may still hold two on one spot: it grows a little instead.
            for _ in 0..<400 where separate(&places, &grid) {}
            return places
        }

        /// The parts around the centre, each with its most linked note in the middle.
        private func start() -> [SIMD2<Double>] {
            let order = radii.indices.sorted { (degrees[$1], $0) < (degrees[$0], $1) }
            let sizes = parts.reduce(into: [Double](repeating: 0, count: (parts.max() ?? -1) + 1)) { $0[$1] += 1 }
            var rank = [Int](repeating: -1, count: sizes.count), ranked = 0, placed = [Double](repeating: 0, count: sizes.count)
            var places = [SIMD2<Double>](repeating: .zero, count: radii.count)
            for note in order {
                let part = parts[note]
                if rank[part] < 0 { rank[part] = ranked; ranked += 1 }
                let middle = spiral(Double(rank[part]), radius * 0.55 * ((Double(rank[part]) + 0.3) / Double(sizes.count)).squareRoot())
                let spread = radius * (sizes[part] / Double(radii.count)).squareRoot() * 0.85
                places[note] = middle + spiral(placed[part], spread * (placed[part] / sizes[part]).squareRoot())
                placed[part] += 1
            }
            return places
        }

        private func spiral(_ step: Double, _ distance: Double) -> SIMD2<Double> {
            SIMD2(cos(step * MapLayout.turn), sin(step * MapLayout.turn)) * distance
        }

        /// Pushes apart the notes that touch: the small one gives way. False when none did.
        @discardableResult
        private func separate(_ places: inout [SIMD2<Double>], _ grid: inout Grid) -> Bool {
            grid.fill(places)
            var hasMoved = false
            for note in places.indices {
                grid.forEachNear(places[note]) { other in
                    guard other > note else { return }
                    var way = places[other] - places[note], distance = length(way)
                    if distance < 0.01 {
                        // Two notes on one point: any direction will do, the same each time.
                        way = spiral(Double(note + other), 0.7)
                        distance = 0.7
                    }
                    let overlap = radii[note] + radii[other] + (parts[note] == parts[other] ? MapLayout.gap : MapLayout.partGap) - distance
                    guard overlap > 0 else { return }
                    let one = radii[note] * radii[note] * radii[note], two = radii[other] * radii[other] * radii[other]
                    let push = way * (overlap / distance / 2), share = two / (one + two)
                    places[note] -= push * share
                    places[other] += push * (1 - share)
                    hasMoved = hasMoved || overlap > 0.5
                }
            }
            return hasMoved
        }
    }

    /// Finds what is near a point, in one array refilled at each step.
    private struct Grid {
        /// No two notes further than this touch.
        private static let cell = 42.0

        private let side: Int, half: Double
        /// The notes square by square; the ones of a square start at `starts[square + 1]`.
        private var starts: [Int], notes: [Int], squares: [Int]

        init(count: Int, radius: Double) {
            half = radius * 1.5
            side = Int(half * 2 / Self.cell) + 3
            starts = [Int](repeating: 0, count: side * side + 2)
            notes = [Int](repeating: 0, count: count)
            squares = notes
        }

        /// Beyond the edge counts as the edge.
        private func line(_ value: Double) -> Int { min(side - 2, max(1, Int((value + half) / Self.cell) + 1)) }

        mutating func fill(_ places: [SIMD2<Double>]) {
            for square in starts.indices { starts[square] = 0 }
            for (note, place) in places.enumerated() {
                squares[note] = line(place.y) * side + line(place.x)
                starts[squares[note] + 1] += 1
            }
            for square in 0...(side * side) { starts[square + 1] += starts[square] }
            for note in places.indices.reversed() {
                starts[squares[note] + 1] -= 1
                notes[starts[squares[note] + 1]] = note
            }
        }

        func forEachNear(_ place: SIMD2<Double>, _ body: (Int) -> Void) {
            let column = line(place.x), row = line(place.y)
            for near in (row - 1)...(row + 1) {
                let first = near * side + column
                for index in starts[first]..<starts[first + 3] { body(notes[index]) }
            }
        }
    }
}

private func length(_ way: SIMD2<Double>) -> Double { (way.x * way.x + way.y * way.y).squareRoot() }

private extension Int {
    func fraction(of total: Int) -> Double { Double(self) / Double(total) }
}
