import Foundation

/// Display-only cleanup; never invents content or replaces the stored title.
enum SavedContent {
    static func excerpt(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let value = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard value.count >= 6 else { return nil }
        let walls = ["log in to", "sign in to", "join instagram", "see instagram photos",
                     "create an account", "javascript is not available"]
        guard !walls.contains(where: { value.lowercased().hasPrefix($0) }) else { return nil }
        return String(value.prefix(4_000))
    }

    static func title(_ raw: String, body: String?, platform: String) -> String {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // `Name on X: "first\n\nsecond"`: the post's line breaks may sit
        // anywhere, including between the colon and the opening quote, so
        // the caption is everything after the marker, quotes and all
        // whitespace (newlines too) trimmed from both ends.
        if let marker = clean.range(of: #"\s+on (Instagram|X( \(formerly Twitter\))?|Threads):"#,
                                    options: [.regularExpression, .caseInsensitive]),
           let caption = excerpt(String(clean[marker.upperBound...])
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”")))) {
            return String(caption.prefix(180))
        }
        let generic = clean.isEmpty || clean.hasPrefix("http")
            || clean.range(of: #"\s+on (X|Instagram|Threads)( \(formerly Twitter\))?:?[\s"“”]*$"#,
                           options: [.regularExpression, .caseInsensitive]) != nil
            || ["status", "reel", "post", "instagram", "x"].contains(clean.lowercased())
        if generic, let body = excerpt(body) { return String(body.prefix(180)) }
        return clean.isEmpty ? "Saved post" : clean
    }

    static func breadcrumb(topic: String?, subtopic: String?) -> String {
        [topic, subtopic].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: " › ")
    }
}
