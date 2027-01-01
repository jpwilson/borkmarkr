import Foundation

/// An event as it waits to be sent: what happened, when, and in which version.
/// The install id is not here. It is added as a batch leaves (`UsageUpload`).
struct UsageRecord: Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var at: Date
    var words: [String: String]
    var flags: [String: Bool]
    var version: String
    var build: String

    init(_ event: UsageEvent, at: Date, version: String, build: String) {
        id = UUID()
        name = event.name
        self.at = at
        words = [:]
        flags = [:]
        for (key, value) in event.properties {
            switch value {
            case .word(let word): words[key] = word
            case .flag(let flag): flags[key] = flag
            }
        }
        self.version = version
        self.build = build
    }
}

/// Events waiting to be sent, one small file each, in the App Group.
///
/// Files rather than one list for the reason the save inbox is (`Store`): the
/// Share Extension and the app both add to it, possibly at once, and two
/// writers on one file lose events. A file each needs no coordination, is
/// there after a crash or a relaunch, and is deleted only once it was sent.
///
/// Bounded: past `limit` the oldest go. Every method is quick, does its own
/// file work on the caller's thread, and fails silently.
struct UsageQueue: Sendable {
    let folder: URL
    var limit = 500

    struct Entry: Sendable {
        let file: URL
        let record: UsageRecord
    }

    func add(_ record: UsageRecord) {
        guard let data = try? JSONEncoder().encode(record) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Named by time, so the order of names is the order of events.
        let stamp = String(format: "%015.0f", max(0, record.at.timeIntervalSince1970 * 1000))
        try? data.write(to: folder.appendingPathComponent("\(stamp)-\(record.id.uuidString).json"), options: .atomic)
        let waiting = files()
        if waiting.count > limit { remove(Array(waiting.prefix(waiting.count - limit))) }
    }

    /// The oldest `count`. A file that can't be read never will be: it goes.
    func oldest(_ count: Int) -> [Entry] {
        var entries: [Entry] = []
        for file in files() where entries.count < count {
            if let data = try? Data(contentsOf: file),
               let record = try? JSONDecoder().decode(UsageRecord.self, from: data) {
                entries.append(Entry(file: file, record: record))
            } else {
                remove([file])
            }
        }
        return entries
    }

    func remove(_ files: [URL]) {
        for file in files { try? FileManager.default.removeItem(at: file) }
    }

    func clear() { try? FileManager.default.removeItem(at: folder) }

    var count: Int { files().count }

    private func files() -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return all.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

/// How the app and the Share Extension say that something happened:
/// `Usage.shared.record(.topicOpened(UsageTopic(id)))`.
///
/// It only writes to the queue. Sending is the app's (`UsageUpload`): the
/// extension lives for seconds under a hard memory cap and is killed without
/// warning, so a request from there would often be lost, and would be one
/// more thing between a person and the app they were sharing from.
///
/// Does nothing unless this is a build people use (`isLive`) and "Share usage
/// data" is on.
final class Usage: Sendable {
    static let shared = Usage(folder: sharedFolder, defaults: sharedDefaults, isLive: isLiveBuild)

    /// The You tab's switch. On unless turned off. In the App Group, because
    /// the extension obeys it too.
    static let sharingKey = "usage.sharing"
    static let installIDKey = "usage.installID"

    static var sharedDefaults: UserDefaults { UserDefaults(suiteName: Store.appGroupID) ?? .standard }

    private static var sharedFolder: URL {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Store.appGroupID)
            ?? URL.applicationSupportDirectory
        return base.appendingPathComponent("usage", isDirectory: true)
    }

    /// Never a debug build and never a simulator, which is every test run,
    /// screenshot and demo. They share a PostHog project with real people.
    static var isLiveBuild: Bool {
        #if DEBUG || targetEnvironment(simulator)
        false
        #else
        true
        #endif
    }

    let queue: UsageQueue
    let isLive: Bool
    nonisolated(unsafe) private let defaults: UserDefaults
    private let work = DispatchQueue(label: "com.jpwilson.borkmarkr.usage", qos: .utility)
    private let version: String
    private let build: String

    init(folder: URL, defaults: UserDefaults, isLive: Bool, bundle: Bundle = .main) {
        queue = UsageQueue(folder: folder)
        self.defaults = defaults
        self.isLive = isLive
        version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }

    var isOn: Bool { isLive && (defaults.object(forKey: Self.sharingKey) as? Bool ?? true) }

    /// `at` is for things learned about later (a share, drained from the inbox).
    func record(_ event: UsageEvent, at date: Date = .now) {
        guard isOn else { return }
        let record = UsageRecord(event, at: date, version: version, build: build)
        #if SHARE_EXTENSION
        // The process may be gone in a moment: written before returning.
        work.sync { queue.add(record) }
        #else
        work.async { [self] in
            // The switch may have gone off since, and the queue been cleared.
            guard isOn else { return }
            queue.add(record)
        }
        #endif
    }

    /// The switch went off: nothing waiting is kept, and the install id goes
    /// too, so turning it on again starts as somebody new.
    func forget() {
        work.sync {
            queue.clear()
            defaults.removeObject(forKey: Self.installIDKey)
        }
    }

    /// Waits for everything recorded so far to be on disk.
    func settle() { work.sync {} }

    /// A random number for this install, made when first needed. Not Apple's
    /// advertising or vendor id, and never joined to an account.
    func installID() -> String {
        work.sync {
            if let id = defaults.string(forKey: Self.installIDKey) { return id }
            let id = UUID().uuidString.lowercased()
            defaults.set(id, forKey: Self.installIDKey)
            return id
        }
    }
}
