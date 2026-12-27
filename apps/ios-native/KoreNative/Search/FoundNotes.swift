import Foundation

/// What a search found and the words that found it, set together. A list
/// that searches as you type keeps the rows it has until the next answer
/// lands, so a keystroke changes it once and never empties it.
struct FoundNotes: Equatable {
    var words = ""
    var notes: [NoteSummary] = []
}
