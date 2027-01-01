import SwiftUI
import UIKit

/// Sends what `Usage` has queued to PostHog's public capture endpoint.
///
/// Plain HTTPS with `URLSession`, no SDK: the app has no third-party code, and
/// an SDK would collect by default what we promise not to (device details,
/// screen names, a profile per person). See "The iPhone app counts what is
/// used" in DECISIONS.md.
///
/// Runs when the app comes to the front and when it leaves. Nothing waits on
/// it, and a failure is silent: the events stay queued for the next time.
@MainActor
final class UsageUpload {
    static let shared = UsageUpload(usage: .shared, send: post)

    /// The website's project token, public by design: it can only add events.
    private nonisolated static let token = "phc_o34s8vv6TWjzDemdh39CAW8d4R52qFzVt2RZCnQEEKqx"
    private nonisolated static let endpoint = URL(string: "https://us.i.posthog.com/batch/")!
    nonisolated static let batchSize = 50

    /// Returns the HTTP status; throws when there was no answer.
    typealias Send = @Sendable (Data) async throws -> Int

    private let usage: Usage
    private let send: Send
    private var running: Task<Void, Never>?

    init(usage: Usage, send: @escaping Send) {
        self.usage = usage
        self.send = send
    }

    /// Sends everything waiting, oldest first. One run at a time.
    @discardableResult
    func flush() -> Task<Void, Never>? {
        guard usage.isOn else { return nil }
        if let running { return running }
        let usage = self.usage, send = self.send
        let task = Task.detached(priority: .utility) {
            usage.settle()
            while !Task.isCancelled, usage.isOn {
                let batch = usage.queue.oldest(Self.batchSize)
                guard !batch.isEmpty,
                      let body = Self.body(batch.map(\.record), installID: usage.installID()),
                      let status = try? await send(body), !Task.isCancelled else { return }
                switch status {
                case 200..<300: usage.queue.remove(batch.map(\.file))
                case 408, 429, 500...: return   // their trouble: later
                default: usage.queue.remove(batch.map(\.file))   // refused, and always would be
                }
            }
        }
        running = task
        Task {
            await task.value
            if running == task { running = nil }
        }
        return task
    }

    /// As the app leaves: iOS gives a few seconds more to finish.
    func flushBeforeSuspending() {
        guard let task = flush() else { return }
        var id = UIBackgroundTaskIdentifier.invalid
        func end() {
            guard id != .invalid else { return }
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
        id = UIApplication.shared.beginBackgroundTask(withName: "usage") {
            MainActor.assumeIsolated { task.cancel(); end() }
        }
        Task { await task.value; end() }
    }

    /// The "Share usage data" switch was turned off.
    func stop() {
        running?.cancel()
        running = nil
        usage.forget()
    }

    // MARK: What is sent

    nonisolated static func body(_ records: [UsageRecord], installID: String, channel: String = channel) -> Data? {
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let batch: [[String: Any]] = records.map { record in
            var properties: [String: Any] = [:]
            for (key, word) in record.words { properties[key] = word }
            for (key, flag) in record.flags { properties[key] = flag }
            // The project also holds the website and other products.
            properties["app"] = "bookmarker-ios"
            properties["channel"] = channel
            properties["$lib"] = "bookmarker-ios"
            properties["$app_version"] = record.version
            properties["$app_build"] = record.build
            // No person, no place. PostHog stores the sender's address unless
            // the event names one, so it names nobody's.
            properties["$process_person_profile"] = false
            properties["$geoip_disable"] = true
            properties["$ip"] = "0.0.0.0"
            return ["event": record.name, "distinct_id": installID, "uuid": record.id.uuidString.lowercased(),
                    "timestamp": dates.string(from: record.at), "properties": properties]
        }
        return try? JSONSerialization.data(withJSONObject: ["api_key": token, "batch": batch])
    }

    /// TestFlight and App Review are not customers.
    nonisolated static var channel: String {
        Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt" ? "test" : "appstore"
    }

    /// No cookies, no cache, and a User-Agent that says only which app it is.
    private nonisolated static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.httpShouldSetCookies = false
        config.httpAdditionalHeaders = ["User-Agent": "bookmarker-ios", "Accept-Language": "en"]
        return URLSession(configuration: config)
    }()

    private nonisolated static func post(_ body: Data) async throws -> Int {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (_, response) = try await session.data(for: request)
        return (response as? HTTPURLResponse)?.statusCode ?? 0
    }
}

/// One `app_opened` a visit: a first look, or the first after half an hour
/// away. Without the gap, every glance at a notification would be a visit.
@MainActor
enum UsageVisit {
    private static let lastSeenKey = "usage.lastSeenAt"
    private static let gap: TimeInterval = 30 * 60
    private static var launched = false

    static func opened(signedIn: Bool, library: Int) {
        let defaults = UserDefaults.standard
        let last = defaults.object(forKey: lastSeenKey) as? Date
        let start: UsageEvent.Start = launched ? .back : .cold
        launched = true
        defer { defaults.set(Date.now, forKey: lastSeenKey) }
        guard isNewVisit(last: last) else { return }
        Usage.shared.record(.appOpened(daysSinceInstall: ReviewPrompter.daysInstalled, start: start,
                                       signedIn: signedIn, library: library))
    }

    static func left() { UserDefaults.standard.set(Date.now, forKey: lastSeenKey) }

    static func isNewVisit(last: Date?, now: Date = .now) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= gap || now < last
    }
}

extension View {
    /// Records `event` the first time this view appears, and not again when a
    /// sheet over it closes or a page pushed on top of it is popped.
    func recordsOnce(_ event: @autoclosure @escaping () -> UsageEvent) -> some View {
        modifier(RecordsOnce(event: event))
    }
}

private struct RecordsOnce: ViewModifier {
    let event: () -> UsageEvent
    @State private var recorded = false

    func body(content: Content) -> some View {
        content.onAppear {
            guard !recorded else { return }
            recorded = true
            Usage.shared.record(event())
        }
    }
}
