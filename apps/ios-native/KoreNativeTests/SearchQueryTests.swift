import XCTest
@testable import Kore_Native

// The search box's grammar, with the cases of Kore's own
// packages/core/src/indexing/filter-query.test.ts.

final class SearchQueryTests: XCTestCase {
    private func parse(_ query: String) -> ParsedSearchQuery { ParsedSearchQuery.parse(query) }

    private func day(_ iso: String, plus days: Int = 0) -> Date {
        let p = iso.split(separator: "-").compactMap { Int($0) }
        let start = Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))!
        return Calendar.current.date(byAdding: .day, value: days, to: start)!
    }

    func testPlainTextHasNoFilters() {
        let parsed = parse("rust sqlite notes")
        XCTAssertEqual(parsed.text, "rust sqlite notes")
        XCTAssertFalse(parsed.filtered)
        XCTAssertEqual(parsed.filters, SearchFilters())
    }

    func testTagsAreLowercasedRepeatableAndLeaveTheText() {
        let parsed = parse("meeting #Work #q2-plans notes")
        XCTAssertEqual(parsed.filters.tags, ["work", "q2-plans"])
        XCTAssertEqual(parsed.text, "meeting notes")
        XCTAssertTrue(parsed.filtered)
    }

    func testBareHashAndTagsOutsideTheGrammarStayText() {
        XCTAssertEqual(parse("issue # 42").text, "issue # 42")
        XCTAssertEqual(parse("issue # 42").filters.tags, [])
        for query in ["#123 issue", "##work notes"] {
            XCTAssertFalse(parse(query).filtered, query)
            XCTAssertEqual(parse(query).text, query)
        }
        XCTAssertEqual(parse("#q2/plans").filters.tags, ["q2/plans"])
    }

    func testIsDailyAndIsPinnedIgnoreCase() {
        XCTAssertTrue(parse("Is:Daily standup").filters.dailyOnly)
        XCTAssertEqual(parse("Is:Daily standup").text, "standup")
        XCTAssertTrue(parse("Is:Pinned roadmap").filters.pinnedOnly)
        XCTAssertEqual(parse("Is:Pinned roadmap").text, "roadmap")
        let unknown = parse("is:weekly review")
        XCTAssertFalse(unknown.filtered)
        XCTAssertEqual(unknown.text, "is:weekly review")
    }

    func testLinksAndLinkedFromTakeBareAndQuotedTargets() {
        XCTAssertEqual(parse("links:Roadmap").filters.linksTo, "Roadmap")
        XCTAssertEqual(parse("links:\"Project X\" budget").filters.linksTo, "Project X")
        XCTAssertEqual(parse("links:\"Project X\" budget").text, "budget")
        XCTAssertEqual(parse("linked-from:\"Q2 Plan\"").filters.linkedFrom, "Q2 Plan")
        let empty = parse("links: something")
        XCTAssertNil(empty.filters.linksTo)
        XCTAssertEqual(empty.text, "links: something")
    }

    func testUpdatedOperators() {
        let after = parse("updated:>2026-06-01").filters
        XCTAssertEqual(after.updatedAfter, day("2026-06-01"))
        XCTAssertNil(after.updatedBefore)
        let before = parse("updated:<2026-06-01").filters
        XCTAssertEqual(before.updatedBefore, day("2026-06-01"))
        XCTAssertNil(before.updatedAfter)
        let on = parse("updated:2026-06-01").filters
        XCTAssertEqual(on.updatedAfter, day("2026-06-01"))
        XCTAssertEqual(on.updatedBefore, day("2026-06-01", plus: 1))
    }

    func testAnImpossibleDateIsNotAFilter() {
        let parsed = parse("updated:>2026-02-31 cleanup")
        XCTAssertFalse(parsed.filtered)
        XCTAssertEqual(parsed.text, "updated:>2026-02-31 cleanup")
    }

    func testMixedTokensCompose() {
        let parsed = parse("#work is:daily links:\"Project X\" updated:>2026-01-01 retro")
        XCTAssertEqual(parsed.filters.tags, ["work"])
        XCTAssertTrue(parsed.filters.dailyOnly)
        XCTAssertEqual(parsed.filters.linksTo, "Project X")
        XCTAssertEqual(parsed.filters.updatedAfter, day("2026-01-01"))
        XCTAssertEqual(parsed.text, "retro")
    }

    func testAColonInOrdinaryTextIsUntouched() {
        XCTAssertEqual(parse("re: standup notes").text, "re: standup notes")
    }

    func testPropTakesKeysValuesAndQuotedValues() {
        let parsed = parse("prop:status=reading prop:rating prop:topic=\"deep work\" plan")
        XCTAssertEqual(parsed.filters.properties, [
            PropertyFilter(key: "status", value: "reading"),
            PropertyFilter(key: "rating", value: nil),
            PropertyFilter(key: "topic", value: "deep work"),
        ])
        XCTAssertTrue(parsed.filtered)
        XCTAssertEqual(parsed.text, "plan")
    }

    func testABadPropKeyOrEmptyValueStaysText() {
        let parsed = parse("prop:=x prop:-bad=1 prop:status= plan")
        XCTAssertEqual(parsed.filters.properties, [])
        XCTAssertEqual(parsed.text, "prop:=x prop:-bad=1 prop:status= plan")
    }

    func testObsidianOperators() {
        let parsed = parse("roadmap \"next quarter\" -draft -\"old plan\" tag:#type/person -#archive path:CRM/ -path:Journal file:Mario -file:copy [status:in progress] [rating]")
        let f = parsed.filters
        XCTAssertEqual(parsed.text, "roadmap")
        XCTAssertTrue(parsed.filtered)
        XCTAssertEqual(f.phrases, ["next quarter"])
        XCTAssertEqual(f.excludedTerms, ["draft"])
        XCTAssertEqual(f.excludedPhrases, ["old plan"])
        XCTAssertEqual(f.tags, ["type/person"])
        XCTAssertEqual(f.excludedTags, ["archive"])
        XCTAssertEqual(f.paths, ["CRM/"])
        XCTAssertEqual(f.excludedPaths, ["Journal"])
        XCTAssertEqual(f.files, ["Mario"])
        XCTAssertEqual(f.excludedFiles, ["copy"])
        XCTAssertEqual(f.properties, [PropertyFilter(key: "status", value: "in progress"), PropertyFilter(key: "rating", value: nil)])
        XCTAssertEqual(parse("tag:work").filters.tags, ["work"])
        XCTAssertEqual(parse("path:\"Active Projects\"").filters.paths, ["Active Projects"])
    }

    func testHalfFormedOperatorsStayText() {
        let query = "a - b -- path: file: tag:#1 [[Wiki]] [bad key] \"unclosed"
        let parsed = parse(query)
        XCTAssertFalse(parsed.filtered)
        XCTAssertEqual(parsed.text, query)
    }

    // MARK: A trailing #tag being typed

    func testPendingTag() {
        XCTAssertEqual(ParsedSearchQuery.pendingTag(in: "plan #wo"), .init(rest: "plan", partial: "wo"))
        XCTAssertEqual(ParsedSearchQuery.pendingTag(in: "#"), .init(rest: "", partial: ""))
        XCTAssertEqual(ParsedSearchQuery.pendingTag(in: "#q2/pl"), .init(rest: "", partial: "q2/pl"))
        XCTAssertNil(ParsedSearchQuery.pendingTag(in: "plan"))
        XCTAssertNil(ParsedSearchQuery.pendingTag(in: "issue#42"), "a hash inside a word is no tag")
        XCTAssertNil(ParsedSearchQuery.pendingTag(in: "#work "), "a space ends the tag")
    }

    // MARK: Chips and typed tokens are one query

    func testChipsFoldIntoTheTypedQuery() {
        let chips = SearchFilters(tags: ["work", "plan"], dailyOnly: true, pinnedOnly: true, updatedAfter: day("2026-06-01"), updatedBefore: day("2026-07-01"))
        let merged = parse("#work retro updated:>2026-06-10 updated:<2026-08-01").adding(chips)
        XCTAssertEqual(merged.filters.tags, ["work", "plan"], "a tag typed and chosen counts once")
        XCTAssertTrue(merged.filters.dailyOnly)
        XCTAssertTrue(merged.filters.pinnedOnly)
        XCTAssertEqual(merged.filters.updatedAfter, day("2026-06-10"), "the later start wins")
        XCTAssertEqual(merged.filters.updatedBefore, day("2026-07-01"), "the earlier end wins")
        XCTAssertEqual(merged.text, "retro")
        XCTAssertTrue(merged.filtered)
    }

    func testNoChipsLeavesTheQueryAlone() {
        let parsed = parse("plain words")
        XCTAssertEqual(parsed.adding(SearchFilters()), parsed)
        XCTAssertTrue(parsed.adding(SearchFilters(pinnedOnly: true)).filtered, "a chip alone makes the query a filter")
    }
}
