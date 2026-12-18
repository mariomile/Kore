import XCTest
@testable import Kore_Native

/// The X post card keeps the room it draws in: taller with more words,
/// with photos, with a reply line and with a quoted post.
final class PostCardLayoutTests: XCTestCase {
    private let width: CGFloat = 360

    private func photo(_ w: Double = 1200, _ h: Double = 675, video: Bool = false) -> PostSnapshot.Media {
        PostSnapshot.Media(url: "https://pbs.twimg.com/media/a.jpg", width: w, height: h, video: video)
    }

    private func post(_ text: String = "Small tools beat big plans.", media: [PostSnapshot.Media] = [], replyTo: String? = nil, quote: PostSnapshot? = nil) -> PostSnapshot {
        PostSnapshot(name: "Ada Lovelace", handle: "ada", avatar: "https://pbs.twimg.com/profile_images/1/a.jpg",
                     created: Date(timeIntervalSince1970: 1_796_000_000), text: text, media: media, replyTo: replyTo, quote: quote)
    }

    private func height(_ post: PostSnapshot) -> CGFloat { PostCard.height(post, width: width) }

    func testHeightGrowsWithText() {
        let none = height(post(""))
        let short = height(post())
        let long = height(post((0..<12).map { "Line \($0) of a long post." }.joined(separator: "\n")))
        XCTAssertGreaterThan(none, 0)
        XCTAssertGreaterThan(short, none)
        XCTAssertGreaterThan(long, short)
    }

    func testLineBreaksAreKept() {
        XCTAssertGreaterThan(height(post("One\n\nTwo\n\nThree")), height(post("One Two Three")))
    }

    func testHeightGrowsWithMedia() {
        let plain = height(post())
        let one = height(post(media: [photo()]))
        XCTAssertGreaterThan(one, plain)
        // Two to four photos share one grid, as tall whatever their count.
        let grids = (2...4).map { height(post(media: Array(repeating: photo(), count: $0))) }
        XCTAssertEqual(Set(grids).count, 1)
        XCTAssertGreaterThan(grids[0], one)
    }

    func testOnePhotoKeepsItsRatio() {
        let wide = height(post(media: [photo(1200, 600)]))
        let square = height(post(media: [photo(1000, 1000)]))
        let unknown = height(post(media: [PostSnapshot.Media(url: "https://pbs.twimg.com/media/b.jpg", width: nil, height: nil, video: false)]))
        XCTAssertGreaterThan(square, wide)
        XCTAssertGreaterThan(unknown, height(post()))
    }

    func testReplyLineAddsHeight() {
        XCTAssertGreaterThan(height(post(replyTo: "grace")), height(post()))
    }

    func testHeightGrowsWithAQuote() {
        let plain = height(post())
        let quoted = height(post(quote: post("The quoted words.")))
        XCTAssertGreaterThan(quoted, plain)
        // A quoted post's photos are one thumbnail beside its words; its video a poster under them.
        let thumbed = height(post(quote: post("The quoted words.", media: [photo(), photo()])))
        let video = height(post(quote: post("The quoted words.", media: [photo(video: true)])))
        XCTAssertGreaterThan(thumbed, quoted)
        XCTAssertGreaterThan(video, thumbed)
        // A quote inside a quoted post is not drawn.
        XCTAssertEqual(height(post(quote: post("The quoted words.", quote: post()))), quoted)
    }

    func testEveryPartAddsUp() {
        let all = height(post(media: [photo(), photo(), photo()], replyTo: "grace", quote: post("The quoted words.")))
        XCTAssertGreaterThan(all, height(post(media: [photo(), photo(), photo()], replyTo: "grace")))
        XCTAssertGreaterThan(all, height(post(replyTo: "grace", quote: post("The quoted words."))))
    }

    func testSnapshotLineWithAQuoteYieldsAQuotedCard() throws {
        let url = "https://x.com/ada/status/1"
        func line(quote: Bool) -> String {
            let quoted = #","quote":{"author":{"name":"Grace Hopper","handle":"grace"},"createdAt":"2025-03-03T09:00:00.000Z","body":[{"type":"text","text":"Ship it."}],"media":[]}"#
            return "![](\(url))<!-- " + #"{"snapshot":{"kind":"x-post","data":{"author":{"name":"Ada Lovelace","handle":"ada","avatar":"https://pbs.twimg.com/profile_images/1/a.jpg"},"createdAt":"2026-12-08T10:00:00.000Z","body":[{"type":"text","text":"Small tools\nbeat big plans. "},{"type":"link","text":"kore.app","url":"https://kore.app"}],"media":[{"type":"photo","url":"https://pbs.twimg.com/media/a.jpg","width":1200,"height":675}],"replyTo":{"handle":"grace","id":"9"}"#
                + (quote ? quoted : "") + "}}} -->"
        }
        let found = try XCTUnwrap(PostSnapshot.of(line: line(quote: true), url: url))
        XCTAssertEqual(found.name, "Ada Lovelace")
        XCTAssertEqual(found.text, "Small tools\nbeat big plans. kore.app")
        XCTAssertEqual(found.replyTo, "grace")
        XCTAssertEqual(found.media.count, 1)
        XCTAssertEqual(found.quote?.name, "Grace Hopper")
        XCTAssertEqual(found.quote?.text, "Ship it.")

        let preview = LinkPreview(kind: .post, title: "Ada Lovelace", description: "Small tools", site: "x.com", imageURL: nil, handle: "ada", avatarURL: nil, fetched: .distantPast)
        let card = LinkCard(url: url, preview: preview, width: width, indent: 0, layout: .large, post: found)
        XCTAssertNotNil(card.post?.quote)
        XCTAssertEqual(card.size.height, PostCard.height(found, width: width))

        let alone = try XCTUnwrap(PostSnapshot.of(line: line(quote: false), url: url))
        XCTAssertNil(alone.quote)
        let bare = LinkCard(url: url, preview: preview, width: width, indent: 0, layout: .large, post: alone)
        XCTAssertGreaterThan(card.size.height, bare.size.height)
    }

    func testCardStopsAtTauriWidth() {
        let preview = LinkPreview(kind: .post, title: "Ada Lovelace", description: "Small tools", site: "x.com", imageURL: nil, handle: "ada", avatarURL: nil, fetched: .distantPast)
        let card = LinkCard(url: "https://x.com/ada/status/1", preview: preview, width: 900, indent: 0, layout: .large)
        XCTAssertEqual(card.size.width, PostCard.maxWidth)
        // With no snapshot the card draws what the fetch found.
        XCTAssertEqual(card.post?.text, "Small tools")
        // A row (`.card`) is not the post drawn whole.
        XCTAssertNil(LinkCard(url: "https://x.com/ada/status/1", preview: preview, width: 360, indent: 0).post)
    }
}
