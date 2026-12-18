import XCTest
@testable import borkmarkr

/// The wheel's list: the guess or "Not filed yet", your recent topics newest
/// first, then every other topic A–Z.
final class WheelListTests: XCTestCase {

    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private static func memory(_ filings: [(String, String?, Double)]) -> FilingMemory {
        FilingMemory.build(from: filings.map {
            FilingHistoryItem(categoryID: $0.0, subcategory: $0.1, creator: nil, domain: nil,
                              at: now.addingTimeInterval(-$0.2 * 3600))
        }, now: now)
    }

    private static func ranking(_ id: String?, reasons: [FilingCandidate.Reason] = [.keyword]) -> FilingRanking {
        guard let id else {
            return FilingRanking(candidates: [candidate("fitness", [.habit])], preselect: nil, evidence: .none)
        }
        return FilingRanking(candidates: [candidate(id, reasons), candidate("money", [.habit])], preselect: 0, evidence: .strong)
    }

    private static func candidate(_ id: String, _ reasons: [FilingCandidate.Reason]) -> FilingCandidate {
        FilingCandidate(categoryID: id, subcategory: nil, score: 20, reasons: reasons, altSubs: [],
                        creator: nil, creatorPicks: 0, matched: "gpt")
    }

    func testRecentTopicsAreNewestFirstAndOnceEach() {
        let memory = Self.memory([("sports", "Cycling", 5), ("health", "Teeth", 1), ("sports", "F1", 2),
                                  ("money", nil, 30), ("art", nil, 3)])
        XCTAssertEqual(QuickFileWheelList.recentTopics(memory: memory), ["health", "sports", "art", "money"])
        XCTAssertEqual(QuickFileWheelList.recentTopics(memory: memory, limit: 2), ["health", "sports"])
        XCTAssertEqual(QuickFileWheelList.recentTopics(memory: .empty), [])
    }

    func testTheGuessLeadsThenRecentsThenEveryOtherTopicAToZ() {
        let memory = Self.memory([("sports", "Cycling", 5), ("ai", nil, 1), ("health", nil, 2)])
        let entries = QuickFileWheelList.make(ranking: Self.ranking("ai"), memory: memory, topics: Taxonomy.all)
        XCTAssertEqual(entries[0], WheelEntry(.topic("ai"), mark: .guess))
        XCTAssertEqual(entries[1...2].map(\.item), [.topic("health"), .topic("sports")], "the guess isn't repeated")
        XCTAssertEqual(entries.count, Taxonomy.all.count, "every topic, once")
        XCTAssertEqual(Set(entries.compactMap(\.item.topicID)).count, Taxonomy.all.count)

        let rest = entries.dropFirst(3).compactMap { Taxonomy.category(id: $0.item.topicID)?.name }
        XCTAssertEqual(rest, rest.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        XCTAssertTrue(entries.dropFirst().allSatisfy { $0.mark == .none })
    }

    func testNoGuessLeadsWithNotFiled() {
        let entries = QuickFileWheelList.make(ranking: Self.ranking(nil), memory: .empty, topics: Taxonomy.all)
        XCTAssertEqual(entries[0], WheelEntry(.unfiled))
        XCTAssertEqual(entries.count, Taxonomy.all.count + 1)
        XCTAssertEqual(QuickFileWheelList.lead(for: Self.ranking(nil)), .unfiled)
        XCTAssertNil(QuickFileWheelList.guess(in: Self.ranking(nil)))
    }

    func testAFilingOfYoursLeadsWithACheck() {
        XCTAssertEqual(QuickFileWheelList.lead(for: Self.ranking("art", reasons: [.yours])), .yours("art"))
        XCTAssertEqual(QuickFileWheelList.lead(for: Self.ranking("art", reasons: [.guess, .keyword])), .guess("art"))
        let entries = QuickFileWheelList.make(lead: .yours("art"), alsoGuess: "ai", recents: ["ai", "art", "money"],
                                              topics: Taxonomy.all)
        XCTAssertEqual(Array(entries.prefix(3)), [WheelEntry(.topic("art"), mark: .yours),
                                                  WheelEntry(.topic("ai"), mark: .guess),
                                                  WheelEntry(.topic("money"))])
    }

    func testRecentsAreCappedAtSixAfterTheLeadAndSkipDeletedTopics() {
        let recents = ["ai", "art", "books", "cars", "comedy", "diy", "gone", "health", "money"]
        let entries = QuickFileWheelList.make(lead: .guess("ai"), recents: recents, topics: Taxonomy.all)
        XCTAssertEqual(entries[1...6].compactMap(\.item.topicID), ["art", "books", "cars", "comedy", "diy", "health"])
        XCTAssertFalse(entries.contains { $0.item == .topic("gone") })
    }

    func testYourOwnTopicsJoinTheAToZ() {
        let mine = SnapshotTopic(id: "custom-zz", name: "Aardvarks", hue: 10).asTopic
        let entries = QuickFileWheelList.make(lead: .unfiled, recents: [], topics: Taxonomy.all + [mine])
        XCTAssertEqual(entries[1].item, .topic("custom-zz"))
    }

    // MARK: Status line

    func testTheStatusLine() {
        let input = FilingInput(url: URL(string: "https://www.tiktok.com/@a/video/1")!, title: "GPT tips")
        let guess = Self.candidate("ai", [.keyword, .habit])
        XCTAssertEqual(QuickFileCopy.status(topicID: nil, yours: false, guess: guess, input: input), .notFiled)
        XCTAssertEqual(QuickFileCopy.Status.notFiled.line, "Not filed yet. Spin to pick a topic.")
        XCTAssertEqual(QuickFileCopy.status(topicID: "ai", yours: true, guess: guess, input: input).line, "Filed by you")
        XCTAssertEqual(QuickFileCopy.status(topicID: "ai", yours: true, picked: true, guess: guess, input: input).line,
                       "Your pick")
        XCTAssertEqual(QuickFileCopy.status(topicID: nil, yours: true, picked: true, guess: guess, input: input), .notFiled)
        let status = QuickFileCopy.status(topicID: "ai", yours: false, guess: guess, input: input)
        XCTAssertEqual(status, .guess(reason: "the title mentions “gpt”"))
        XCTAssertEqual(status.line, "Our guess for this post")
        XCTAssertEqual(QuickFileCopy.status(topicID: "art", yours: false, guess: guess, input: input), .guess(reason: nil))

        var creator = Self.candidate("fitness", [.creator])
        creator.creator = "@kaylawalks"; creator.creatorPicks = 3
        XCTAssertEqual(QuickFileCopy.because(creator, input: input), "you filed @kaylawalks here 3 times")
        XCTAssertNil(QuickFileCopy.because(Self.candidate("fitness", [.habit]), input: input))
        XCTAssertEqual(QuickFileCopy.aiSuggests("health", "Sleep"), "AI suggests Health › Sleep")
    }
}
