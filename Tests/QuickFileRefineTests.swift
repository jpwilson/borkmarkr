import XCTest
import SwiftData
@testable import borkmarkr

/// The snapshot fields and `Store.save`'s `tagsRemoved` merge. (The old
/// refine panel's tag test went with `QuickFileTags` in the cleanup step;
/// tags are pinned against `TagLedger` in TagLedgerTests.)
/// Done's drain and the share session's writes went with the share sheet's
/// move to the filing screen: "nothing closes by itself", Done, swipe and
/// the inbox writes are pinned in QuickFileShareTests.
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
