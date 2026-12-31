import Foundation

/// Compile:
/// `swiftc -parse-as-library -o /tmp/search-tests Core/Copy.swift Core/SearchScope.swift Scripts/test_search.swift`

@main
enum SearchScopeTests {
    static func main() {
        var failures = 0
        func expect(_ cond: Bool, _ message: String) {
            if cond { print("ok   \(message)") }
            else { failures += 1; print("FAIL \(message)") }
        }

        /// Builds a subject the way `Bookmark` does: the blob is every field
        /// concatenated, lowercased and diacritic-folded.
        func bork(
            title: String,
            topic: String? = nil,
            subtopic: String? = nil,
            tags: [String] = [],
            note: String = "",
            platform: String = "Instagram"
        ) -> SearchSubject {
            let blob = ([title, note, subtopic ?? "", topic ?? "", platform] + tags)
                .joined(separator: " ")
                .lowercased()
                .folding(options: .diacriticInsensitive, locale: .current)
            return SearchSubject(blob: blob, topicName: topic, subtopic: subtopic, tags: tags)
        }

        let hamstrings = bork(
            title: "4 stretches for tight hamstrings after long runs",
            topic: "Fitness", subtopic: "Stretching", tags: ["hamstrings", "running"]
        )
        let orzo = bork(
            title: "One-pan lemon orzo that reheats properly",
            topic: "Recipes", subtopic: "One-pan", tags: ["orzo", "weeknight"], platform: "Web"
        )
        let runningShoes = bork(
            title: "Why your running shoes are wrong",
            topic: "Fitness", subtopic: "Gear", tags: ["shoes"]
        )
        let coldCase = bork(
            title: "Unsolved: the detective who never closed the case",
            topic: "True crime", subtopic: "Cold cases", tags: ["unsolved"], platform: "YouTube"
        )
        let cafe = bork(
            title: "The café that roasts its own",
            topic: "Food", subtopic: "Coffee", tags: ["café", "roasting"], platform: "Web"
        )

        // MARK: Unscoped terms may match across fields, in any order.

        expect(hamstrings.matches(query: "hamstrings", scopes: []), "unscoped finds a word in the title")
        expect(hamstrings.matches(query: "Stretching", scopes: []), "unscoped finds the subtopic")
        expect(hamstrings.matches(query: "FITNESS", scopes: []), "unscoped is case-insensitive")
        expect(!orzo.matches(query: "hamstrings", scopes: []), "unscoped does not match everything")
        expect(runningShoes.matches(query: "running", scopes: []), "unscoped matches a title-only hit")

        // The whole trimmed query is one substring, as it always was — this is
        // what makes "long runs" find the hamstring clip.
        expect(hamstrings.matches(query: " long runs ", scopes: []), "unscoped trims and matches a phrase")
        expect(hamstrings.matches(query: "runs long", scopes: []), "unscoped matches terms in any order")
        let crossField = bork(title: "Hip strength", tags: ["mobility"])
        expect(crossField.matches(query: "hip mobility", scopes: []), "title plus tag matches")
        expect(crossField.matches(query: "MOBILITY  hip", scopes: []), "case, spacing and order agree")
        expect(!crossField.matches(query: "hip mobility", scopes: .tags), "tag scope excludes title-only words")
        expect(!crossField.matches(query: "hip unknown", scopes: []), "every term is required")

        // MARK: Scopes narrow, they never widen.

        expect(
            hamstrings.matches(query: "running", scopes: .tags),
            "Tags scope matches a tag"
        )
        expect(
            !runningShoes.matches(query: "running", scopes: .tags),
            "Tags scope ignores a title-only hit"
        )
        expect(
            hamstrings.matches(query: "stretch", scopes: .subtopics),
            "Subtopics scope matches a prefix of the subtopic"
        )
        expect(
            !hamstrings.matches(query: "stretch", scopes: .tags),
            "Subtopics text does not satisfy the Tags scope"
        )
        expect(
            hamstrings.matches(query: "fit", scopes: .topics),
            "Topics scope matches the topic name"
        )
        expect(
            !hamstrings.matches(query: "instagram", scopes: .topics),
            "Topics scope does not see the platform"
        )
        expect(
            !coldCase.matches(query: "detective", scopes: [.topics, .subtopics, .tags]),
            "a title word matches nothing when every scope is on"
        )

        // MARK: Scopes OR together; terms AND.

        expect(
            hamstrings.matches(query: "running", scopes: [.topics, .tags]),
            "Topics OR Tags: the tag alone is enough"
        )
        expect(
            hamstrings.matches(query: "fitness", scopes: [.topics, .tags]),
            "Topics OR Tags: the topic alone is enough"
        )
        expect(
            hamstrings.matches(query: "fitness running", scopes: [.topics, .tags]),
            "two terms may land in two different selected scopes"
        )
        expect(
            !hamstrings.matches(query: "fitness orzo", scopes: [.topics, .tags]),
            "every term has to land somewhere — one miss fails the bookmark"
        )
        expect(
            hamstrings.matches(query: "  running   hamstrings  ", scopes: .tags),
            "extra whitespace between terms is ignored"
        )

        // MARK: Folding matches `searchBlob`'s own folding.

        expect(cafe.matches(query: "cafe", scopes: .tags), "an unaccented query matches an accented tag")
        expect(cafe.matches(query: "café", scopes: .tags), "an accented query matches too")
        expect(cafe.matches(query: "COFFEE", scopes: .subtopics), "scoped matching is case-insensitive")

        // MARK: Degenerate input.

        expect(orzo.matches(query: "", scopes: []), "an empty query constrains nothing")
        expect(orzo.matches(query: "   ", scopes: [.tags]), "whitespace is an empty query, scoped or not")
        let untagged = bork(title: "Loose note", topic: nil, subtopic: nil, tags: [])
        expect(
            !untagged.matches(query: "loose", scopes: .tags),
            "a bookmark with no tags can never match the Tags scope"
        )
        expect(
            untagged.matches(query: "loose", scopes: []),
            "…but it is still found unscoped"
        )

        // MARK: Headline wording.

        expect(
            SearchCopy.resultsHeadline(count: 12, query: "running", scopes: []) == "12 bookmarks for “running”",
            "unscoped header"
        )
        expect(
            SearchCopy.resultsHeadline(count: 12, query: "running", scopes: .tags)
                == "12 bookmarks with the tag “running”",
            "tag header"
        )
        expect(
            SearchCopy.resultsHeadline(count: 1, query: "running", scopes: .subtopics)
                == "1 bookmark in the subtopic “running”",
            "subtopic header, singular"
        )
        expect(
            SearchCopy.resultsHeadline(count: 3, query: "running", scopes: .topics)
                == "3 bookmarks in the topic “running”",
            "topic header"
        )
        expect(
            SearchCopy.resultsHeadline(count: 3, query: "running", scopes: [.topics, .subtopics])
                == "3 bookmarks for “running” in topics, subtopics",
            "plural scopes are listed in chip order"
        )
        expect(
            SearchCopy.resultsHeadline(count: 0, query: "  running  ", scopes: [])
                == "0 bookmarks for “running”",
            "the header shows the trimmed query"
        )
        expect(
            SearchScope.ordered.map(\.label) == ["Topics", "Subtopics", "Tags"],
            "chips read broadest to narrowest"
        )

        // MARK: The shared cases (dates, combinations, order). The web answers
        // the same: Scripts/test_search_parity.mjs.

        struct Fixture: Decodable {
            struct Item: Decodable {
                let id, title, topic: String; let subtopic: String?; let tags: [String]; let note: String; let saved: Date
            }
            struct Case: Decodable { let query: String; let scopes: [String]?; let expect: [String] }
            let now: Date; let items: [Item]; let cases: [Case]
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let fixture = try! decoder.decode(Fixture.self, from: Data(contentsOf: URL(fileURLWithPath: "Scripts/fixtures/search_cases.json")))
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let named: [String: SearchScope] = ["topics": .topics, "subtopics": .subtopics, "tags": .tags]
        for test in fixture.cases {
            let parts = SearchPart.parse(test.query, now: fixture.now, calendar: utc)
            let scopes = (test.scopes ?? []).reduce(into: SearchScope()) { $0.insert(named[$1]!) }
            let found = fixture.items.sorted { $0.saved > $1.saved }
                .map { item in
                    (id: item.id, subject: SearchSubject(
                        blob: SearchText.fold(([item.title, item.note, item.topic, item.subtopic ?? ""] + item.tags).joined(separator: " ")),
                        topicName: item.topic, subtopic: item.subtopic, tags: item.tags,
                        title: item.title, note: item.note, dates: [item.saved]))
                }
                .filter { $0.subject.matches(parts: parts, scopes: scopes, now: fixture.now, calendar: utc) }
                .map { (id: $0.id, score: $0.subject.score(parts: parts)) }
                .sorted { $0.score > $1.score }.map(\.id)
            expect(found == test.expect, "“\(test.query)” finds \(test.expect)" + (found == test.expect ? "" : ", got \(found)"))
        }

        if failures > 0 { print("\n\(failures) failed"); exit(1) }
        print("\nall passed")
    }
}
