import Foundation

/// Which fields a search is allowed to look in.
///
/// Search used to be a whole tab whose only haystack was `searchBlob` — every
/// field concatenated. That is the right default (you remember *a word*, not
/// which field it was in) and it stays the default. But it has one failure
/// mode that shows up constantly once a library is real: a query like "running"
/// matches the eleven borks whose *titles* mention running as loudly as it
/// matches the topic you actually filed things under. Scoping is the answer,
/// and it has to be additive — none selected is the old behaviour, exactly.
///
/// Deliberately an `OptionSet` rather than an enum: the scopes OR together, and
/// "Topics + Tags" is a real thing to ask for.
struct SearchScope: OptionSet, Hashable, Sendable {
    let rawValue: Int

    init(rawValue: Int) { self.rawValue = rawValue }

    /// The bork's topic name — "Fitness", not its id.
    static let topics = SearchScope(rawValue: 1 << 0)
    /// The bork's `subcategory` — "Mobility".
    static let subtopics = SearchScope(rawValue: 1 << 1)
    /// Any one of the bork's tags.
    static let tags = SearchScope(rawValue: 1 << 2)

    /// Chip order, left to right. Broadest first — a topic contains subtopics
    /// contains tags — so the row reads as a zoom, not as three unrelated
    /// switches.
    static let ordered: [SearchScope] = [.topics, .subtopics, .tags]

    var label: String {
        switch self {
        case .topics: "Topics"
        case .subtopics: "Subtopics"
        case .tags: "Tags"
        default: ""
        }
    }

    /// Singular, for the results header: "in the topic “running”".
    var singularPhrase: String {
        switch self {
        case .topics: "in the topic"
        case .subtopics: "in the subtopic"
        case .tags: "with the tag"
        default: "for"
        }
    }

    /// Plural, for a multi-scope header: "in topics, tags".
    var pluralNoun: String {
        switch self {
        case .topics: "topics"
        case .subtopics: "subtopics"
        case .tags: "tags"
        default: ""
        }
    }

    var selected: [SearchScope] { SearchScope.ordered.filter { contains($0) } }
}

/// Case- and diacritic-folding, in one place.
///
/// `Bookmark.searchBlob` is stored already folded this way. Anything compared
/// against it — or against a raw topic name, subtopic or tag — has to fold
/// identically or "Café" stops matching "cafe" in half the app.
enum SearchText {
    static func fold(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .folding(options: .diacriticInsensitive, locale: .current)
    }

    /// Query terms, folded. Whitespace-separated; empty terms dropped.
    static func terms(_ query: String) -> [String] {
        fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Words that join a search together and are not what is searched for:
    /// "recipes from december". Kept when there is nothing else.
    static let joining: Set<String> = ["in", "from", "on", "the", "a", "of", "for", "about", "with", "my", "saved"]
}

/// One thing a search asks for: a word, or a day, month or year.
///
/// "recipes december" is two of these, and a bookmark needs both. A date word
/// matches the day it was saved or the note's date, *or* the word itself, so
/// "march" still finds a protest march. The web does the same
/// (docs/index.html, `searchParts`), held to it by
/// Scripts/fixtures/search_cases.json.
struct SearchPart: Equatable, Sendable {
    var words: [String]
    var date: SearchDate?

    /// `query` as parts. `now` and `calendar` are for "yesterday" and tests.
    static func parse(_ query: String, now: Date = .now, calendar: Calendar = .current) -> [SearchPart] {
        let all = SearchText.terms(query).map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 }.filter { !$0.isEmpty }
        let wanted = all.filter { !SearchText.joining.contains($0) }
        let terms = wanted.isEmpty ? all : wanted
        var parts: [SearchPart] = []
        var index = 0
        while index < terms.count {
            let (date, used) = SearchDate.read(terms[index...], now: now, calendar: calendar)
            parts.append(SearchPart(words: Array(terms[index..<index + max(1, used)]), date: date))
            index += max(1, used)
        }
        return parts
    }
}

/// When: a month, a day of a month, a year, or a run of days.
struct SearchDate: Equatable, Sendable {
    var month: Int?
    var day: Int?
    var year: Int?
    /// Days before today, for "yesterday" and "last week".
    var daysAgo: ClosedRange<Int>?

    static let months = ["january", "february", "march", "april", "may", "june", "july",
                         "august", "september", "october", "november", "december"]

    /// A date at the start of `terms`, and how many terms it took.
    /// "12 december 2026", "december 12", "dec 2026", "december", "2026",
    /// "today", "last month". A short month needs a number beside it, or
    /// "mar" would mean March to someone typing "marketing".
    static func read(_ terms: ArraySlice<String>, now: Date, calendar: Calendar) -> (SearchDate?, Int) {
        let t = Array(terms.prefix(3))
        guard let first = t.first else { return (nil, 0) }
        let second = t.count > 1 ? t[1] : nil
        let third = t.count > 2 ? t[2] : nil

        if first == "today" { return (SearchDate(daysAgo: 0...0), 1) }
        if first == "yesterday" { return (SearchDate(daysAgo: 1...1), 1) }
        if let second, first == "this" || first == "last" {
            let last = first == "last"
            let year = calendar.component(.year, from: now), month = calendar.component(.month, from: now)
            switch second {
            case "week": return (SearchDate(daysAgo: last ? 1...13 : 0...6), 2)
            case "month":
                guard last else { return (SearchDate(month: month, year: year), 2) }
                return (SearchDate(month: month == 1 ? 12 : month - 1, year: month == 1 ? year - 1 : year), 2)
            case "year": return (SearchDate(year: last ? year - 1 : year), 2)
            default: break
            }
        }
        // "12 december [2026]"
        if let day = day(first), let second, let month = month(second, short: true) {
            if let third, let year = year(third) { return (SearchDate(month: month, day: day, year: year), 3) }
            return (SearchDate(month: month, day: day), 2)
        }
        // "december [12] [2026]"
        if let second, let month = month(first, short: true) {
            if let year = year(second) { return (SearchDate(month: month, year: year), 2) }
            if let day = day(second) {
                if let third, let year = year(third) { return (SearchDate(month: month, day: day, year: year), 3) }
                return (SearchDate(month: month, day: day), 2)
            }
        }
        if let month = month(first, short: false) { return (SearchDate(month: month), 1) }
        if let year = year(first) { return (SearchDate(year: year), 1) }
        return (nil, 0)
    }

    func matches(_ date: Date, now: Date, calendar: Calendar) -> Bool {
        if let daysAgo {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                               to: calendar.startOfDay(for: now)).day ?? -1
            return daysAgo.contains(days)
        }
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return (month == nil || month == parts.month) && (day == nil || day == parts.day)
            && (year == nil || year == parts.year)
    }

    private static func month(_ word: String, short: Bool) -> Int? {
        if let index = months.firstIndex(of: word) { return index + 1 }
        guard short, word.count == 3 || word == "sept" else { return nil }
        return months.firstIndex { $0.hasPrefix(word) }.map { $0 + 1 }
    }

    private static func day(_ word: String) -> Int? {
        var digits = word
        for ending in ["st", "nd", "rd", "th"] where digits.hasSuffix(ending) { digits.removeLast(2); break }
        guard digits.count <= 2, digits.allSatisfy({ ("0"..."9").contains($0) }),
              let day = Int(digits), (1...31).contains(day) else { return nil }
        return day
    }

    private static func year(_ word: String) -> Int? {
        guard word.count == 4, word.hasPrefix("20"), word.allSatisfy({ ("0"..."9").contains($0) }) else { return nil }
        return Int(word)
    }
}

/// The searchable surface of one bork, as plain values.
///
/// A value struct rather than a method on `Bookmark` so the matching rules are
/// pure Foundation: they compile and run under `swiftc` on macOS with no
/// SwiftData, no simulator and no test host (`Scripts/test_search.swift`).
/// Search is the feature people judge the app on; it should be the part with
/// tests that run in two seconds.
struct SearchSubject: Hashable, Sendable {
    /// Already lowercased and diacritic-folded — `Bookmark.searchBlob`.
    var blob: String
    var topicName: String?
    var subtopic: String?
    var tags: [String]
    /// Raw, for ranking only: `blob` already holds both.
    var title = ""
    var note = ""
    /// The day it was saved and the note's date: what "december" looks at.
    var dates: [Date] = []

    init(blob: String, topicName: String? = nil, subtopic: String? = nil, tags: [String] = [],
         title: String = "", note: String = "", dates: [Date] = []) {
        self.title = title
        self.note = note
        self.dates = dates
        self.blob = blob
        self.topicName = topicName
        self.subtopic = subtopic
        self.tags = tags
    }

    /// Does this bork match?
    ///
    /// - No scopes: every term must occur somewhere in the searchable content,
    ///   independent of word order. This is the same contract as the web.
    /// - One or more scopes: **every** term in the query has to land somewhere
    ///   in the selected fields, and the scopes OR together per term. So
    ///   "hip mobility" with Subtopics+Tags matches a bork tagged `hips` and
    ///   filed under `Mobility`, and a two-word query can't be satisfied by one
    ///   word matching twice.
    /// - An empty query matches everything; callers gate on the query being
    ///   non-empty before showing results at all.
    /// - A date ("december", "last week") matches the day it was saved or the
    ///   note's date, with or without scopes: "recipes december" under Topics
    ///   is the Recipes topic, in December.
    func matches(query: String, scopes: SearchScope) -> Bool {
        matches(parts: SearchPart.parse(query), scopes: scopes)
    }

    /// The same, for a query already read: a whole library is matched against
    /// one query, so it is parsed once.
    func matches(parts: [SearchPart], scopes: SearchScope, now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard !parts.isEmpty else { return true }
        let fields = scopes.isEmpty ? [blob] : haystacks(for: scopes)
        return parts.allSatisfy { part in
            part.words.allSatisfy { word in fields.contains { $0.contains(word) } }
                || (part.date.map { when in dates.contains { when.matches($0, now: now, calendar: calendar) } } ?? false)
        }
    }

    /// How well it matches, for the order of the results: the best place each
    /// part was found. A topic, subtopic or tag of exactly that name first,
    /// then a word of the title, then part of any of those, then the note.
    /// Only the link or the post's own text comes last.
    func score(parts: [SearchPart]) -> Int {
        let names = haystacks(for: [.topics, .subtopics, .tags])
        let title = SearchText.fold(title), note = SearchText.fold(note)
        let titleWords = title.split { !$0.isLetter && !$0.isNumber }
        return parts.reduce(0) { total, part in
            total + (part.words.map { word in
                if names.contains(word) { return 40 }
                if titleWords.contains(where: { $0.hasPrefix(word) }) { return 30 }
                if names.contains(where: { $0.contains(word) }) { return 20 }
                if title.contains(word) { return 15 }
                if note.contains(word) { return 10 }
                return 0
            }.max() ?? 0)
        }
    }

    private func haystacks(for scopes: SearchScope) -> [String] {
        var fields: [String] = []
        if scopes.contains(.topics), let topicName { fields.append(SearchText.fold(topicName)) }
        if scopes.contains(.subtopics), let subtopic { fields.append(SearchText.fold(subtopic)) }
        if scopes.contains(.tags) { fields.append(contentsOf: tags.map(SearchText.fold)) }
        return fields.filter { !$0.isEmpty }
    }
}

/// Wording for the search results, kept next to the matching rules so the
/// header can never describe a scope the matcher isn't applying.
enum SearchCopy {

    /// "12 borks for “running”" · "12 borks with the tag “running”" ·
    /// "12 borks for “running” in topics, tags".
    static func resultsHeadline(count: Int, query: String, scopes: SearchScope) -> String {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let borks = Copy.countedBorks(count)
        let selected = scopes.selected

        switch selected.count {
        case 0:
            return "\(borks) for “\(term)”"
        case 1:
            return "\(borks) \(selected[0].singularPhrase) “\(term)”"
        default:
            let nouns = selected.map(\.pluralNoun).joined(separator: ", ")
            return "\(borks) for “\(term)” in \(nouns)"
        }
    }

    /// The empty state's second line. With scopes on, the most likely fix is
    /// that the word simply isn't a tag — say so instead of "try again".
    static func emptyDetail(scopes: SearchScope) -> String {
        guard !scopes.isEmpty else { return "Try fewer words, or a month like “december”." }
        let nouns = scopes.selected.map(\.pluralNoun).joined(separator: " or ")
        return "Nothing matches in \(nouns). Clear the scopes to search everything."
    }

    static let clearScopes = "Search everything"

    static let tipsTitle = "Search by anything you remember"
    static let tips = "A topic, a tag, a word from the title or your note, who posted it, or when you saved it. Mix them: every word has to fit."

    /// Searches to tap before anything is typed, from the person's own
    /// library: their biggest topic with the month of their newest save in
    /// it, that topic alone, a tag they use, and "last week".
    static func examples(topic: String?, month: Int?, tag: String?) -> [String] {
        var out: [String] = []
        if let topic {
            let name = topic.lowercased()
            if let month, (1...12).contains(month) { out.append("\(name) \(SearchDate.months[month - 1])") }
            out.append(name)
        }
        if let tag, !out.contains(tag) { out.append(tag) }
        return out + ["last week"]
    }
}
