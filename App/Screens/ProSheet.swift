import StoreKit
import SwiftUI
import SwiftData

/// bookmarker Pro: what it costs, and everything that can happen to buying it.
///
/// One full-height screen with three doors (`Origin`). For someone it is for
/// sale to, it is the pricing page: clay across the top, why, three plans,
/// one button that says the price. For everyone else it says what they have.
///
/// Every price, saving and per-month figure comes from the App Store
/// (`ProOffer`). When it can't be reached there is no price and no Buy button.
struct ProSheet: View {
    let origin: Origin
    @ObservedObject var account: Account
    @ObservedObject private var store = ProStore.shared

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accent) private var accent

    @State private var chosen = Plan.yearly
    /// How many borks were waiting when the screen opened, so the success
    /// screen can still say how many went in.
    @State private var waiting = 0
    @State private var liveCount = 0
    @State private var managing = false

    var body: some View {
        GeometryReader { screen in
            Group {
                if mode == .selling {
                    pricing(artHeight: artHeight(in: screen.size.height))
                } else {
                    ProNotice(mode: mode, plan: account.plan, waiting: waiting, message: heldMessage,
                              stillRenewing: store.stillRenewing, isMoving: store.phase == .moving,
                              sceneHeight: min(340, screen.size.height * (typeSize.isAccessibilitySize ? 0.26 : 0.42)),
                              onManage: { managing = true },
                              onMove: { Task { await store.moveHere() } },
                              onClose: { dismiss() })
                }
            }
        }
        .background(Tokens.paper)
        .overlay(alignment: .topTrailing) { closeButton }
        .presentationDetents([.large])
        .claySheet()
        .interactiveDismissDisabled(isWorking)
        .manageSubscriptionsSheet(isPresented: $managing)
        .onAppear {
            liveCount = Store.liveCount(in: context)
            waiting = Store.waitingCount(in: context)
            store.opened()
        }
        .task {
            await store.loadOffers()
            await store.deliverUnfinished()
        }
        .onChange(of: store.phase) { _, phase in
            switch phase {
            case .failed(let text), .held(.some(let text)): AccessibilityNotification.Announcement(text).post()
            case .done, .held(nil), .waitingForApproval: AccessibilityNotification.ScreenChanged().post()
            default: break
            }
        }
    }

    // MARK: What to show

    enum Mode: Equatable {
        case selling
        case done, approval, held
        case pro, lifetime, early, unlimited
        /// Free, and Pro is not for sale: switched off while this was open.
        case notForSale
    }

    private var mode: Mode {
        switch store.phase {
        case .done: return .done
        case .waitingForApproval: return .approval
        case .held, .moving: return .held
        default: break
        }
        if account.paidUnconfirmed { return .pro }
        guard let plan = account.plan, plan.unlimited else { return account.canBuyPro ? .selling : .notForSale }
        return switch plan.reason {
        case .purchase: plan.plan == .lifetime ? .lifetime : .pro
        case .early: .early
        default: .unlimited
        }
    }

    private var isWorking: Bool { [.buying, .restoring, .moving].contains(store.phase) }

    private var heldMessage: String? {
        if case .held(let text) = store.phase { text } else { nil }
    }

    private func artHeight(in height: CGFloat) -> CGFloat {
        typeSize.isAccessibilitySize ? 130 : min(250, max(136, height * 0.27))
    }

    // MARK: The pricing page

    private func pricing(artHeight: CGFloat) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                ProArt(name: "questScroll", height: artHeight)
                VStack(spacing: 16) {
                    words
                    benefits
                    plans
                    // At the largest text sizes a pinned bar would leave no
                    // room to read, so the button takes its turn in the page.
                    if typeSize.isAccessibilitySize { buyBar }
                    smallPrint
                }
                .padding(.horizontal, Tokens.gutter)
                .padding(.top, 2)
                .padding(.bottom, 20)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !typeSize.isAccessibilitySize {
                buyBar
                    .padding(.horizontal, Tokens.gutter)
                    .padding(.top, 12)
                    .padding(.bottom, 6)
                    .background {
                        Tokens.paper
                            .overlay(alignment: .top) { Tokens.hairline.frame(height: 1) }
                            .ignoresSafeArea(edges: .bottom)
                    }
            }
        }
    }

    private var words: some View {
        VStack(spacing: 6) {
            Text(headline)
                .proHeadline()
            Text(reason)
                .textRole(.body, color: Tokens.inkSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    private var freeLimit: Int { account.plan?.limit ?? liveCount }

    private var headline: String {
        if waiting > 0 { return "\(Copy.countedBorks(waiting)) waiting." }
        if liveCount >= freeLimit { return "\(Copy.countedBorks(liveCount)) saved." }
        return "Your first \(freeLimit) are free."
    }

    private var reason: String {
        if waiting > 0 {
            return "Your free library is full at \(freeLimit).\nGo Pro and \(waiting == 1 ? "it joins" : "they join") right away."
        }
        if liveCount >= freeLimit { return "That fills your free library.\nGo Pro and keep going." }
        return "Go Pro when your library outgrows them."
    }

    private var benefits: some View {
        VStack(alignment: .leading, spacing: 7) {
            ProBenefit("Unlimited bookmarks", strong: true)
            ProBenefit("Import the thousands you already have")
            ProBenefit("Everything in Free, on iPhone and the web")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var plans: some View {
        switch store.catalog {
        case .loading:
            VStack(spacing: 10) {
                ForEach(Plan.allCases) { ProPlanCard.Blank(plan: $0) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading prices")
        case .ready(let offers):
            VStack(spacing: 10) {
                ForEach(offers) { offer in
                    Button {
                        Haptics.select()
                        withAnimation(Motion.snap) { chosen = offer.plan }
                    } label: {
                        ProPlanCard(offer: offer, saving: offer.plan == .yearly ? ProOffer.yearlySaving(offers) : nil,
                                    isChosen: offer.plan == current(offers)?.plan)
                    }
                    .buttonStyle(PressableStyle(scale: 0.985))
                    .accessibilityIdentifier("pro-plan-\(offer.plan.rawValue)")
                }
            }
            .disabled(isWorking)
        case .unavailable:
            VStack(spacing: 4) {
                Text("Prices aren't available right now")
                    .textRole(.cardTitle, color: Tokens.ink)
                Text("The App Store isn't answering. Nothing you've saved is affected.")
                    .textRole(.meta)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(20)
            .frame(maxWidth: .infinity)
            .cardSurface()
            .accessibilityElement(children: .combine)
        }
    }

    /// The chosen plan, or the first there is when that one didn't load.
    private func current(_ offers: [ProOffer]) -> ProOffer? {
        offers.first { $0.plan == chosen } ?? offers.first
    }

    // MARK: The button

    private var buyBar: some View {
        VStack(spacing: 8) {
            if case .failed(let text) = store.phase {
                Text(text)
                    .textRole(.meta, color: Tokens.destructive)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("pro-failed")
            }
            switch store.catalog {
            case .loading:
                Button("Loading prices…") {}
                    .buttonStyle(.clayPrimary)
                    .disabled(true)
            case .ready(let offers):
                if let offer = current(offers) {
                    Button { Task { await store.buy(offer) } } label: {
                        if isWorking {
                            HStack(spacing: 10) {
                                ProgressView().tint(.white)
                                Text(store.phase == .restoring ? "Looking for your purchase…" : "Waiting for Apple…")
                            }
                        } else {
                            Text(Self.buyTitle(offer))
                        }
                    }
                    .buttonStyle(ProBuyStyle())
                    .allowsHitTesting(!isWorking)
                    .accessibilityIdentifier("pro-buy")
                    Text(Self.termsLine(offer))
                        .textRole(.meta)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .unavailable:
                Button("Try again") { Task { await store.loadOffers() } }
                    .buttonStyle(.clayPrimary)
            }
        }
    }

    static func buyTitle(_ offer: ProOffer) -> String {
        offer.plan == .lifetime
            ? "Go Pro for life, \(offer.displayPrice)"
            : "Go Pro, \(offer.displayPrice) \(offer.plan.period)"
    }

    static func termsLine(_ offer: ProOffer) -> String {
        switch offer.plan {
        case .monthly: "Renews every month until you cancel."
        case .yearly: "Renews every year until you cancel."
        case .lifetime: "One payment. It never renews."
        }
    }

    // MARK: Small print

    /// What App Review asks for beside a subscription (3.1.2): how it renews,
    /// how to stop it, Restore, the terms and the privacy policy.
    private var smallPrint: some View {
        VStack(spacing: 8) {
            let links = Group {
                Button("Restore Purchases") { Task { await store.restore() } }
                    .disabled(isWorking)
                Link("Terms", destination: URL(string: "https://bookmarker.lol/terms.html")!)
                Link("Privacy", destination: URL(string: "https://bookmarker.lol/privacy.html")!)
            }
            .buttonStyle(.clayQuiet)
            .multilineTextAlignment(.center)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 22) { links }
                VStack(spacing: 0) { links }
            }
            Text("Payment is charged to your Apple Account when you confirm. Monthly and Yearly renew by themselves at the price shown unless you cancel at least 24 hours before the period ends, in Settings, your name, Subscriptions. Lifetime is one payment.")
                .textRole(.meta)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Tokens.ink)
                .frame(width: 32, height: 32)
                .background(Tokens.surface.opacity(0.92), in: Circle())
                .frame(width: Tokens.minTapTarget, height: Tokens.minTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 14)
        .padding(.trailing, 12)
        .disabled(isWorking)
        .accessibilityLabel("Close")
    }
}

extension ProSheet {
    /// Which door the screen was opened from.
    enum Origin: String {
        case milestone = "app-milestone"
        case you = "app-you"
        /// A save went past the limit, or the Library's waiting row.
        case limit = "app-limit"
    }

    typealias Plan = ProPlan
}

// MARK: - When it comes up by itself

/// When the Pro screen comes up by itself: once each as the live library first
/// reaches 100, 250 and 500 borks, and once when saves start to wait. Live is
/// the count `SaveLimit` and the Library's stats line use, so waiting borks
/// are left out.
///
/// The sign-in sheet's rules, on the same bookkeeping (`MilestoneLedger`)
/// under keys of its own:
///
/// - **Never on launch.** Only a crossing this install saw counts. A library
///   already past 100 when this build first looks never gets the 100 sheet,
///   and an import that crosses two shows one, for the higher.
/// - **Never on top of anything,** the Add sheet included, and never while
///   the sign-in sheet is due or up: that one is about not losing the
///   library, so it goes first. A milestone that can't be shown stays due
///   for the next time the Library is clear. `LibraryView.readNudgePolicy`
///   keeps both rules.
///
/// **Only to someone it is for sale to** (`Account.canBuyPro`): signed in, on
/// the free plan, and sales on. What a library crosses otherwise is passed
/// over, not saved up (the watermark keeps moving), so switching sales on
/// never sets a sheet off.
@MainActor
enum ProNudge {
    static let milestones = [100, 250, 500]

    private static let ledger = MilestoneLedger(prefix: "proNudge")

    /// Pure, like `SignInNudge.dueMilestone`: it decides, the caller records.
    static func dueMilestone(borks: Int, canBuy: Bool) -> Int? {
        canBuy ? ledger.due(milestones, borks: borks) : nil
    }

    static func recordSeen(_ borks: Int) {
        ledger.recordSeen(borks)
    }

    /// The sheet went up, so that milestone is spent for good.
    static func recordSheetShown(_ milestone: Int) {
        ledger.recordShown(milestone)
    }

    // MARK: Waiting saves

    private static let offeredKey = "proNudgeWaitingOfferedAt"

    /// Whether a save that has just had to wait may raise the screen. Once a
    /// week at most: between times the Library's own row says it, every time.
    static func waitingOfferDue(now: Date = .now, in defaults: UserDefaults = .standard) -> Bool {
        guard let last = defaults.object(forKey: offeredKey) as? Date else { return true }
        return now.timeIntervalSince(last) >= 7 * 86_400
    }

    static func recordWaitingOffer(now: Date = .now, in defaults: UserDefaults = .standard) {
        defaults.set(now, forKey: offeredKey)
    }
}
