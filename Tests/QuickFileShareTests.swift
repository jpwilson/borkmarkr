import XCTest
@testable import borkmarkr

/// The share sheet's filing screen as logic (`QuickFileShareSession`: a
/// `FilingState.sharing` with an `InboxFilingWriter`): what reaches the
/// inbox and when, late answers (`enrich`, with the page and the model
/// stubbed), closing, old snapshots, and who the extension may ask as: the
/// session it borrows, or once that has run out, the app's share key.
@MainActor
final class QuickFileShareTests: XCTestCase {
    private static let link = URL(string: "https://www.instagram.com/reel/DAbc123xyz/")!
    /// Words, but none the keywords know: no guess.
    private static let vague = "she does this every morning and it changed everything"
    /// Sure from the share's own words: Fitness.
    private static let mobility = "Five hip mobility drills"
    private static let signedIn = Supabase.Session(accessToken: "access", refreshToken: "", expiresAt: .distantFuture,
                                                   userID: "user", email: "you@example.test")
    nonisolated private static let skincare = Categorizer.Suggestion(categoryID: "beauty", subcategory: "Skincare",
                                                         tags: ["skincare"], score: 28)

    // MARK: Writes

    func testTap1IsWrittenAtOnceAndTheScreenWritesWhatItShows() {
        // Tap 1 is the extension's own `Store.enqueue` of `saved`; building
        // the screen awaits nothing and leaves the inbox matching it.
        let (sure, probe) = Self.share(caption: Self.mobility)
        XCTAssertEqual(sure.state.topicID, "fitness")
        XCTAssertEqual(sure.writer.written.categoryID, "fitness", "the inbox matches the wheel at once")
        XCTAssertLessThanOrEqual(probe.writes.count, 1, "at most the opening guess, written synchronously")
        XCTAssertNotEqual(sure.writer.written.filingSource, "user")

        // Every change is written as it happens.
        let before = probe.writes.count
        sure.state.pick(topicID: "recipes")
        XCTAssertEqual(probe.writes.count, before + 1)
        XCTAssertEqual(probe.writes.last?.categoryID, "recipes")
        XCTAssertEqual(probe.writes.last?.filingSource, "user")
        XCTAssertEqual(sure.state.status, .picked, "“Your pick” until Done, never “Filed by you”")
        sure.state.tapSubtopic("Meal prep")
        XCTAssertEqual(probe.writes.last?.subcategory, "Meal prep")
    }

    func testNothingClosesByItself() async throws {
        let (share, probe) = Self.share(caption: Self.vague)
        let count = probe.writes.count
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertFalse(share.closed, "closed with no Done and no swipe")
        XCTAssertFalse(share.state.isClosed)
        XCTAssertEqual(probe.writes.count, count, "something was written with nobody touching it")
        // Still live: a change is still written.
        share.state.pick(topicID: "fitness")
        XCTAssertEqual(probe.writes.last?.categoryID, "fitness")
    }

    func testTitleAndNoteTravelInTheDraft() {
        let (share, probe) = Self.share(caption: Self.mobility)
        share.state.setTitle("Hip drills for the morning")
        share.state.setNote("Try before runs")
        share.state.commitText()
        let draft = probe.writes.last
        XCTAssertEqual(draft?.title, "Hip drills for the morning")
        XCTAssertEqual(draft?.titleEdited, true)
        XCTAssertEqual(draft?.noteText, "Try before runs")
        XCTAssertNotNil(draft?.noteDate)
    }

    func testDoneMakesTheFilingTheirsAndKeepsAHalfTypedTag() {
        let (share, probe) = Self.share(caption: Self.mobility)
        XCTAssertNotEqual(probe.writes.last?.filingSource ?? share.writer.written.filingSource, "user")
        share.draftTag = "morning"
        let line = share.done()
        XCTAssertTrue(line.hasPrefix("Saved to Fitness"), line)
        XCTAssertTrue(share.closed)
        XCTAssertEqual(probe.writes.last?.filingSource, "user")
        XCTAssertEqual(probe.writes.last?.categoryID, "fitness")
        XCTAssertEqual(probe.writes.last?.tags.contains("morning"), true)
        let count = probe.writes.count
        share.state.pick(topicID: "recipes")
        share.close()
        XCTAssertEqual(probe.writes.count, count, "nothing is written after Done")
    }

    func testASwipeLeavesAnUntouchedGuessAutomatic() {
        let (share, probe) = Self.share(caption: Self.mobility)
        share.draftTag = "tempo"
        share.close()
        XCTAssertTrue(share.closed)
        let last = probe.writes.last ?? share.writer.written
        XCTAssertEqual(last.categoryID, "fitness")
        XCTAssertNotEqual(last.filingSource, "user", "an untouched guess stays the app's")
        XCTAssertTrue(last.tags.contains("tempo"), "a tag still in the field is kept")
    }

    func testAutomaticTagsSwitchedOffWithTheirTopicAreSentAsRemoved() throws {
        let (share, probe) = Self.share(caption: Self.mobility)
        let automatic = share.state.ledger.on
        try XCTSkipIf(automatic.isEmpty, "the keywords gave Fitness no tags to switch on")
        share.state.pick(topicID: "recipes")
        let last = try XCTUnwrap(probe.writes.last)
        let off = automatic.filter { !share.state.ledger.isOn($0) }
        XCTAssertFalse(off.isEmpty, "Fitness's own tags stayed on under Recipes")
        XCTAssertEqual(Set(last.tagsRemoved ?? []), Set(off), "tags switched off go out as tagsRemoved")
        XCTAssertTrue(Set(last.tags).isDisjoint(with: off))
        XCTAssertNil(last.tagsEdited, "the app switched them, not the person")

        // A tag the person switched is theirs.
        share.state.toggleTag(off[0])
        XCTAssertEqual(probe.writes.last?.tags.contains(off[0]), true)
        XCTAssertEqual(probe.writes.last?.tagsEdited, true)
    }

    // MARK: Late answers

    func testALateAnswerBeforeAChangeRedealsTheWheel() async {
        let (share, probe) = Self.share(caption: Self.vague)
        XCTAssertNil(share.state.topicID, "no guess before the answer")
        await share.enrich(caller: .session(Self.signedIn), read: { _ in
            await probe.read()
            return LinkPreview.Result(imageURL: URL(string: "https://example.com/cover.jpg"))
        }, judge: { _, _ in
            await probe.ask()
            return Self.skincare
        })
        XCTAssertEqual(probe.reads, 1)
        XCTAssertEqual(probe.asks, 1)
        XCTAssertEqual(share.state.topicID, "beauty")
        XCTAssertEqual(share.state.subtopic, "Skincare")
        XCTAssertNil(share.state.aiSuggestion, "no chip for what is shown")
        let kept = probe.writes.last
        XCTAssertEqual(kept?.categoryID, "beauty")
        XCTAssertEqual(kept?.subcategory, "Skincare")
        XCTAssertEqual(kept?.filingSource, "automatic")
        XCTAssertEqual(kept?.tags.contains("skincare"), true)
        XCTAssertNil(kept?.tagsEdited)
        XCTAssertEqual(kept?.previewFetched, true, "the answer settles it")
        XCTAssertEqual(kept?.imageURLString, "https://example.com/cover.jpg")
        XCTAssertFalse(share.closed, "an answer never closes the sheet")
    }

    func testALateAnswerAfterAChangeBecomesTheChip() async {
        let (share, probe) = Self.share(caption: Self.vague)
        share.state.pick(topicID: "fitness")
        await share.enrich(caller: .session(Self.signedIn), read: { _ in nil }, judge: { _, _ in Self.skincare })
        XCTAssertEqual(share.state.topicID, "fitness", "nothing moves after a change")
        XCTAssertEqual(share.state.aiSuggestion?.line, "AI suggests Beauty › Skincare")
        XCTAssertFalse(share.state.ledger.isOn("skincare"), "late tags are offered, off")
        XCTAssertEqual(probe.writes.last?.categoryID, "fitness")
        XCTAssertEqual(probe.writes.last?.filingSource, "user")
        XCTAssertEqual(probe.writes.last?.previewFetched, true)

        share.state.applySuggestion()
        XCTAssertEqual(probe.writes.last?.categoryID, "beauty")
        XCTAssertEqual(probe.writes.last?.subcategory, "Skincare")
        XCTAssertEqual(probe.writes.last?.tags.contains("skincare"), true)
    }

    func testThePageGoesUnderTheScreenAndOnlyTheAnswerSettlesIt() async {
        // The page's hashtag makes it sure: the wheel re-deals to Fitness and
        // the page goes in at once, unsettled; the answer settles it.
        let (read, probe) = Self.share(caption: Self.vague)
        var settledAtRead: Bool?
        await read.enrich(caller: .session(Self.signedIn), read: { _ in
            LinkPreview.Result(author: "@kaylawalks", description: "Five hip mobility drills #mobility")
        }, judge: { _, _ in
            await MainActor.run { settledAtRead = read.writer.written.previewFetched }
            return nil
        })
        XCTAssertEqual(read.state.topicID, "fitness")
        XCTAssertEqual(read.writer.written.author, "@kaylawalks")
        XCTAssertEqual(read.writer.written.categoryID, "fitness")
        XCTAssertEqual(settledAtRead, false, "the page alone doesn't settle a post with words")
        XCTAssertEqual(probe.writes.last?.previewFetched, false, "no answer: left for PreviewFetcher")

        // Closed while it was answering: nothing lands after it.
        let (gone, goneProbe) = Self.share(caption: Self.vague)
        await gone.enrich(caller: .session(Self.signedIn), read: { _ in nil }, judge: { _, _ in
            await MainActor.run { gone.close() }
            return Self.skincare
        })
        XCTAssertNil(gone.state.topicID)
        XCTAssertFalse(goneProbe.writes.contains { $0.categoryID == "beauty" })
    }

    // MARK: Snapshots

    func testAnOldSnapshotWithoutAllTagsStillWorks() throws {
        let memory = String(data: try JSONEncoder().encode(FilingMemory.empty), encoding: .utf8)!
        let old = #"{"version":1,"memory":\#(memory),"customTopics":[],"customSubs":{},"recentTags":{"fitness\u001f":["tempo","knees"]}}"#
        let snapshot = try JSONDecoder().decode(FilingSnapshot.self, from: Data(old.utf8))
        XCTAssertNil(snapshot.allTags)

        var writes: [BookmarkDraft] = []
        let saved = BookmarkDraft.handedOver(url: Self.link, caption: Self.mobility)
        let share = QuickFileShareSession(saved: saved, snapshot: snapshot) { writes.append($0) }
        XCTAssertEqual(share.state.topicID, "fitness")
        XCTAssertEqual(share.state.library, ["knees", "tempo"], "the recent tags stand in for the library")
        XCTAssertEqual(share.state.enterTag("tempo"), .switchedOn("tempo"))
        XCTAssertEqual(writes.last?.tags.contains("tempo"), true)

        var fresh = snapshot
        fresh.allTags = ["alpha", "tempo", "zen"]
        let back = try JSONDecoder().decode(FilingSnapshot.self, from: JSONEncoder().encode(fresh))
        let full = QuickFileShareSession(saved: saved, snapshot: back) { _ in }
        XCTAssertEqual(full.state.library, ["alpha", "tempo", "zen"])
    }

    // MARK: Who the extension asks as

    func testTheExtensionBorrowsOnlyALiveTokenAndNeverTheRefreshToken() {
        let now = Date()
        XCTAssertNil(SessionKeychain.borrowable(Self.stored(expiringIn: 119, from: now), now: now))
        let borrowed = SessionKeychain.borrowable(Self.stored(expiringIn: 121, from: now), now: now)
        XCTAssertEqual(borrowed?.accessToken, "access")
        XCTAssertEqual(borrowed?.refreshToken, "")
        XCTAssertNil(SessionKeychain.borrowable(nil, now: now))
    }

    func testOnceTheTokenRunsOutTheShareSheetAsksWithTheShareKey() {
        let now = Date()
        let key = SessionKeychain.ShareKey(key: Self.shareKey, userID: "user", issuedAt: now)

        // A live token: the session, as before, with the refresh token blanked.
        guard case .session(let borrowed)? = SessionKeychain.caller(
            stored: Self.stored(expiringIn: 121, from: now), key: key, now: now
        ) else { return XCTFail("a live token is borrowed, key or not") }
        XCTAssertEqual(borrowed.accessToken, "access")
        XCTAssertEqual(borrowed.refreshToken, "")

        // Run out: the key issued to the same account.
        guard case .shareKey(let sent)? = SessionKeychain.caller(
            stored: Self.stored(expiringIn: 119, from: now), key: key, now: now
        ) else { return XCTFail("a spent token falls back to the share key") }
        XCTAssertEqual(sent, Self.shareKey)

        // Never as the account before a switch, never signed out, and
        // nothing at all with neither.
        var someoneElses = key
        someoneElses.userID = "someone else"
        XCTAssertNil(SessionKeychain.caller(stored: Self.stored(expiringIn: 119, from: now), key: someoneElses, now: now))
        XCTAssertNil(SessionKeychain.caller(stored: nil, key: key, now: now))
        XCTAssertNil(SessionKeychain.caller(stored: Self.stored(expiringIn: -3600, from: now), key: nil, now: now))
    }

    func testOnlyAKeyShapedLikeTheServersIsKept() {
        XCTAssertTrue(SessionKeychain.ShareKey.isWellFormed(Self.shareKey))
        XCTAssertFalse(SessionKeychain.ShareKey.isWellFormed(Self.shareKey.uppercased()))
        XCTAssertFalse(SessionKeychain.ShareKey.isWellFormed(String(Self.shareKey.dropLast())))
        XCTAssertFalse(SessionKeychain.ShareKey.isWellFormed(String(repeating: "g", count: 64)))
        XCTAssertFalse(SessionKeychain.ShareKey.isWellFormed(""))
    }

    func testTheShareKeyAsksTheModelAsASessionWould() async {
        // Opened yesterday: the borrowed token is long gone, so the key asks,
        // and the answer lands exactly as it would have with the session.
        let (share, probe) = Self.share(caption: Self.vague)
        await share.enrich(caller: .shareKey(Self.shareKey), read: { _ in nil }, judge: { _, caller in
            guard case .shareKey(let sent) = caller, sent == Self.shareKey else { return nil }
            await probe.ask()
            return Self.skincare
        })
        XCTAssertEqual(probe.asks, 1)
        XCTAssertEqual(share.state.topicID, "beauty")
        XCTAssertEqual(probe.writes.last?.categoryID, "beauty")
        XCTAssertEqual(probe.writes.last?.previewFetched, true)
    }

    /// 64 lowercase hex characters, the shape `share_key_issue` returns.
    nonisolated private static let shareKey = String(repeating: "0f", count: 32)

    /// The app's stored session, refresh token and all, `seconds` from expiry.
    private static func stored(expiringIn seconds: TimeInterval, from now: Date) -> Supabase.Session {
        Supabase.Session(accessToken: "access", refreshToken: "refresh",
                         expiresAt: now.addingTimeInterval(seconds), userID: "user", email: "you@example.test")
    }

    /// A share of `link` whose inbox writes land in the probe.
    private static func share(caption: String) -> (QuickFileShareSession, Probe) {
        let probe = Probe()
        let saved = BookmarkDraft.handedOver(url: link, caption: caption)
        let share = QuickFileShareSession(saved: saved, snapshot: nil) { probe.writes.append($0) }
        return (share, probe)
    }
}

/// What the stubs were asked, and what reached the inbox.
@MainActor
private final class Probe {
    var reads = 0
    var asks = 0
    var writes: [BookmarkDraft] = []

    func read() { reads += 1 }
    func ask() { asks += 1 }
}
