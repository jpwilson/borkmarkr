import XCTest
@testable import borkmarkr

/// What a card shows of a post: the same answers as the web's PostContent.
final class PostContentTests: XCTestCase {

    func testFaceIsPictureThenWordsThenBare() {
        XCTAssertEqual(PostContent.face(hasPicture: true, playable: false, words: "anything"), .picture)
        XCTAssertEqual(PostContent.face(hasPicture: true, playable: true, words: nil), .video)
        XCTAssertEqual(PostContent.face(hasPicture: false, playable: true, words: "The post's own words here."), .words)
        XCTAssertEqual(PostContent.face(hasPicture: false, playable: false, words: nil), .bare)
    }

    func testWordsComeFromTheTextElseTheCaptionInTheTitle() {
        XCTAssertEqual(PostContent.words(text: "First line of a post\n\n\n\nsecond https://t.co/abc123", title: "x"),
                       "First line of a post\n\nsecond")
        XCTAssertNil(PostContent.words(text: "too short", title: "My title"))
        XCTAssertEqual(PostContent.words(text: nil, title: "Sample on X: \"A caption long enough to count\""),
                       "A caption long enough to count")
        // A title that is only a title is not words.
        XCTAssertNil(PostContent.words(text: nil, title: "A long title that someone typed in"))
        // The caption in a title keeps its line breaks, and its full length.
        let long = String(repeating: "longer than a card title ", count: 10)
        XCTAssertEqual(PostContent.words(text: nil, title: "Sample on X:\n\"First paragraph here.\n\n\(long)\""),
                       "First paragraph here.\n\n" + long.trimmingCharacters(in: .whitespaces))
        XCTAssertNil(PostContent.words(text: "pic.twitter.com/abc", title: "Sample on X"))
    }

    func testLeadIsTheOpeningSentencesWithinTheLimit() {
        XCTAssertEqual(PostContent.lead("Short post. #ai #agents"), "Short post.")
        XCTAssertEqual(PostContent.lead("Line one\nline two https://t.co/xyz"), "Line one line two")
        XCTAssertNil(PostContent.lead("#only #tags"))
        XCTAssertNil(PostContent.lead(nil))

        let long = "This is the first sentence of a much longer post. " +
            "Here is a second one that still fits nicely. " +
            "And a third that pushes the whole thing well past the limit of what a card can hold."
        XCTAssertEqual(PostContent.lead(long),
                       "This is the first sentence of a much longer post. Here is a second one that still fits nicely.")

        let runOn = String(repeating: "word ", count: 60)
        let cut = try! XCTUnwrap(PostContent.lead(runOn))
        XCTAssertTrue(cut.hasSuffix("…"))
        XCTAssertLessThanOrEqual(cut.count, 140)
        XCTAssertFalse(cut.contains("  "))
    }

    func testTruncationAndSameOpening() {
        XCTAssertTrue(PostContent.isTruncated("Long post that X cut off…"))
        XCTAssertTrue(PostContent.isTruncated("Cut off..."))
        XCTAssertFalse(PostContent.isTruncated("Whole post."))
        XCTAssertTrue(PostContent.sameOpening("A new model is out", "A new model is out. Here is how it works"))
        XCTAssertFalse(PostContent.sameOpening("Teams of agents", "A new model is out"))
    }

    func testAuthorFromTheTitleAndTheHandle() {
        XCTAssertEqual(PostContent.author(title: "Sample Person on X: \"words\"", author: "@sample"),
                       .init(name: "Sample Person", handle: "@sample"))
        XCTAssertEqual(PostContent.author(title: "Sample Person (@sample) on X", author: "@sample"),
                       .init(name: "Sample Person", handle: "@sample"))
        XCTAssertEqual(PostContent.author(title: "My own title", author: "@sample"),
                       .init(name: "sample", handle: "@sample"))
        XCTAssertEqual(PostContent.author(title: "An article", author: "example.com"),
                       .init(name: "example.com", handle: nil))
        XCTAssertEqual(PostContent.Author(name: "sample", handle: "@sample").monogram, "S")
    }

    /// A text-only X post: words on the card, titled by its author.
    func testATextPostCard() {
        let post = Bookmark(url: URL(string: "https://x.com/sample/status/2133000000000000001")!,
                            title: "Sample Lab on X: \"A new model is out. Here is what it does well.\"",
                            author: "@samplelab")
        post.imageURLString = "https://pbs.twimg.com/profile_images/1/abc_400x400.jpg"
        XCTAssertEqual(post.face, .words)
        XCTAssertEqual(post.wordsCardTitle, "Sample Lab on X")
        XCTAssertTrue(post.wordsCardTitleIsByline, "the grid card drops a title that is only the byline")
        XCTAssertNil(post.postLead, "the words are the title already")
        XCTAssertNotNil(post.avatarURL)

        // A title the person typed is kept, and the words lead under it.
        post.title = "Teams of agents"
        post.titleEdited = true
        post.text = "A new model is out. Here is what it does well."
        XCTAssertEqual(post.wordsCardTitle, "Teams of agents")
        XCTAssertFalse(post.wordsCardTitleIsByline)
        XCTAssertEqual(post.postLead, "A new model is out. Here is what it does well.")

        // With a picture it is a picture card.
        post.imageURLString = "https://pbs.twimg.com/media/Abc.jpg"
        XCTAssertEqual(post.face, .picture)
        post.imageURLString = "https://pbs.twimg.com/amplify_video_thumb/1/img/Abc.jpg"
        XCTAssertEqual(post.face, .video)
    }

    func testATitleMadeFromThePost() {
        XCTAssertTrue(PostContent.isMadeFromPost("Agent Notes on X: \"Teams of agents.\n\nGive every agent a brief.\""))
        XCTAssertTrue(PostContent.isMadeFromPost("Agent Notes on X"))
        XCTAssertTrue(PostContent.isMadeFromPost("Kayla (@kaylawalks) on Instagram"))
        XCTAssertTrue(PostContent.isMadeFromPost("sleep notes on Threads: “Magnesium”"))
        XCTAssertFalse(PostContent.isMadeFromPost("UTMB, from the back of the pack"))
        XCTAssertFalse(PostContent.isMadeFromPost("Notes on X-rays for beginners"))
        XCTAssertFalse(PostContent.isMadeFromPost(""))
    }

    func testATypedTitleKeepsWordsThatLivedInTheTitle() {
        let made = "Agent Notes on X: \"Teams of agents beat one big agent, but only if each has one job.\""
        XCTAssertEqual(PostContent.wordsToKeep(replacingTitle: made, with: "Agent teams", text: nil),
                       "Teams of agents beat one big agent, but only if each has one job.")
        XCTAssertNil(PostContent.wordsToKeep(replacingTitle: made, with: "Agent teams", text: "Already stored words here."))
        XCTAssertNil(PostContent.wordsToKeep(replacingTitle: made, with: made, text: nil))
        XCTAssertNil(PostContent.wordsToKeep(replacingTitle: "UTMB, from the back", with: "Mine", text: nil))
    }

    func testABylineIsOnlyWhoAndWhere() {
        XCTAssertTrue(PostContent.isByline("Agent Notes on X", author: "Agent Notes", platform: "X"))
        XCTAssertTrue(PostContent.isByline("  agent notes on x ", author: "Agent Notes", platform: "X"))
        XCTAssertFalse(PostContent.isByline("Agent Notes on X: teams of agents", author: "Agent Notes", platform: "X"))
        XCTAssertFalse(PostContent.isByline("Teams of agents", author: "Agent Notes", platform: "X"))
        XCTAssertFalse(PostContent.isByline("Agent Notes on X", author: nil, platform: "X"))
        XCTAssertFalse(PostContent.isByline("Agent Notes on Threads", author: "Agent Notes", platform: "X"))
    }
}
