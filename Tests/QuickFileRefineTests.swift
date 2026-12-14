import XCTest
import SwiftData
@testable import borkmarkr

/// What the share sheet still uses until its own step: the tags the refine
/// panel toggles, Done's drain, the share session's writes, the snapshot
/// fields and `Store.save`'s `tagsRemoved` merge.
@MainActor
final class QuickFileRefineTests: XCTestCase {

    // The old dial's refine tests (a choice re-chosen, the subtopic chip
    // toggle, a late answer after a choice, a save you filed opening
    // chosen) went with the Add sheet's move to the filing screen. The same
    // rules are pinned against `QuickFileWheel` / `FilingState` in
    // FilingStateTests: testThePersonSpinningWritesUserAtOnce,
    // testSubtopicChipsSelectClearAndComeBackWithTheirTopic,
    // testALateAnswerAfterAChangeOnlyBecomesTheChip and
    // testEditOpensOnTheSavesOwnFilingThenTheGuess.

    // MARK: Tags

    func testTagsToggleAddAndSuggest() {
        let tags = QuickFileTags(chosen: ["run"], suggested: ["run", "TikTok"])
        var changes = 0
        tags.onChange = { changes += 1 }
        XCTAssertEqual(tags.suggested, ["run"], "site names never suggested")

        XCTAssertTrue(tags.suggest(["cardio", "instagram"]))
        XCTAssertEqual(tags.chosen, ["run", "cardio"])
        XCTAssertEqual(changes, 0, "a suggestion is not the person's")

        tags.toggle("run")
        XCTAssertEqual(tags.chosen, ["cardio"])
        XCTAssertEqual(tags.removed, ["run"])
        XCTAssertTrue(tags.edited)
        XCTAssertEqual(changes, 1)

        // Edited: suggestions are offered, never turned on.
        XCTAssertFalse(tags.suggest(["tempo"]))
        XCTAssertEqual(tags.suggested, ["run", "cardio", "tempo"])
        XCTAssertEqual(tags.chosen, ["cardio"])

        XCTAssertTrue(tags.add("  #Run "))
        XCTAssertEqual(tags.chosen, ["cardio", "run"])
        XCTAssertTrue(tags.removed.isEmpty)
        XCTAssertFalse(tags.add("##"))
        XCTAssertFalse(tags.add("RUN"))

        tags.draft = "Long  run"
        tags.commitDraft()
        XCTAssertEqual(tags.chosen.last, "long run")
        XCTAssertEqual(tags.draft, "")
        XCTAssertEqual(changes, 3)
    }

    // MARK: Done's drain

    func testTheDrainStartsOnceAndAnyTouchStopsItForGood() {
        let t0 = Date()
        var drain = QuickFileDrain()
        drain.touched()
        XCTAssertFalse(drain.stoppedForGood, "the touch that chooses doesn't count")
        drain.chose(at: t0, assistive: false)
        XCTAssertTrue(drain.isDraining)
        XCTAssertFalse(drain.isDue(at: t0.addingTimeInterval(5)))
        XCTAssertTrue(drain.isDue(at: t0.addingTimeInterval(6)))
        drain.chose(at: t0.addingTimeInterval(3), assistive: false)
        XCTAssertEqual(drain.startedAt, t0, "a later choice doesn't restart it")

        drain.touched()
        XCTAssertFalse(drain.isDraining)
        drain.chose(at: t0.addingTimeInterval(8), assistive: false)
        XCTAssertFalse(drain.isDraining, "stopped for good")

        var assisted = QuickFileDrain()
        assisted.chose(at: t0, assistive: true)
        XCTAssertFalse(assisted.isDraining)

        var yours = QuickFileDrain(alreadyChosen: true)
        yours.chose(at: t0, assistive: false)
        XCTAssertFalse(yours.isDraining)
    }

    // MARK: The share session

    func testShareWritesCarryTheChoiceAndTheTagsTurnedOff() {
        var writes: [BookmarkDraft] = []
        let saved = BookmarkDraft.handedOver(url: URL(string: "https://www.instagram.com/reel/DAbc123xyz/")!,
                                             caption: "she does this every morning")
        let share = QuickFileShareSession(saved: saved, snapshot: nil) { writes.append($0) }
        let start = writes.count

        share.model.file(share.model.candidate(topicID: "fitness", subcategory: nil))
        share.model.toggleSubtopic("Running")
        XCTAssertEqual(writes.count - start, 2)
        XCTAssertEqual(writes.last?.subcategory, "Running")
        XCTAssertEqual(writes.last?.filingSource, "user")
        XCTAssertNil(writes.last?.tagsEdited)

        share.tags.add("tempo")
        share.tags.toggle("tempo")
        XCTAssertEqual(writes.last?.tagsEdited, true)
        XCTAssertEqual(writes.last?.tagsRemoved, ["tempo"])
        XCTAssertFalse(writes.last?.tags.contains("tempo") ?? true)

        // A tag still in the field is kept as the sheet closes, then nothing more.
        share.tags.draft = "morning"
        let beforeClose = writes.count
        share.close()
        XCTAssertEqual(writes.count, beforeClose + 1)
        XCTAssertEqual(writes.last?.tags.contains("morning"), true)
        share.model.toggleSubtopic("Yoga")
        XCTAssertEqual(writes.count, beforeClose + 1)
    }

    // MARK: Snapshot and store

    func testASnapshotFromAnOlderAppStillReads() throws {
        let old = #"{"version":1,"memory":\#(String(data: try JSONEncoder().encode(FilingMemory.empty), encoding: .utf8)!),"customTopics":[],"customSubs":{}}"#
        let snapshot = try JSONDecoder().decode(FilingSnapshot.self, from: Data(old.utf8))
        XCTAssertNil(snapshot.subUse)
        XCTAssertNil(snapshot.recentTags)

        let fresh = FilingSnapshot(memory: .empty, customTopics: [], customSubs: [:],
                                   subUse: ["fitness": ["Running"]], recentTags: ["fitness\u{1F}": ["tempo"]])
        let back = try JSONDecoder().decode(FilingSnapshot.self, from: JSONEncoder().encode(fresh))
        XCTAssertEqual(back.subUse?["fitness"], ["Running"])
        XCTAssertEqual(back.recentTags?["fitness\u{1F}"], ["tempo"])
    }

    func testTagsTurnedOffOnTheShareSheetComeOffTheBork() throws {
        let container = try ModelContainer(for: Bookmark.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let url = URL(string: "https://example.com/post")!
        var first = BookmarkDraft(url: url, title: "Post", author: nil, platform: nil, kind: nil,
                                  categoryID: "fitness", subcategory: nil, tags: ["mine", "run"])
        first.tagsEdited = true
        try Store.save(first, in: context)

        var share = BookmarkDraft(url: url, title: "Post", author: nil, platform: nil, kind: nil,
                                  categoryID: "fitness", subcategory: nil, tags: ["tempo"])
        share.tagsEdited = true
        share.tagsRemoved = ["run"]
        let bork = try Store.save(share, in: context)
        XCTAssertEqual(bork.tags, ["mine", "tempo"])
        XCTAssertEqual(bork.tagsEdited, true)

        // Without the list, an edit still replaces them, as before.
        var app = share
        app.tagsRemoved = nil
        app.tags = ["only"]
        XCTAssertEqual(try Store.save(app, in: context).tags, ["only"])
    }
}
