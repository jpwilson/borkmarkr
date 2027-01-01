import StoreKit
import StoreKitTest
import XCTest
@testable import borkmarkr

/// Buying Pro, against Xcode's local App Store (`Pro.storekit`) and a server
/// that answers as `apple-purchase` does.
@MainActor
final class ProStoreTests: XCTestCase {
    private var shop: SKTestSession!
    private var store: ProStore!
    private var account: Account!
    private let session = Supabase.Session(accessToken: "a", refreshToken: "r", expiresAt: .distantFuture,
                                           userID: "5E6F1B9A-0000-4000-8000-0000000000C3", email: "t@example.com")
    /// Every purchase the server was told about, and whether as a move.
    private var posted: [(plan: ProPlan, move: Bool)] = []

    override func setUp() async throws {
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Pro", withExtension: "storekit"))
        shop = try SKTestSession(contentsOf: file)
        shop.resetToDefaultState()
        shop.disableDialogs = true
        shop.clearTransactions()
        account = Account(testing: session, plan: Plan(unlimited: false, reason: .free, limit: 100, liveIDs: []))
        store = ProStore()
        store.attach(account)
        posted = []
        answer { ProStore.localReply($0) }
    }

    override func tearDown() async throws {
        shop.clearTransactions()
        shop.resetToDefaultState()
        Plan.forget(session.userID)
        store = nil
        shop = nil
    }

    private func answer(_ reply: @escaping (ProStore.Proof) throws -> ProStore.Reply) {
        store.post = { [weak self] proof, move, _ in
            self?.posted.append((proof.plan, move))
            return try reply(proof)
        }
    }

    private func offers() async throws -> [ProOffer] {
        await store.loadOffers()
        guard case .ready(let offers) = store.catalog else { throw XCTSkip("No prices from the local App Store") }
        return offers
    }

    private func offer(_ plan: ProPlan) async throws -> ProOffer {
        let offers = try await offers()
        return try XCTUnwrap(offers.first { $0.plan == plan })
    }

    private func unfinished() async -> Int {
        var count = 0
        for await _ in Transaction.unfinished { count += 1 }
        return count
    }

    // MARK: Prices

    func testPricesComeFromTheStore() async throws {
        let offers = try await offers()
        XCTAssertEqual(offers.map(\.plan), [.yearly, .monthly, .lifetime])
        XCTAssertEqual(offers.map(\.displayPrice), ["$29.99", "$4.99", "$109.00"])
        XCTAssertEqual(offers[0].perMonth, "$2.50")
        XCTAssertEqual(ProOffer.yearlySaving(offers), 49, "49.9 percent is not 50")
    }

    func testASavingIsOnlyClaimedWhenThereIsOne() {
        let usd = Decimal.FormatStyle.Currency(code: "USD")
        let yearly = ProOffer(plan: .yearly, price: 60, format: usd)
        XCTAssertNil(ProOffer.yearlySaving([yearly, ProOffer(plan: .monthly, price: 5, format: usd)]))
        XCTAssertNil(ProOffer.yearlySaving([yearly]))
    }

    // MARK: Buying

    func testEachPlanUnlocksAndIsFinished() async throws {
        for plan in ProPlan.allCases {
            shop.clearTransactions()
            posted = []
            account.adopt(Plan(unlimited: false, reason: .free, limit: 100, liveIDs: []))
            store.opened()
            await store.buy(try await offer(plan))
            XCTAssertEqual(store.phase, .done, plan.rawValue)
            XCTAssertEqual(account.plan?.plan, plan)
            XCTAssertNil(account.saveLimit)
            XCTAssertFalse(account.paidUnconfirmed)
            let left = await unfinished()
            XCTAssertEqual(left, 0, plan.rawValue)
        }
    }

    /// No signal, or Apple hasn't told the server yet: Pro at once, and the
    /// purchase stays with Apple until the server has answered.
    func testAServerThatCannotAnswerLosesNothing() async throws {
        for failure: Error in [Supabase.Failure.http(503, "not confirmed yet"), URLError(.notConnectedToInternet)] {
            shop.clearTransactions()
            account.adopt(Plan(unlimited: false, reason: .free, limit: 100, liveIDs: []))
            store.opened()
            answer { _ in throw failure }
            await store.buy(try await offer(.lifetime))
            XCTAssertEqual(store.phase, .done)
            XCTAssertTrue(account.paidUnconfirmed)
            XCTAssertNil(account.saveLimit)
            var left = await unfinished()
            XCTAssertEqual(left, 1, "left unfinished to try again")

            answer { ProStore.localReply($0) }
            await store.deliverUnfinished()
            XCTAssertFalse(account.paidUnconfirmed)
            XCTAssertEqual(account.plan?.plan, .lifetime)
            left = await unfinished()
            XCTAssertEqual(left, 0)
        }
    }

    func testAPurchaseThatFailsTheCheckUnlocksNothing() async throws {
        answer { _ in throw Supabase.Failure.http(400, "bad purchase") }
        await store.buy(try await offer(.yearly))
        guard case .failed = store.phase else { return XCTFail("\(store.phase)") }
        XCTAssertFalse(account.paidUnconfirmed)
        XCTAssertEqual(account.saveLimit, 100)
        let left = await unfinished()
        XCTAssertEqual(left, 1, "and is not finished")
    }

    func testAskToBuyWaitsForAYes() async throws {
        shop.askToBuyEnabled = true
        store.start()
        await store.buy(try await offer(.yearly))
        XCTAssertEqual(store.phase, .waitingForApproval)
        XCTAssertEqual(account.saveLimit, 100)
        XCTAssertTrue(posted.isEmpty)

        let asked = try XCTUnwrap(shop.allTransactions().first)
        try shop.approveAskToBuyTransaction(identifier: asked.identifier)
        for _ in 0..<50 where store.phase != .done { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(store.phase, .done)
        XCTAssertEqual(account.plan?.plan, .yearly)
    }

    func testAFailedPurchaseSaysSo() async throws {
        let yearly = try await offer(.yearly)
        try await shop.setSimulatedError(.generic(.networkError(URLError(.notConnectedToInternet))), forAPI: .purchase)
        await store.buy(yearly)
        guard case .failed = store.phase else { return XCTFail("\(store.phase)") }
        XCTAssertTrue(posted.isEmpty)
        XCTAssertEqual(account.saveLimit, 100)
    }

    func testCancellingIsNotAnError() async throws {
        let yearly = try await offer(.yearly)
        try await shop.setSimulatedError(.generic(.userCancelled), forAPI: .purchase)
        await store.buy(yearly)
        XCTAssertEqual(store.phase, .idle)
    }

    func testNoPricesMeansNothingToBuy() async throws {
        try await shop.setSimulatedError(.generic(.networkError(URLError(.notConnectedToInternet))), forAPI: .loadProducts)
        await store.loadOffers()
        guard case .unavailable = store.catalog else { return XCTFail("\(store.catalog)") }
    }

    // MARK: Afterwards

    func testAnExpiredOrRefundedPurchaseIsNotPro() async throws {
        await store.buy(try await offer(.monthly))
        let bought = try XCTUnwrap(shop.allTransactions().first)
        try shop.refundTransaction(identifier: bought.identifier)
        try await Task.sleep(for: .seconds(1))
        store.opened()
        await store.restore()
        guard case .failed = store.phase else { return XCTFail("a refunded purchase restored: \(store.phase)") }

        shop.clearTransactions()
        store.opened()
        account.adopt(Plan(unlimited: false, reason: .free, limit: 100, liveIDs: []))
        await store.buy(try await offer(.monthly))
        XCTAssertEqual(store.phase, .done)
        try shop.expireSubscription(productIdentifier: ProPlan.monthly.productID)
        try await Task.sleep(for: .seconds(1))
        store.opened()
        await store.restore()
        guard case .failed = store.phase else { return XCTFail("an expired purchase restored: \(store.phase)") }
    }

    func testARenewalReachesTheServer() async throws {
        store.start()
        await store.buy(try await offer(.monthly))
        posted = []
        try shop.forceRenewalOfSubscription(productIdentifier: ProPlan.monthly.productID)
        for _ in 0..<50 where posted.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(posted.first?.plan, .monthly)
    }

    // MARK: One Apple Account, two bookmarker accounts

    func testProOnAnotherAccountCanBeMoved() async throws {
        await store.buy(try await offer(.yearly))
        store.opened()
        account.adopt(Plan(unlimited: false, reason: .free, limit: 100, liveIDs: []))
        answer { _ in .init(status: .otherAccount) }
        posted = []
        await store.restore()
        XCTAssertEqual(store.phase, .held(nil))
        XCTAssertEqual(account.saveLimit, 100)
        XCTAssertFalse(posted.contains { $0.move }, "never moved without being asked")

        await store.moveHere()
        XCTAssertEqual(posted.last?.move, true)
        XCTAssertEqual(store.phase, .held("Pro was already moved in the last day. You can move it again tomorrow."))

        answer { ProStore.localReply($0) }
        await store.moveHere()
        XCTAssertEqual(store.phase, .done)
        XCTAssertEqual(account.plan?.plan, .yearly)
    }

    func testBuyingFirstSettlesWhatIsAlreadyOwned() async throws {
        await store.buy(try await offer(.yearly))
        store.opened()
        answer { _ in .init(status: .otherAccount) }
        await store.buy(try await offer(.lifetime))
        XCTAssertEqual(store.phase, .held(nil))
        XCTAssertEqual(shop.allTransactions().count, 1, "nothing more was charged")
    }

    func testReadsTheServersAnswer() throws {
        let moved = try ProStore.Reply(json: Data(#"{"status":"active","plan":{"unlimited":true,"reason":"purchase","plan":"lifetime","sales_on":true}}"#.utf8))
        XCTAssertEqual(moved.status, .active)
        XCTAssertEqual(moved.plan?.plan, .lifetime)
        XCTAssertEqual(try ProStore.Reply(json: Data(#"{"status":"other_account","plan":null}"#.utf8)).status, .otherAccount)
        XCTAssertThrowsError(try ProStore.Reply(json: Data("{}".utf8)))
    }
}
