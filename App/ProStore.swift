import Combine
import Foundation
import OSLog
import StoreKit

/// A plan with the price the App Store gave for it. Nothing here is typed in:
/// no price, no currency, no saving.
struct ProOffer: Identifiable {
    let plan: ProPlan
    let price: Decimal
    /// The App Store's own wording of the price.
    let displayPrice: String
    let format: Decimal.FormatStyle.Currency
    /// `nil` only for the made-up offers of the screenshot arguments.
    var product: Product?

    var id: ProPlan { plan }

    init(plan: ProPlan, price: Decimal, format: Decimal.FormatStyle.Currency, displayPrice: String? = nil,
         product: Product? = nil) {
        self.plan = plan
        self.price = price
        self.format = format
        self.displayPrice = displayPrice ?? price.formatted(format)
        self.product = product
    }

    init?(_ product: Product) {
        guard let plan = ProPlan(productID: product.id) else { return nil }
        self.init(plan: plan, price: product.price, format: product.priceFormatStyle,
                  displayPrice: product.displayPrice, product: product)
    }

    /// What a year comes to by the month.
    var perMonth: String? {
        plan == .yearly ? (price / 12).formatted(format) : nil
    }

    /// The whole percent a year saves over twelve months of Monthly, rounded
    /// down so it never claims more than it is. `nil` when it saves nothing.
    static func yearlySaving(_ offers: [ProOffer]) -> Int? {
        guard let yearly = offers.first(where: { $0.plan == .yearly })?.price,
              let monthly = offers.first(where: { $0.plan == .monthly })?.price, monthly > 0 else { return nil }
        let saved = (1 - yearly / (monthly * 12)) * 100
        let percent = Int(NSDecimalNumber(decimal: saved).doubleValue.rounded(.down))
        return percent > 0 ? percent : nil
    }
}

/// Selling Pro with StoreKit 2.
///
/// Apple says what was paid, the server says who has Pro (`Plan`). A purchase
/// unlocks at once on this phone, is posted to the server, and is finished
/// only when the server has given a real answer about it. Until then Apple
/// hands it back at every launch, so one made with no signal is never lost.
@MainActor
final class ProStore: ObservableObject {
    static let shared = ProStore()

    enum Catalog {
        case loading
        case ready([ProOffer])
        case unavailable
    }

    enum Phase: Equatable {
        case idle
        case buying
        case restoring
        /// Ask to Buy: someone else has to say yes.
        case waitingForApproval
        case failed(String)
        /// This Apple Account's Pro belongs to another bookmarker account.
        /// The words are why a try at moving it didn't work.
        case held(String?)
        case moving
        case done
    }

    /// One thing bought, as the server needs it.
    struct Proof: Sendable {
        let jws: String
        let id: UInt64
        let plan: ProPlan
        let expires: Date?
        let autoRenews: Bool?
        let isActive: Bool
        /// Signed by Xcode's local test store, which the server refuses.
        let isLocalTest: Bool
    }

    /// The `apple-purchase` function's answer.
    struct Reply {
        enum Status: String { case active, inactive, otherAccount = "other_account" }
        var status: Status
        var plan: Plan?

        init(status: Status, plan: Plan? = nil) {
            self.status = status
            self.plan = plan
        }

        init(json data: Data) throws {
            guard let row = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let status = (row["status"] as? String).flatMap(Status.init(rawValue:))
            else { throw Supabase.Failure.decoding }
            self.status = status
            plan = (row["plan"] as? [String: Any]).flatMap { try? Plan(row: $0) }
        }
    }

    @Published private(set) var catalog = Catalog.loading
    @Published private(set) var phase = Phase.idle
    /// A subscription on this Apple Account that will renew, for someone who
    /// has Lifetime and is still paying for it.
    @Published private(set) var stillRenewing = false

    /// Tells the server about a purchase. Replaced in tests.
    var post: (Proof, _ move: Bool, Supabase.Session) async throws -> Reply = ProStore.postToServer

    private weak var account: Account?
    private var listener: Task<Void, Never>?
    /// Bought for this account, and not yet answered for by the server.
    private var unanswered: Set<UInt64> = [] {
        didSet { account?.paidUnconfirmed = !unanswered.isEmpty }
    }
    private var unansweredUser: String?
    /// What "Move Pro to this account" would move.
    private var heldProof: Proof?

    private static let log = Logger(subsystem: "com.jpwilson.borkmarkr", category: "pro")

    /// Listens for purchases that arrive on their own: renewals, an approved
    /// Ask to Buy, one made on another device. From the app's `init`, or some
    /// are missed.
    func start() {
        guard listener == nil else { return }
        listener = Task { [weak self] in
            for await result in Transaction.updates {
                guard let self else { return }
                let reply = await self.deliver(result)
                if self.phase == .waitingForApproval, reply == .active || reply == .unanswered { self.phase = .done }
            }
        }
    }

    /// Whose purchases these are. Once the root view has its account.
    func attach(_ account: Account) {
        self.account = account
    }

    // MARK: Prices

    func loadOffers() async {
        #if DEBUG
        if let made = ScreenshotDefaults.proOffers { catalog = .ready(made); return }
        if ScreenshotDefaults.proState == "loading" { return }
        if ScreenshotDefaults.proState == "unavailable" { catalog = .unavailable; return }
        #endif
        if case .ready = catalog { return }
        catalog = .loading
        let products = (try? await Product.products(for: ProPlan.allCases.map(\.productID))) ?? []
        let offers = ProPlan.allCases.compactMap { plan in
            products.first { $0.id == plan.productID }.flatMap(ProOffer.init)
        }
        catalog = offers.isEmpty ? .unavailable : .ready(offers)
    }

    // MARK: Buying

    /// Clears what the last visit ended on, except an answer still awaited.
    func opened() {
        if phase != .waitingForApproval { phase = .idle }
        #if DEBUG
        if let staged = ScreenshotDefaults.proPhase { phase = staged }
        #endif
    }

    func buy(_ offer: ProOffer) async {
        guard !isBusy else { return }
        guard let account, let userID = account.session?.userID, let token = UUID(uuidString: userID) else {
            phase = .failed("Sign in first, so Pro goes to your account.")
            return
        }
        guard let product = offer.product else { return }
        phase = .buying

        // Apple won't sell the same subscription to one Apple Account twice,
        // so whatever it already holds is settled before asking for money.
        switch await claim(await entitlements()) {
        case .active: phase = .done; return
        case .elsewhere: phase = .held(nil); return
        case .unanswered:
            phase = account.paidUnconfirmed ? .done
                : .failed("We found a Pro purchase but can't confirm it yet, so nothing was charged. Try again in a few minutes.")
            return
        case .rejected:
            phase = .failed("We found a Pro purchase but couldn't verify it, so nothing was charged. Write to hello@bookmarker.lol and we'll sort it out.")
            return
        case .refused, nil: break
        }

        do {
            switch try await product.purchase(options: [.appAccountToken(token)]) {
            case .success(let result):
                switch await deliver(result) {
                case .active, .unanswered: phase = .done
                case .elsewhere: phase = .held(nil)
                case .refused: phase = .failed("Apple says that purchase isn't active. If you were charged, tap Restore Purchases.")
                case .rejected: phase = .failed("We couldn't verify that purchase. If you were charged, write to hello@bookmarker.lol and we'll put it right.")
                }
            case .pending: phase = .waitingForApproval
            case .userCancelled: phase = .idle
            @unknown default: phase = .idle
            }
        } catch StoreKitError.userCancelled {
            phase = .idle
        } catch {
            Self.log.error("Purchase failed: \(String(describing: error), privacy: .public)")
            phase = .failed("That didn't go through. Try again, or tap Restore Purchases if you've already paid.")
        }
    }

    /// Only ever from a tap: `AppStore.sync()` may ask for a password.
    func restore() async {
        guard !isBusy else { return }
        phase = .restoring
        do { try await AppStore.sync() } catch StoreKitError.userCancelled {
            phase = .idle
            return
        } catch {
            phase = .failed("Couldn't reach the App Store. Check your connection and try again.")
            return
        }
        switch await claim(await entitlements()) {
        case .active: phase = .done
        case .elsewhere: phase = .held(nil)
        case .unanswered:
            phase = account?.paidUnconfirmed == true ? .done
                : .failed("We found your purchase but can't confirm it yet. Try again in a few minutes.")
        case .rejected:
            phase = .failed("We found a purchase but couldn't verify it. Write to hello@bookmarker.lol and we'll sort it out.")
        case .refused, nil: phase = .failed("No active Pro purchase on this Apple Account.")
        }
    }

    /// "Move Pro to this account". The server allows it once a day.
    func moveHere() async {
        guard let heldProof, let account, let session = await account.currentSession() else {
            phase = .held("Couldn't reach bookmarker. Try again in a moment.")
            return
        }
        phase = .moving
        do {
            let reply = try await post(heldProof, true, session)
            if let plan = reply.plan { account.adopt(plan) }
            switch reply.status {
            case .active: phase = .done
            case .otherAccount: phase = .held("Pro was already moved in the last day. You can move it again tomorrow.")
            case .inactive: phase = .held("That purchase has ended, so there's nothing to move.")
            }
        } catch Supabase.Failure.http(503, _) {
            phase = .held("Apple hasn't confirmed that purchase yet. Try again in a few minutes.")
        } catch Supabase.Failure.http(400, _) {
            phase = .held("We couldn't verify that purchase. Write to hello@bookmarker.lol and we'll sort it out.")
        } catch {
            phase = .held("Couldn't reach bookmarker. Try again in a moment.")
        }
    }

    private var isBusy: Bool { [.buying, .restoring, .moving].contains(phase) }

    // MARK: Telling the server

    /// What came of one purchase.
    enum Outcome {
        case active
        /// The server says it belongs to another account.
        case elsewhere
        /// The server couldn't be asked, or Apple hasn't confirmed it to the
        /// server yet (503). Ours on trust until it has.
        case unanswered
        /// It failed the server's check (400). Not unlocked, not finished.
        case rejected
        /// Not Apple's, not for Pro, or over.
        case refused
    }

    /// Purchases Apple is still holding for us: at launch, on coming back to
    /// the app, and after signing in.
    func deliverUnfinished() async {
        for await result in Transaction.unfinished { _ = await deliver(result) }
        // Finished before, asked about again, and still without an answer.
        if !unanswered.isEmpty { _ = await claim(await entitlements()) }
        await readRenewals()
    }

    /// Posts one purchase and finishes it once the server has answered.
    @discardableResult
    func deliver(_ result: VerificationResult<Transaction>) async -> Outcome {
        guard case .verified(let transaction) = result, let proof = await Self.proof(result) else { return .refused }
        // Signed out: leave it, Apple will hand it over again.
        guard let account, let userID = account.session?.userID else { return .unanswered }
        if unansweredUser != userID {
            unansweredUser = userID
            unanswered = []
        }
        if !proof.isActive {
            unanswered.remove(proof.id)
        } else if transaction.appAccountToken == UUID(uuidString: userID) {
            unanswered.insert(proof.id)
        }

        guard let session = await account.currentSession(), session.userID == userID else { return .unanswered }
        let reply: Reply
        do {
            reply = try await post(proof, false, session)
        } catch Supabase.Failure.http(400, _) {
            Self.log.error("The server turned a purchase down")
            unanswered.remove(proof.id)
            return .rejected
        } catch {
            return .unanswered
        }
        if account.session?.userID == userID, let plan = reply.plan { account.adopt(plan) }
        unanswered.remove(proof.id)
        await transaction.finish()

        switch reply.status {
        case .active: return .active
        case .inactive: return .refused
        case .otherAccount:
            heldProof = proof
            return .elsewhere
        }
    }

    /// Everything this Apple Account holds now, told to the server. The best
    /// answer wins; `nil` when it holds nothing.
    private func claim(_ held: [VerificationResult<Transaction>]) async -> Outcome? {
        var outcomes: [Outcome] = []
        for result in held { outcomes.append(await deliver(result)) }
        for best in [Outcome.active, .elsewhere, .unanswered, .rejected, .refused] where outcomes.contains(best) { return best }
        return nil
    }

    private func entitlements() async -> [VerificationResult<Transaction>] {
        var held: [VerificationResult<Transaction>] = []
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result, ProPlan(productID: transaction.productID) != nil { held.append(result) }
        }
        return held
    }

    private func readRenewals() async {
        var renewing = false
        for result in await entitlements() {
            if let proof = await Self.proof(result), proof.plan.renews, proof.autoRenews == true { renewing = true }
        }
        if stillRenewing != renewing { stillRenewing = renewing }
    }

    private static func proof(_ result: VerificationResult<Transaction>) async -> Proof? {
        guard case .verified(let transaction) = result, let plan = ProPlan(productID: transaction.productID) else { return nil }
        var autoRenews: Bool?
        if plan.renews, let status = await transaction.subscriptionStatus,
           case .verified(let info) = status.renewalInfo { autoRenews = info.willAutoRenew }
        let isOver = transaction.revocationDate != nil || transaction.isUpgraded
            || (transaction.expirationDate.map { $0 < .now } ?? false)
        return Proof(jws: result.jwsRepresentation, id: transaction.id, plan: plan,
                     expires: transaction.expirationDate, autoRenews: autoRenews, isActive: !isOver,
                     isLocalTest: transaction.environment == .xcode)
    }

    private static func postToServer(_ proof: Proof, move: Bool, session: Supabase.Session) async throws -> Reply {
        #if DEBUG
        // Xcode signs its own test purchases and the server turns them away,
        // so a Debug build answers for it.
        if proof.isLocalTest { return localReply(proof) }
        #endif
        let body = try JSONSerialization.data(withJSONObject: ["jws": proof.jws, "move": move] as [String: Any])
        return try Reply(json: await Supabase.invoke(function: "apple-purchase", bodyJSON: body, session: session, timeout: 20))
    }

    #if DEBUG
    static func localReply(_ proof: Proof) -> Reply {
        guard proof.isActive else { return Reply(status: .inactive) }
        return Reply(status: .active, plan: Plan(unlimited: true, reason: .purchase, plan: proof.plan,
                                                 expiresAt: proof.expires, autoRenew: proof.autoRenews))
    }
    #endif
}
