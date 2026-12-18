import Foundation

/// What a saved post says and shows, worked out from what is stored.
///
/// Pure Foundation, so it compiles into the share extension and can be
/// checked on macOS. The web's `docs/post-content.js` answers the same
/// questions the same way.
enum PostContent {

    // MARK: - Which face a card wears

    /// What fills a card's cover.
    enum Face: String, Sendable {
        /// The post's own picture.
        case picture
        /// The picture, with a play mark: the post plays.
        case video
        /// No picture, but the post's words: they are the cover.
        case words
        /// Neither: the topic's clay art.
        case bare
    }

    /// Fewer characters than this is a label, not words worth a cover.
    static let minimumWords = 20

    static func face(hasPicture: Bool, playable: Bool, words: String?) -> Face {
        if hasPicture { return playable ? .video : .picture }
        return words == nil ? .bare : .words
    }

    // MARK: - The words

    /// The post's own words, line breaks kept: the stored text, else the
    /// caption inside a title like `Name on X: "…"`. `nil` when there are
    /// fewer than `minimumWords` characters of them.
    static func words(text: String?, title: String) -> String? {
        if let text, case let body = cleaned(text), body.count >= minimumWords { return body }
        guard let caption = SavedContent.caption(in: title), SavedContent.excerpt(caption) != nil else { return nil }
        let words = cleaned(caption)
        return words.count >= minimumWords ? words : nil
    }

    /// Link stubs X appends (`https://t.co/…`, `pic.x.com/…`) out; lines
    /// trimmed; no more than one empty line in a row.
    static func cleaned(_ text: String) -> String {
        var out = text
            .replacingOccurrences(of: #"https?://t\.co/\S+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(https?://)?pic\.(twitter|x)\.com/\S+"#, with: "",
                                  options: [.regularExpression, .caseInsensitive])
        out = out.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The opening of the post in one line: its first sentence or sentences,
    /// at most `limit` characters, with link stubs and a closing run of
    /// hashtags left out. Cut at a word, with "…", when the first sentence
    /// alone is longer.
    static func lead(_ text: String?, limit: Int = 140) -> String? {
        guard let text else { return nil }
        let flat = cleaned(text)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .replacingOccurrences(of: #"(\s*#[\p{L}\p{N}_]+)+\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        guard !flat.isEmpty else { return nil }
        guard flat.count > limit else { return flat }

        var lead = ""
        for sentence in sentences(in: flat) {
            let next = lead.isEmpty ? sentence : lead + " " + sentence
            guard next.count <= limit else { break }
            lead = next
        }
        if !lead.isEmpty { return lead }

        let cut = String(flat.prefix(limit - 1))
        let atWord = cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? cut
        return atWord.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:–—-")) + "…"
    }

    private static func sentences(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"[^.!?…]+(?:[.!?…]+[)"'”’]*|$)"#) else { return [text] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            Range(match.range, in: text).map { text[$0].trimmingCharacters(in: .whitespaces) }
        }.filter { !$0.isEmpty }
    }

    /// True when the stored words are only the start of the post: X's
    /// embed ends a long post with "…".
    static func isTruncated(_ text: String?) -> Bool {
        guard let end = text?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        return end.hasSuffix("…") || end.hasSuffix("...")
    }

    /// True when a title says only who posted it and where: "Agent Notes on
    /// X", the words card's fallback, which the author row already shows.
    /// Case and surrounding spaces don't count; anything more is a title.
    static func isByline(_ title: String, author: String?, platform: String) -> Bool {
        guard let author = author?.trimmingCharacters(in: .whitespacesAndNewlines), !author.isEmpty else { return false }
        let shown = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return shown.caseInsensitiveCompare("\(author) on \(platform)") == .orderedSame
    }

    /// True when a stored title is one the app made from the post, not one
    /// anybody wrote: `Name on X: "the caption…"` (the page's own title for
    /// a post) or the bare byline `Name on X`. The title field doesn't offer
    /// it as the person's title. Instagram and Threads alike.
    static func isMadeFromPost(_ title: String) -> Bool {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        if SavedContent.caption(in: clean) != nil { return true }
        return clean.range(of: #"^.+?\s+(\(@[^)\s]+\)\s+)?on (X|Instagram|Threads)( \(formerly Twitter\))?:?$"#,
                           options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The post's words to store as its text when a title is replaced: a
    /// post saved with only `Name on X: "…"` keeps its words in that title,
    /// so a title the person types would otherwise lose them. `nil` when
    /// the text already holds them or the old title has none.
    static func wordsToKeep(replacingTitle old: String, with new: String, text: String?) -> String? {
        guard new != old, text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true else { return nil }
        return words(text: nil, title: old)
    }

    /// True when two texts open the same way, so showing both would say
    /// the same thing twice.
    static func sameOpening(_ a: String, _ b: String, length: Int = 60) -> Bool {
        func key(_ s: String) -> String {
            String(s.lowercased().filter { $0.isLetter || $0.isNumber }.prefix(length))
        }
        let left = key(a), right = key(b)
        guard !left.isEmpty, !right.isEmpty else { return false }
        return left.hasPrefix(right) || right.hasPrefix(left)
    }

    // MARK: - Who wrote it

    struct Author: Equatable, Sendable {
        var name: String?
        var handle: String?

        /// The letter a monogram disc wears.
        var monogram: String? {
            (name ?? handle)?.first(where: { $0.isLetter || $0.isNumber }).map { String($0).uppercased() }
        }
    }

    /// The name from a title shaped like `Name on X: …` or
    /// `Name (@handle) on X`, and the handle from the stored author.
    static func author(title: String, author: String?) -> Author {
        var result = Author()
        let stored = author?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let stored, stored.hasPrefix("@"), stored.count > 1 { result.handle = stored }

        let pattern = #"^\s*(.+?)\s+(?:\(@[^)\s]+\)\s+)?on (?:X|Instagram|Threads|TikTok)(?: \(formerly Twitter\))?(?::|$)"#
        if let range = title.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
            let head = String(title[range])
            if let name = head.replacingOccurrences(
                of: #"\s+(?:\(@[^)\s]+\)\s+)?on (?:X|Instagram|Threads|TikTok)(?: \(formerly Twitter\))?:?$"#,
                with: "", options: [.regularExpression, .caseInsensitive]
            ).trimmingCharacters(in: .whitespacesAndNewlines) as String?,
               !name.isEmpty, name.count <= 50, !name.contains("\n") {
                result.name = name
            }
        }
        if result.name == nil, let stored, !stored.isEmpty, !stored.hasPrefix("@") { result.name = stored }
        if result.name == nil, let handle = result.handle { result.name = String(handle.dropFirst()) }
        return result
    }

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

    /// X's poster frame for a video (`…/amplify_video_thumb/…`,
    /// `…/ext_tw_video_thumb/…`): the post plays.
    static func isVideoPoster(_ url: URL?) -> Bool {
        url?.path.lowercased().contains("video_thumb") ?? false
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
