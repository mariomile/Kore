import Foundation

/// A part of the vault's map, as a tab keeps it: a group goes by the path of
/// its most linked note, which stays when the groups are found again.
enum GraphPart: Hashable, Codable, Sendable {
    case group(String)
    /// Two groups and the notes that tie them.
    case pair(String, String)
    case unlinked

    /// The same part once notes left their paths.
    func after(_ left: some Sequence<Departure>) -> GraphPart {
        left.reduce(self) { part, departure in
            guard let new = departure.movedTo else { return part }
            let follow = { VaultPath.moved($0, from: departure.path, to: new) }
            return switch part {
            case .group(let hub): .group(follow(hub))
            case .pair(let first, let second): .pair(follow(first), follow(second))
            case .unlinked: .unlinked
            }
        }
    }
}

/// What the Graph shows of a map.
enum MapScope: Equatable, Sendable {
    case whole
    case group(Int)
    case pair(Int, Int)
    case unlinked

    /// Two groups that are one now show as that one; a note that is gone, the whole vault.
    init(_ part: GraphPart?, on map: VaultMap) {
        self = .whole
        guard let part else { return }
        switch part {
        case .unlinked: self = .unlinked
        case .group where !map.isGrouped, .pair where !map.isGrouped: return
        case .group(let hub): if let group = map.group(at: hub) { self = .group(group) }
        case .pair(let first, let second):
            guard let one = map.group(at: first), let other = map.group(at: second) else { return }
            self = one == other ? .group(one) : .pair(one, other)
        }
    }

    /// The groups it opens; none for the map of every group.
    var groups: [Int] {
        switch self {
        case .whole, .unlinked: []
        case .group(let group): [group]
        case .pair(let first, let second): [first, second]
        }
    }
}

/// What is under the pointer, or where the arrow keys are.
enum MapSpot: Hashable, Sendable {
    case note(Int)
    case group(Int)
    /// The line between two groups.
    case bond(Int, Int)
}

/// The notes kept in full while the others fade.
enum MapLens: Hashable, Sendable {
    /// Every note with this tag; nil for those the legend gives no colour of their own.
    case tag(String?)
    case folder(String?)
    /// The words typed in the search field, folded.
    case words(String)
    case unlinked
}
