import Foundation

/// Finds what holds together in a net of weighted ties (the Louvain method):
/// each thing joins the neighbours it has more ties with than chance gives,
/// then the groups do the same among themselves until nothing gains.
enum Communities {
    struct Tie: Sendable {
        let first: Int, second: Int
        let weight: Double
    }

    private static let levels = 12, passes = 20

    /// The community of each of `count` things, numbered from 0. The same
    /// ties always give the same answer. A higher `resolution` makes more, smaller ones.
    static func find(among count: Int, ties: [Tie], resolution: Double = 1) -> [Int] {
        var found = Array(0..<count), size = count, ties = ties
        for _ in 0..<levels {
            guard let next = step(size, ties, resolution) else { break }
            found = found.map { next[$0] }
            let merged = (next.max() ?? -1) + 1
            ties = merge(ties, into: next, size: merged)
            size = merged
        }
        return found
    }

    /// One level: nil when nothing moves.
    private static func step(_ count: Int, _ ties: [Tie], _ resolution: Double) -> [Int]? {
        var strength = [Double](repeating: 0, count: count), starts = [Int](repeating: 0, count: count + 1)
        for tie in ties {
            strength[tie.first] += tie.weight
            strength[tie.second] += tie.weight
            if tie.first != tie.second { starts[tie.first + 1] += 1; starts[tie.second + 1] += 1 }
        }
        let total = strength.reduce(0, +)
        guard total > 0 else { return nil }
        for place in 0..<count { starts[place + 1] += starts[place] }
        var filled = starts, others = [Int](repeating: 0, count: starts[count]), weights = [Double](repeating: 0, count: starts[count])
        for tie in ties where tie.first != tie.second {
            for (from, to) in [(tie.first, tie.second), (tie.second, tie.first)] {
                others[filled[from]] = to
                weights[filled[from]] = tie.weight
                filled[from] += 1
            }
        }

        var community = Array(0..<count), sum = strength, toward = [Double](repeating: 0, count: count), seen: [Int] = []
        var hasMoved = false
        for _ in 0..<passes {
            var isStill = true
            for place in 0..<count {
                let own = community[place]
                for neighbour in starts[place]..<starts[place + 1] {
                    let other = community[others[neighbour]]
                    if toward[other] == 0 { seen.append(other) }
                    toward[other] += weights[neighbour]
                }
                sum[own] -= strength[place]
                let share = resolution * strength[place] / total
                var best = own, gain = toward[own] - share * sum[own]
                for other in seen where toward[other] - share * sum[other] > gain + 1e-9 {
                    gain = toward[other] - share * sum[other]
                    best = other
                }
                sum[best] += strength[place]
                for other in seen { toward[other] = 0 }
                seen.removeAll(keepingCapacity: true)
                if best != own { community[place] = best; isStill = false; hasMoved = true }
            }
            if isStill { break }
        }
        return hasMoved ? numbered(community) : nil
    }

    /// The same communities, numbered in the order they first appear.
    private static func numbered(_ community: [Int]) -> [Int] {
        var numbers = [Int](repeating: -1, count: community.count), next = 0
        return community.map { name in
            if numbers[name] < 0 { numbers[name] = next; next += 1 }
            return numbers[name]
        }
    }

    private static func merge(_ ties: [Tie], into community: [Int], size: Int) -> [Tie] {
        let ends = ties.map { tie -> (key: Int, weight: Double) in
            let one = community[tie.first], other = community[tie.second]
            return (min(one, other) * size + max(one, other), tie.weight)
        }.sorted { $0.key < $1.key }
        var merged: [Tie] = []
        for (key, weight) in ends {
            if let last = merged.last, last.first * size + last.second == key {
                merged[merged.count - 1] = Tie(first: last.first, second: last.second, weight: last.weight + weight)
            } else {
                merged.append(Tie(first: key / size, second: key % size, weight: weight))
            }
        }
        return merged
    }
}
