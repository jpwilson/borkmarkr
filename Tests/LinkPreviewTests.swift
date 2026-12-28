import XCTest
@testable import borkmarkr

/// oEmbed parsing, against the platforms' published sample responses.
final class LinkPreviewTests: XCTestCase {
    func testTikTokGivesCaptionCreatorAndCover() throws {
        let json = #"""
        {"version":"1.0","type":"video","title":"Scramble up ur name & I’ll try to guess it😍❤️ #foryoupage #petsoftiktok #aesthetic","author_url":"https://www.tiktok.com/@scout2015","author_name":"Scout, Suki & Stella","thumbnail_width":576,"thumbnail_height":1024,"thumbnail_url":"https://p16-sign.tiktokcdn-us.com/obj/cover.jpeg","provider_name":"TikTok","author_unique_id":"scout2015","embed_product_id":"6718335390845095173"}
        """#
        let result = try XCTUnwrap(LinkPreview.parseOEmbed(Data(json.utf8), platform: .tiktok))
        XCTAssertEqual(result.author, "@scout2015")
        XCTAssertEqual(result.imageURL?.host, "p16-sign.tiktokcdn-us.com")
        XCTAssertTrue(result.title?.hasPrefix("Scramble up ur name") == true)
        // Hashtags reach the categoriser through the description.
        XCTAssertTrue(result.description?.contains("#petsoftiktok") == true)
    }

    func testXGivesPostTextHandleAndDate() throws {
        let json = #"""
        {"url":"https://x.com/jack/status/20","author_name":"jack","author_url":"https://x.com/jack","html":"<blockquote class=\"twitter-tweet\"><p lang=\"en\" dir=\"ltr\">just setting up my twttr &amp; more<br>second line</p>&mdash; jack (@jack) <a href=\"https://x.com/jack/status/20?ref_src=twsrc%5Etfw\">March 21, 2006</a></blockquote>\n\n","type":"rich","provider_name":"X","version":"1.0"}
        """#
        let result = try XCTUnwrap(LinkPreview.parseOEmbed(Data(json.utf8), platform: .x))
        XCTAssertEqual(result.author, "@jack")
        XCTAssertEqual(result.description, "just setting up my twttr & more\nsecond line")
        XCTAssertNil(result.imageURL)
        let posted = try XCTUnwrap(result.publishedAt)
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: posted)
        XCTAssertEqual([parts.year, parts.month, parts.day], [2006, 3, 21])
        // The card turns this back into the post text, as it does X's og:title.
        XCTAssertEqual(SavedContent.title(result.title ?? "", body: nil, platform: "x"),
                       "just setting up my twttr & more second line")
    }

    /// X's oEmbed gives the words; X's page gives the picture and the time.
    func testXKeepsThePagesPictureAndTime() throws {
        let json = #"""
        {"url":"https://x.com/sample/status/2133000000000000001","author_name":"Sample Person","author_url":"https://x.com/sample","html":"<blockquote class=\"twitter-tweet\"><p lang=\"en\" dir=\"ltr\">A long post about agents</p>&mdash; Sample Person (@sample) <a href=\"https://x.com/sample/status/2133000000000000001\">December 16, 2026</a></blockquote>","type":"rich","provider_name":"X","version":"1.0"}
        """#
        let oembed = try XCTUnwrap(LinkPreview.parseOEmbed(Data(json.utf8), platform: .x))
        let html = #"""
        <meta property="article:published_time" content="2026-12-16T16:10:12.000Z"/>
        <meta property="og:title" content="Sample Person (@sample) on X"/>
        <meta property="og:description" content="A long post about agents"/>
        <meta property="og:image" content="https://pbs.twimg.com/media/Abc123.jpg"/>
        """#
        let page = LinkPreview.parse(html: html, base: URL(string: "https://x.com/sample/status/2133000000000000001")!)
        let merged = LinkPreview.mergedX(oembed: oembed, page: page)
        XCTAssertEqual(merged.author, "@sample")
        XCTAssertEqual(merged.description, "A long post about agents")
        XCTAssertTrue(merged.title?.hasPrefix("Sample Person on X:") == true)
        XCTAssertEqual(merged.imageURL?.absoluteString, "https://pbs.twimg.com/media/Abc123.jpg")
        XCTAssertEqual(merged.publishedAt, ISO8601DateFormatter().date(from: "2026-12-16T16:10:12Z"))
        // No page: oEmbed alone, as before.
        XCTAssertNil(LinkPreview.mergedX(oembed: oembed, page: nil).imageURL)
    }

    /// A text-only post's page picture is its author: kept, never the cover.
    func testAnAvatarIsNeverThePostsPicture() {
        let avatar = "https://pbs.twimg.com/profile_images/1/abc_400x400.jpg"
        let photo = "https://pbs.twimg.com/media/Abc123.jpg"
        XCTAssertTrue(PostContent.isAvatar(avatar))
        XCTAssertFalse(PostContent.isAvatar(photo))
        let post = Bookmark(url: URL(string: "https://x.com/sample/status/2133000000000000001")!, title: "t")
        post.imageURLString = avatar
        XCTAssertNil(post.imageURL)
        XCTAssertEqual(post.avatarURL?.absoluteString, avatar)
        post.imageURLString = photo
        XCTAssertEqual(post.imageURL?.absoluteString, photo)
        XCTAssertNil(post.avatarURL)
        // A later read never swaps a picture for an avatar, but fills a gap.
        XCTAssertEqual(PostContent.keptImage(current: photo, incoming: avatar), photo)
        XCTAssertEqual(PostContent.keptImage(current: nil, incoming: avatar), avatar)
        XCTAssertEqual(PostContent.keptImage(current: avatar, incoming: photo), photo)
        XCTAssertEqual(PostContent.keptImage(current: photo, incoming: nil), photo)
    }

    /// TikTok's page: the post when it is the one the address names, else
    /// only the creator, and never "TikTok - Make Your Day".
    func testTikTokPageGivesCaptionCreatorAndCover() throws {
        let html = #"<title>TikTok - Make Your Day</title><script id="__UNIVERSAL_DATA_FOR_REHYDRATION__" type="application/json">{"__DEFAULT_SCOPE__":{"webapp.video-detail":{"itemInfo":{"itemStruct":{"id":"77","desc":"Five tools #ai","createTime":"1792542087","author":{"uniqueId":"maker"},"video":{"duration":62,"cover":"https:\u002F\u002Fp16.example\u002Fc.jpg"}}}}}}</script>"#
        let post = try XCTUnwrap(LinkPreview.parseTikTokPage(html: html, landed: URL(string: "https://www.tiktok.com/@maker/video/77")!))
        XCTAssertEqual(post.title, "Five tools #ai")
        XCTAssertEqual(post.description, "Five tools #ai")
        XCTAssertEqual(post.author, "@maker")
        XCTAssertEqual(post.imageURL?.absoluteString, "https://p16.example/c.jpg")
        XCTAssertEqual(post.durationSeconds, 62)
        XCTAssertEqual(post.publishedAt?.timeIntervalSince1970, 1_792_542_087)
        let other = try XCTUnwrap(LinkPreview.parseTikTokPage(html: html, landed: URL(string: "https://www.tiktok.com/@else/video/78")!))
        XCTAssertEqual(other.title, "@else on TikTok")
        XCTAssertNil(other.description)
        XCTAssertNil(LinkPreview.parseTikTokPage(html: html, landed: URL(string: "https://www.tiktok.com/")!))
    }

    /// X and TikTok IDs carry the time the post went up.
    func testPostedDateFromTheID() throws {
        let x = PostContent.postedAt(from: URL(string: "https://x.com/sample/status/2133000000000000001"))
        XCTAssertEqual(try XCTUnwrap(x).timeIntervalSince1970, 1_797_381_803.88, accuracy: 0.001)
        // Before November 2010 an ID is a plain counter.
        XCTAssertNil(PostContent.postedAt(from: URL(string: "https://x.com/jack/status/20")))
        // TikTok: seconds in the top 32 bits.
        let tiktok = PostContent.postedAt(from: URL(string: "https://www.tiktok.com/@sample/video/7448000000000000000"))
        XCTAssertEqual(try XCTUnwrap(tiktok).timeIntervalSince1970, TimeInterval(UInt64(7_448_000_000_000_000_000) >> 32))
        XCTAssertNil(PostContent.postedAt(from: URL(string: "https://example.com/status/2133000000000000001")))
        // A date the page gave wins over the ID.
        let saved = Bookmark(url: URL(string: "https://x.com/sample/status/2133000000000000001")!, title: "t",
                             postedAt: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(saved.postedDate, Date(timeIntervalSince1970: 0))
    }

    func testGarbageIsNotAPreview() {
        XCTAssertNil(LinkPreview.parseOEmbed(Data("<html>login</html>".utf8), platform: .tiktok))
        XCTAssertNil(LinkPreview.parseOEmbed(Data(#"{"html":"<div></div>"}"#.utf8), platform: .x))
    }
}

/// The "Save a link" shortcut and the share sheet make the same bork.
final class SaveLinkIntentTests: XCTestCase {
    func testFindsThePostLinkInCopiedText() {
        XCTAssertEqual(SaveLinkIntent.link(in: "https://www.tiktok.com/@physio.jen/video/1")?.host, "www.tiktok.com")
        XCTAssertEqual(SaveLinkIntent.link(in: "  https://x.com/jack/status/20 \n")?.path, "/jack/status/20")
        XCTAssertEqual(SaveLinkIntent.link(in: "Hip flow for runners 🔥 https://www.instagram.com/reel/C9x/?igsh=abc")?.path, "/reel/C9x")
        XCTAssertNil(SaveLinkIntent.link(in: "no link here"))
        XCTAssertNil(SaveLinkIntent.link(in: "mailto:someone@example.com"))
    }

    func testHandedOverDraftIsWhatTheShareSheetQueues() {
        let url = URL(string: "https://www.tiktok.com/@physio.jen/video/1")!
        let draft = BookmarkDraft.handedOver(url: url, caption: nil)
        XCTAssertEqual(draft.platform, .tiktok)
        XCTAssertEqual(draft.kind, .clip)
        XCTAssertEqual(draft.title, Categorizer.fallbackTitle(for: url))
        XCTAssertEqual(draft.author, Categorizer.fallbackAuthor(for: url))
        XCTAssertTrue(draft.isUnread)
        XCTAssertNil(draft.text)

        let post = BookmarkDraft.handedOver(url: URL(string: "https://x.com/jack/status/20")!,
                                            caption: "just setting up my twttr https://x.com/jack/status/20")
        XCTAssertEqual(post.text, ShareInput.cleanBody("just setting up my twttr https://x.com/jack/status/20"))
    }
}
