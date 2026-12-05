// Checks the Swift port of Kore's note merge against the TypeScript one.
// fixtures.json holds cases run through `mergeNoteText` in packages/core:
// [{ "base", "ours", "theirs", "newer": "ours"|"theirs", "expected": string|null }].
//
//   swiftc -O KoreNative/Sync/NoteMerge.swift bench/sync/merge-check.swift -o /tmp/merge-check
//   /tmp/merge-check bench/sync/fixtures.json
import Foundation

struct Case: Decodable {
    let base: String, ours: String, theirs: String, newer: String
    let expected: String?
}

@main
struct MergeCheck {
    static func main() throws {
        let path = CommandLine.arguments.dropFirst().first ?? "bench/sync/fixtures.json"
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        var failed = 0
        for (i, c) in cases.enumerated() {
            let got = NoteMerge.merge(base: c.base, ours: c.ours, theirs: c.theirs, newer: c.newer == "ours" ? .ours : .theirs)
            let same: Bool
            switch (got, c.expected) {
            case (nil, nil): same = true
            case let (g?, e?): same = NoteMerge.same(g, e)
            default: same = false
            }
            if !same {
                failed += 1
                if failed <= 10 {
                    print("case \(i) differs\n--- expected\n\(c.expected ?? "<nil>")\n--- got\n\(got ?? "<nil>")\n")
                }
            }
        }
        print("merge-check: \(cases.count - failed)/\(cases.count) cases match")
        exit(failed == 0 ? 0 : 1)
    }
}
