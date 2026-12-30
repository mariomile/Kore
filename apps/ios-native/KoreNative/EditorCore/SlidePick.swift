import Foundation

/// What a finger sliding along the blocks' rings selects (`RingSlide`), as in
/// Craft: every block between the row it landed on and the row it is over.
/// Sliding back leaves a row as it was before. From a selected block the first
/// row past it decides: the slide goes on selecting, or unselects when that
/// row was selected too.
struct SlidePick {
    /// The selected blocks as the finger landed, top to bottom.
    private let before: [NSRange]
    /// The row it landed on.
    let anchor: Int
    /// The selected block it landed in.
    private let home: NSRange?
    private enum Way { case selects, unselects }
    /// Nil while the finger has not left the selected block it landed in.
    private var way: Way?

    init(before: [NSRange], anchor: Int) {
        self.before = before
        self.anchor = anchor
        home = Self.block(of: before, holding: anchor)
        way = home == nil ? .selects : nil
    }

    /// The selected blocks, top to bottom, with the finger over `row`. `blocks`
    /// are those that start on the rows showing a ring, top to bottom.
    mutating func reach(_ row: Int, among blocks: [NSRange]) -> [NSRange] {
        let span = min(anchor, row)...max(anchor, row)
        let passed = blocks.filter { span.contains($0.location) }
        if way == nil, let home {
            let out = passed.map(\.location).filter { !NSLocationInRange($0, home) }
            guard let next = row > anchor ? out.first : out.last else { return before }
            way = Self.block(of: before, holding: next) == nil ? .selects : .unselects
        }
        guard way == .selects else {
            return before.filter { $0.location > span.upperBound || NSMaxRange($0) <= span.lowerBound }
        }
        return BlockModel.outermost(before + passed)
    }

    /// The selected blocks without the one it landed in, for a finger that never
    /// left it and so tapped it; nil when what it picked stays.
    var lifted: [NSRange]? { way == nil ? before.filter { $0 != home } : nil }

    private static func block(of blocks: [NSRange], holding location: Int) -> NSRange? {
        blocks.first { NSLocationInRange(location, $0) }
    }
}
