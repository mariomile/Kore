import Foundation

/// What drawing needs of a map, worked out once with it: boxes, centres and
/// the links worth a line.
struct MapGeometry: Sendable {
    /// The notes of each group with their dots, in map units.
    let boxes: [CGRect]
    /// The middle of each group's notes: where the lines between groups end.
    let centres: [CGPoint]
    /// Places in `bonds` of those drawn at rest: the three strongest of each group.
    let shownBonds: Set<Int>
    /// By group, the link of each note with the most linked one: enough to
    /// show what holds the group.
    let strongest: [[VaultLinks.Link]]
    /// By group, every link inside it.
    let inside: [[VaultLinks.Link]]

    private static let bondsPerGroup = 3, fewestLinks = 5

    init(notes: Int, links: [VaultLinks.Link], groups: [[Int]], arrangement: VaultArrangement, radii: [Double], degrees: [Int], bonds: [VaultMap.Bond]) {
        let (x, y) = (arrangement.x, arrangement.y)
        boxes = groups.map { members in
            var low = SIMD2(Double.infinity, .infinity), high = -low
            for note in members {
                let place = SIMD2(x[note], y[note])
                low = pointwiseMin(low, place - radii[note])
                high = pointwiseMax(high, place + radii[note])
            }
            return CGRect(x: low.x, y: low.y, width: high.x - low.x, height: high.y - low.y)
        }
        centres = groups.map { members in
            let sum = members.reduce(SIMD2<Double>.zero) { $0 + SIMD2(x[$1], y[$1]) } / Double(max(1, members.count))
            return CGPoint(x: sum.x, y: sum.y)
        }
        var taken = [Int](repeating: 0, count: groups.count), shown = Set<Int>()
        for (place, bond) in bonds.enumerated() where bond.links >= Self.fewestLinks {
            if min(taken[bond.first], taken[bond.second]) < Self.bondsPerGroup { shown.insert(place) }
            taken[bond.first] += 1
            taken[bond.second] += 1
        }
        shownBonds = shown
        var inside = [[VaultLinks.Link]](repeating: [], count: groups.count), best = [Int](repeating: -1, count: notes)
        for link in links where arrangement.groups[link.first] == arrangement.groups[link.second] {
            inside[arrangement.groups[link.first]].append(link)
            for (note, other) in [(link.first, link.second), (link.second, link.first)] where best[note] < 0 || degrees[other] > degrees[best[note]] {
                best[note] = other
            }
        }
        self.inside = inside
        strongest = groups.map { members in Array(Set(members.compactMap { best[$0] < 0 ? nil : VaultLinks.Link($0, best[$0]) })) }
    }

    /// What holds all of `groups`, or the whole map when there are none.
    func box(of groups: [Int]) -> CGRect {
        let boxes = groups.isEmpty ? boxes : groups.map { self.boxes[$0] }
        return boxes.dropFirst().reduce(boxes.first ?? .zero) { $0.union($1) }
    }
}
