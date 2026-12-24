import Foundation

/// A list worked out once per change of what it reads, not on every draw.
/// Keep it in `@State` and put everything the work reads in the key: building
/// the key is also what has SwiftUI draw again when one of them changes.
/// Arrays, sets and dictionaries that did not change compare at once.
@MainActor
final class Once<Key: Equatable, Value> {
    private var last: (key: Key, value: Value)?

    func callAsFunction(_ key: Key, _ work: () -> Value) -> Value {
        if let last, last.key == key { return last.value }
        let value = work()
        last = (key, value)
        return value
    }
}
