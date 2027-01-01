import Foundation

/// How Pro is paid for. The raw value is what the server calls it and the end
/// of the App Store product id.
enum ProPlan: String, CaseIterable, Identifiable, Sendable, Codable {
    case yearly, monthly, lifetime

    var id: String { rawValue }

    static let productPrefix = "com.jpwilson.borkmarkr.pro."
    var productID: String { Self.productPrefix + rawValue }

    init?(productID: String) {
        guard productID.hasPrefix(Self.productPrefix) else { return nil }
        self.init(rawValue: String(productID.dropFirst(Self.productPrefix.count)))
    }

    var name: String {
        switch self {
        case .monthly: "Monthly"
        case .yearly: "Yearly"
        case .lifetime: "Lifetime"
        }
    }

    /// After a price: "$4.99 a month".
    var period: String {
        switch self {
        case .monthly: "a month"
        case .yearly: "a year"
        case .lifetime: "once"
        }
    }

    var renews: Bool { self != .lifetime }
}

/// What the server says this account may hold: the answer to `my_plan()`.
///
/// The server works out who is Pro and which saves are live; the app only
/// shows it. `nil` (never answered) means no limit at all, so a server
/// without the function, or a phone with no signal, limits nobody.
struct Plan: Codable, Equatable, Sendable {
    enum Reason: String, Codable, Sendable {
        /// Set by hand for this account, either way.
        case override
        /// The account is older than Pro: unlimited, free, for good.
        case early
        case purchase
        /// Pro hasn't launched, so nothing is limited.
        case limitsOff = "limits_off"
        case free
    }

    var unlimited: Bool
    var reason: Reason
    var limit: Int?
    /// The saves that count. Only when limited.
    var liveIDs: [String]?
    var waiting: Int
    var plan: ProPlan?
    var expiresAt: Date?
    var autoRenew: Bool?
    var salesOn: Bool

    /// Saves this account may hold, or `nil` for no limit.
    var saveLimit: Int? { unlimited ? nil : limit }

    /// Whether to offer Pro. Never to someone who is already unlimited: an
    /// account from before launch is about to be told it is free for good.
    var offersPro: Bool { salesOn && !unlimited }

    /// Apple is still taking money for this, so deleting the account matters.
    var isSubscription: Bool { reason == .purchase && plan?.renews == true }

    // MARK: Reading the server

    /// Throws unless it is the object `my_plan()` promises. A half-read plan
    /// is worse than none, so a limited one must carry its limit and its ids.
    init(json data: Data) throws {
        guard let row = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Supabase.Failure.decoding
        }
        try self.init(row: row)
    }

    init(row: [String: Any]) throws {
        guard let unlimited = row["unlimited"] as? Bool,
              let reason = (row["reason"] as? String).flatMap(Reason.init(rawValue:))
        else { throw Supabase.Failure.decoding }
        self.unlimited = unlimited
        self.reason = reason
        limit = row["limit"] as? Int
        liveIDs = row["live_ids"] as? [String]
        guard unlimited || (limit != nil && liveIDs != nil) else { throw Supabase.Failure.decoding }
        waiting = row["waiting"] as? Int ?? 0
        plan = (row["plan"] as? String).flatMap(ProPlan.init(rawValue:))
        expiresAt = (row["expires_at"] as? String).flatMap(SupabaseDate.parse)
        autoRenew = row["auto_renew"] as? Bool
        salesOn = row["sales_on"] as? Bool ?? false
    }

    init(unlimited: Bool, reason: Reason, limit: Int? = nil, liveIDs: [String]? = nil, waiting: Int = 0,
         plan: ProPlan? = nil, expiresAt: Date? = nil, autoRenew: Bool? = nil, salesOn: Bool = true) {
        self.unlimited = unlimited
        self.reason = reason
        self.limit = limit
        self.liveIDs = liveIDs
        self.waiting = waiting
        self.plan = plan
        self.expiresAt = expiresAt
        self.autoRenew = autoRenew
        self.salesOn = salesOn
    }

    // MARK: The last answer, kept per account

    private static func key(_ userID: String) -> String { "plan." + userID }

    static func cached(for userID: String, in defaults: UserDefaults = .standard) -> Plan? {
        defaults.data(forKey: key(userID)).flatMap { try? JSONDecoder().decode(Plan.self, from: $0) }
    }

    func cache(for userID: String, in defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key(userID))
    }

    static func forget(_ userID: String, in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(userID))
    }
}
