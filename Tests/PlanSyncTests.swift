import SwiftData
import XCTest
@testable import borkmarkr

/// What `my_plan()` says, and what it does to the saves on this phone.
@MainActor
final class PlanSyncTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let session = Supabase.Session(accessToken: "a", refreshToken: "r", expiresAt: .distantFuture,
                                           userID: "5E6F1B9A-0000-4000-8000-0000000000A1", email: "t@example.com")

    override func setUp() async throws {
        container = try ModelContainer(for: Bookmark.self, OpenSignal.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        Plan.forget(session.userID)
    }

    override func tearDown() async throws {
        Plan.forget(session.userID)
        container = nil
    }

    private func draft(_ index: Int) -> BookmarkDraft {
        BookmarkDraft(url: URL(string: "https://example.com/post/\(index)")!, title: "Post \(index)")
    }

    private func fill(_ count: Int, limit: Int? = nil) throws -> [Bookmark] {
        try (0..<count).map { try Store.save(draft($0), in: context, limit: limit) }
    }

    private func free(_ limit: Int, live: [Bookmark], sales: Bool = true) -> Plan {
        Plan(unlimited: false, reason: .free, limit: limit, liveIDs: live.map(\.id), salesOn: sales)
    }

    private func seen(_ borks: [Bookmark]) -> [String: Date] {
        Dictionary(uniqueKeysWithValues: borks.map { ($0.id, $0.savedAt) })
    }

    // MARK: Reading the answer

    func testReadsTheServersAnswer() throws {
        let paid = try Plan(json: Data("""
        {"unlimited":true,"reason":"purchase","limit":null,"live_ids":null,"waiting":0,"plan":"yearly",
         "expires_at":"2027-07-20T10:00:00+00:00","auto_renew":false,"sales_on":true}
        """.utf8))
        XCTAssertEqual(paid.plan, .yearly)
        XCTAssertNotNil(paid.expiresAt)
        XCTAssertEqual(paid.autoRenew, false)
        XCTAssertNil(paid.saveLimit)
        XCTAssertTrue(paid.isSubscription)

        let free = try Plan(json: Data(#"{"unlimited":false,"reason":"free","limit":100,"live_ids":["a"],"waiting":2,"sales_on":false}"#.utf8))
        XCTAssertEqual(free.saveLimit, 100)
        XCTAssertFalse(free.offersPro, "sales off offers nothing")
    }

    func testAHalfAnswerIsNoAnswer() {
        for json in ["{}", "[]", "null", #"{"unlimited":false,"reason":"free"}"#,
                     #"{"unlimited":false,"reason":"free","limit":100}"#, #"{"unlimited":true,"reason":"new thing"}"#] {
            XCTAssertThrowsError(try Plan(json: Data(json.utf8)), json)
        }
    }

    // MARK: Nobody is limited by mistake

    func testUnknownPlanLimitsNothing() throws {
        let account = Account(testing: session)
        XCTAssertNil(account.saveLimit)
        XCTAssertFalse(account.canBuyPro)
        XCTAssertTrue(try fill(130, limit: account.saveLimit).allSatisfy { !$0.isWaiting })
    }

    func testAFailedReadKeepsTheLastPlan() async throws {
        let borks = try fill(3)
        let known = free(2, live: Array(borks.prefix(2)))
        let account = Account(testing: session, plan: known)
        for failure: Error in [Supabase.Failure.http(404, "no function"), Supabase.Failure.http(500, ""),
                               URLError(.notConnectedToInternet)] {
            account.fetchPlan = { _ in throw failure }
            await account.refreshPlan(seen: seen(borks), context: context, session: session)
            XCTAssertEqual(account.plan, known)
        }
        XCTAssertEqual(Store.waitingCount(in: context), 0, "and marks nothing")
    }

    func testAnAnswerForSomeoneElseIsDropped() async throws {
        let account = Account(testing: session)
        var other = session
        other.userID = "5E6F1B9A-0000-4000-8000-0000000000B2"
        account.fetchPlan = { _ in Data(#"{"unlimited":false,"reason":"free","limit":1,"live_ids":[],"sales_on":true}"#.utf8) }
        await account.refreshPlan(seen: [:], context: context, session: other)
        XCTAssertNil(account.plan)
    }

    func testThePlanIsKeptPerAccount() {
        let plan = free(100, live: [])
        plan.cache(for: session.userID)
        XCTAssertEqual(Plan.cached(for: session.userID), plan)
        XCTAssertNil(Plan.cached(for: "someone-else"))
    }

    // MARK: Past the limit

    func testASavePastTheLimitIsKeptAndWaits() throws {
        let borks = try fill(4, limit: 3)
        XCTAssertEqual(borks.map(\.isWaiting), [false, false, false, true])
        XCTAssertEqual(Store.liveCount(in: context), 3)
        XCTAssertEqual(Store.waitingCount(in: context), 1)
    }

    func testTheServerDecidesWhichWait() throws {
        let borks = try fill(4, limit: 3)
        let before = borks.map(\.updatedAt)
        // It has the last one in, and the second waiting.
        PlanSync.apply(free(3, live: [borks[0], borks[2], borks[3]]), seen: seen(borks), in: context)
        XCTAssertEqual(borks.map(\.isWaiting), [false, true, false, false])
        XCTAssertEqual(borks.map(\.updatedAt), before, "waiting is not an edit, so nothing is uploaded again")
    }

    func testASaveMadeSinceTheAnswerKeepsItsPlace() throws {
        let borks = try fill(2)
        let new = try Store.save(draft(9), in: context, limit: 5)
        PlanSync.apply(free(5, live: borks), seen: seen(borks), in: context)
        XCTAssertFalse(new.isWaiting, "the server hasn't seen it, so it hasn't ruled on it")
    }

    func testADeleteMakesRoomAndProLetsEverythingIn() throws {
        let borks = try fill(5, limit: 3)
        borks[0].deletedAt = .now
        Store.admitWaiting(in: context, limit: 3)
        XCTAssertEqual(Store.waitingCount(in: context), 1)
        PlanSync.apply(Plan(unlimited: true, reason: .purchase, plan: .monthly), seen: [:], in: context)
        XCTAssertEqual(Store.waitingCount(in: context), 0)
        XCTAssertEqual(Store.liveCount(in: context), 4)
    }

    func testWaitingSavesAreBackedUpAfterTheOthers() throws {
        let borks = try fill(5, limit: 3)
        let pushed = PlanSync.toPush(borks.shuffled(), since: nil)
        XCTAssertEqual(pushed.map(\.isWaiting), [false, false, false, true, true])
        XCTAssertEqual(pushed.prefix(3).map(\.id), borks.prefix(3).map(\.id), "oldest first, as the server counts them")
        XCTAssertTrue(PlanSync.toPush(borks, since: .distantFuture).isEmpty)
    }
}
