import XCTest
@testable import borkmarkr

/// The Subtopics and Tags rails: likely first then A–Z, a frozen order, the
/// search, the tag field's outcomes, and which subtopics are about the post.
final class FilingOrderTests: XCTestCase {

    // MARK: Subtopics

    func testLikelySubtopicsLeadThenEveryOtherAToZ() {
        let all = ["Running", "Strength", "Mobility", "Stretching", "Yoga", "Cardio"]
        let rail = FilingOrder.subtopicRail(all: all, evidence: ["mobility", "Unknown"], used: ["Yoga", "Mobility", "Running", "Cardio"])
        XCTAssertEqual(rail.map(\.name), ["Mobility", "Yoga", "Running", "Cardio", "Strength", "Stretching"])
        XCTAssertEqual(rail.map(\.likely), [true, true, true, false, false, false])
        XCTAssertEqual(rail.map(\.fromPost), [true, false, false, false, false, false])
        XCTAssertEqual(FilingOrder.preselectedSubtopic(rail), "Mobility")

        let habitOnly = FilingOrder.subtopicRail(all: all, evidence: [], used: ["Yoga"])
        XCTAssertNil(FilingOrder.preselectedSubtopic(habitOnly), "a subtopic you use is never picked by itself")
        XCTAssertEqual(habitOnly.map(\.name), ["Yoga", "Cardio", "Mobility", "Running", "Strength", "Stretching"])
    }

    func testPostSubtopicsAreAboutThePostNotYourHabits() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let url = URL(string: "https://www.tiktok.com/@kaylawalks/video/1")!
        let creator = FilingKeys.creator(author: nil, url: url)
        let memory = FilingMemory.build(from: [
            FilingHistoryItem(categoryID: "fitness", subcategory: "Yoga", creator: creator, domain: nil, at: now - 3600),
            FilingHistoryItem(categoryID: "health", subcategory: "Teeth", creator: nil, domain: nil, at: now - 60),
        ], now: now)
        XCTAssertFalse(memory.aboutThePost.creators.isEmpty)
        XCTAssertTrue(memory.aboutThePost.habits.isEmpty)
        XCTAssertTrue(memory.aboutThePost.domains.isEmpty)

        let input = FilingInput(url: url, title: "5 minute hip mobility flow")
        let subs = FilingOrder.postSubtopics(input: input, memory: memory, now: now)
        XCTAssertEqual(subs["fitness"]?.first, "Mobility")
        XCTAssertTrue(subs["fitness"]?.contains("Yoga") ?? false, "this creator's history counts")
        XCTAssertNil(subs["health"], "a habit is not about this post")

        let ai = Categorizer.Suggestion(categoryID: "health", subcategory: "Sleep", tags: [], score: 20)
        XCTAssertEqual(FilingOrder.postSubtopics(input: input, memory: .empty, ai: ai, now: now)["health"], ["Sleep"])
    }

    // MARK: Tags

    func testTheTagRailOrder() {
        let rail = FilingOrder.tagRail(on: ["hips", "Desk"], suggested: ["daily", "hips", "tiktok"],
                                       recent: ["ankles", "daily"], library: ["zebra", "apple", "hips", "Ankles"])
        XCTAssertEqual(rail.map(\.tag), ["hips", "desk", "daily", "ankles", "apple", "zebra"])
        XCTAssertEqual(rail.map(\.isOn), [true, true, false, false, false, false])
        XCTAssertEqual(rail.map(\.sparkle), [true, false, true, false, false, false])
        XCTAssertEqual(rail.map(\.group), [.on, .on, .suggested, .recent, .library, .library])
    }

    func testTheTagGroupsAreAToZ() {
        let groups = FilingOrder.tagGroups(["zone 2", "10k", "éclair", "egg", "hips", "日本"])
        XCTAssertEqual(groups.map(\.letter), ["#", "E", "H", "Z"])
        XCTAssertEqual(Set(groups[0].tags), ["10k", "日本"])
        XCTAssertEqual(Set(groups[1].tags), ["éclair", "egg"])
    }

    func testTheTagFieldsThreeOutcomesAndTheirWords() {
        let on: Set<String> = ["zzone"]
        let yours: Set<String> = ["hips"]
        func entry(_ raw: String) -> TagEntryOutcome {
            FilingOrder.tagEntry(raw: raw, isOn: on.contains, yours: yours.contains)
        }
        XCTAssertEqual(entry("#New Tag"), .added("new tag"))
        XCTAssertEqual(entry("#New Tag").message, "Added #new tag")
        XCTAssertEqual(entry(" Hips "), .switchedOn("hips"))
        XCTAssertEqual(entry("hips").message, "#hips is one of your tags. Switched on.")
        XCTAssertEqual(entry("ZZONE"), .alreadyOn("zzone"))
        XCTAssertEqual(entry("zzone").message, "#zzone is already on this save.")
        XCTAssertEqual(entry("  # "), .empty)
        XCTAssertNil(TagEntryOutcome.empty.message)
    }

    func testTheTagLibraryKeepsTheMostUsedAToZ() {
        let lists = [["Run", "tempo"], ["run", "hills"], ["run", "tempo", " "], ["zz"]]
        XCTAssertEqual(FilingOrder.tagLibrary(lists), ["hills", "run", "tempo", "zz"])
        XCTAssertEqual(FilingOrder.tagLibrary(lists, cap: 2), ["run", "tempo"])
    }

    // MARK: Search and frozen order

    func testSearchPutsPrefixMatchesFirstIgnoringCaseAndAccents() {
        let subs = ["Stretching", "Strength", "Cardio", "Home workouts", "Café culture", "Instruments"]
        XCTAssertEqual(FilingOrder.filter(subs, query: "str"), ["Stretching", "Strength", "Instruments"])
        XCTAssertEqual(FilingOrder.filter(subs, query: "CAFE"), ["Café culture"])
        XCTAssertEqual(FilingOrder.filter(["hips", "chips"], query: "#hip"), ["hips", "chips"])
        XCTAssertEqual(FilingOrder.filter(subs, query: "  "), subs)
        XCTAssertEqual(FilingOrder.filter(subs, query: "zzsub"), [])
    }

    func testARailKeepsItsOrderWhileTheScreenIsUp() {
        var order = RailOrder()
        XCTAssertEqual(order.order(["a", "b", "c"], for: "fitness"), ["a", "b", "c"])
        // "c" is now preferred first and "d" arrives: nothing already shown moves.
        XCTAssertEqual(order.order(["c", "d", "a", "b"], for: "fitness"), ["a", "b", "c", "d"])
        XCTAssertEqual(order.order(["x", "y"], for: "ai"), ["x", "y"])
        XCTAssertEqual(order.order(["b", "a", "d"], for: "fitness"), ["a", "b", "d"], "back to a topic as it was left")
        order.insertFirst("new", for: "fitness")
        XCTAssertEqual(order.order(["b", "a", "d", "new"], for: "fitness"), ["new", "a", "b", "d"])

        let chips = FilingOrder.tagRail(on: ["d"], suggested: ["a"], recent: [], library: ["b", "new"])
        XCTAssertEqual(order.arrange(chips, for: "fitness", id: \.tag).map(\.tag), ["new", "a", "b", "d"])
    }

    // MARK: Snapshot

    func testAnOldSnapshotFileWithoutAllTagsStillDecodes() throws {
        let memory = String(data: try JSONEncoder().encode(FilingMemory.empty), encoding: .utf8)!
        let old = #"{"version":1,"memory":\#(memory),"customTopics":[],"customSubs":{},"subUse":{},"recentTags":{}}"#
        let snapshot = try JSONDecoder().decode(FilingSnapshot.self, from: Data(old.utf8))
        XCTAssertNil(snapshot.allTags)
        XCTAssertEqual(snapshot.version, 1)

        let fresh = FilingSnapshot(memory: .empty, customTopics: [], customSubs: [:], allTags: ["hips", "run"])
        let back = try JSONDecoder().decode(FilingSnapshot.self, from: JSONEncoder().encode(fresh))
        XCTAssertEqual(back.allTags, ["hips", "run"])
        XCTAssertEqual(FilingSnapshot.Limit.allTags, 1_500)
    }
}
