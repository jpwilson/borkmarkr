import Foundation

/// What a saved post says and shows, worked out from what is stored.
///
/// Pure Foundation, so it compiles into the share extension and can be
/// checked on macOS. The web's `docs/post-content.js` answers the same
/// questions the same way.
enum PostContent {

    // MARK: - Pictures

    /// True for a picture of the author rather than of the post.
    ///
    /// X's page for a text-only post gives the author's profile picture as its
    /// `og:image`. It is kept (it is the avatar on a words card) but it is
    /// never the post's picture.
    static func isAvatar(_ url: URL?) -> Bool {
        guard let url else { return false }
        let path = url.path.lowercased()
        return path.contains("/profile_images/") || path.contains("/profile_banners/")
    }

    static func isAvatar(_ string: String?) -> Bool {
        isAvatar(string.flatMap(URL.init(string:)))
    }

    /// The picture to keep when a new read arrives: a real picture is never
    /// replaced by an avatar.
    static func keptImage(current: String?, incoming: String?) -> String? {
        guard let incoming, !incoming.isEmpty else { return current }
        if let current, !current.isEmpty, !isAvatar(current), isAvatar(incoming) { return current }
        return incoming
    }

    // MARK: - When it was posted

    /// X's epoch for status IDs, in milliseconds.
    private static let xEpochMillis: UInt64 = 1_288_834_974_657

    /// When the post went up, read from its ID: an X status ID carries the
    /// milliseconds since X's epoch in its top bits, a TikTok video ID the
    /// Unix seconds in its top 32 bits. `nil` for any other link, or an ID
    /// that decodes to a date outside 2006 … tomorrow.
    static func postedAt(from url: URL?, now: Date = .now) -> Date? {
        guard let url else { return nil }
        let segments = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        let date: Date?
        switch Platform.detect(from: url) {
        case .x:
            guard let index = segments.firstIndex(of: "status"), index + 1 < segments.count,
                  let id = UInt64(segments[index + 1]),
                  // Posts from before November 2010 have small, plain
                  // counters (`/status/20`) with no time in them.
                  id >= 1_000_000_000_000 else { return nil }
            date = Date(timeIntervalSince1970: TimeInterval((id >> 22) + xEpochMillis) / 1000)
        case .tiktok:
            guard let index = segments.firstIndex(where: { $0 == "video" || $0 == "photo" }),
                  index + 1 < segments.count,
                  let id = UInt64(segments[index + 1]) else { return nil }
            date = Date(timeIntervalSince1970: TimeInterval(id >> 32))
        default:
            return nil
        }
        guard let date,
              date > Date(timeIntervalSince1970: 1_136_073_600), // 1 Jan 2006
              date < now.addingTimeInterval(86_400) else { return nil }
        return date
    }
}
