import Foundation

enum EnrichmentPolicy {
    /// The read every save has had once it is current.
    static let version = 2
    /// X and Threads are read once more: version 2 kept X's oEmbed alone and
    /// dropped the page's picture and date. The web stamps 3 for them too.
    static let postVersion = 3

    /// The version a save of this platform is read up to.
    static func version(for platform: Platform) -> Int {
        platform.carriesTextPosts ? postVersion : version
    }

    static func due(version: Int?, attempts: Int?, lastAttempt: Date?, target: Int = Self.version,
                    now: Date = .now) -> Bool {
        guard (version ?? 0) < target, (attempts ?? 0) < 3 else { return false }
        return lastAttempt.map { now.timeIntervalSince($0) >= 3600 } ?? true
    }

    /// The version to keep when a copy from the server lands on this one: a
    /// read is never undone by a copy that read less. A `nil` from the server
    /// is a deliberate "read it again" and is kept.
    static func merged(local: Int?, remote: Int?) -> Int? {
        guard let remote else { return nil }
        return max(local ?? 0, remote)
    }

    /// Nil is a legacy record: we cannot prove who chose its filing.
    static func mayFile(source: String?) -> Bool { source == "automatic" }
}
