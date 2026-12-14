import XCTest
import SwiftData
@testable import borkmarkr

/// Honest tags: an automatic tag is on only while it belongs to this post or
/// to the selected topic, and nothing the person touched is ever changed.
final class TagLedgerTests: XCTestCase {

    /// FLOWS.md A6: a GPT post whose title also says "cycling". The guesser
    /// has #cycling for Sports and #prompting for AI. With AI selected,
    /// #cycling must not be on; spinning to Sports switches it on and
    /// #prompting off; spinning back reverses it.
    func testCyclingOnAGPTPost() {
        let url = URL(string: "https://www.tiktok.com/@someone/video/1")!
        let title = "GPT prompting tips for your cycling commute"
        let byTopic = Categorizer.tagsByTopic(url: url, title: title)
        XCTAssertEqual(byTopic["sports"], ["cycling"])
        XCTAssertEqual(byTopic["ai"], ["prompting"])
        let suggestion = Categorizer.suggest(url: url, title: title)
        XCTAssertEqual(byTopic[suggestion.categoryID ?? ""], suggestion.tags, "suggest's tags are its winner's")

        var ledger = TagLedger(selected: "ai")
        ledger.offer(Categorizer.postHashtags(title: title), origin: .post)
        ledger.offer(byTopic: byTopic)
        XCTAssertEqual(ledger.on, ["prompting"])
        XCTAssertEqual(ledger.suggested, ["prompting"], "another topic's tags aren't offered")

        XCTAssertTrue(ledger.selectionChanged(to: "sports"))
        XCTAssertEqual(ledger.on, ["cycling"])
        XCTAssertEqual(ledger.removed, ["prompting"])
        ledger.selectionChanged(to: "ai")
        XCTAssertEqual(ledger.on, ["prompting"])
        ledger.selectionChanged(to: nil)
        XCTAssertEqual(ledger.on, [])
    }

    func testThePostsOwnHashtagsStayWhateverTheTopic() {
        let title = "5 GPT prompts I use on every ride #cycling #gravel"
        XCTAssertEqual(Categorizer.postHashtags(title: title, description: "more #Gravel #fyp"), ["cycling", "gravel"])
        var ledger = TagLedger(selected: "ai")
        ledger.offer(byTopic: ["sports": ["cycling"]])
        ledger.offer(["cycling", "gravel"], origin: .post)
        XCTAssertEqual(ledger.entry("cycling")?.origin, .post, "the post outranks the guesser")
        XCTAssertEqual(ledger.on, ["cycling", "gravel"])
        ledger.selectionChanged(to: "fitness")
        XCTAssertEqual(ledger.on, ["cycling", "gravel"])
        XCTAssertTrue(ledger.isAutomatic("gravel"))
    }

    func testATouchedTagIsNeverChangedAgain() {
        var ledger = TagLedger(selected: "sports")
        ledger.offer(byTopic: ["sports": ["cycling"], "ai": ["prompting"]])
        ledger.toggle("cycling")
        ledger.toggle("cycling")
        XCTAssertTrue(ledger.isOn("cycling"))
        XCTAssertFalse(ledger.isAutomatic("cycling"))
        ledger.selectionChanged(to: "ai")
        XCTAssertEqual(ledger.on, ["prompting", "cycling"], "the person's #cycling stays")
        ledger.toggle("prompting")
        ledger.selectionChanged(to: "sports")
        ledger.selectionChanged(to: "ai")
        XCTAssertFalse(ledger.isOn("prompting"), "switched off by the person stays off")
    }

    func testExistingAndTypedTagsAreNeverRemoved() {
        var ledger = TagLedger(existing: ["Mine", "cycling"], selected: "ai")
        ledger.offer(byTopic: ["sports": ["cycling", "f1"]])
        XCTAssertEqual(ledger.entry("cycling")?.origin, .existing)
        XCTAssertEqual(ledger.enter("zzone", library: []), .added("zzone"))
        ledger.selectionChanged(to: "fitness")
        ledger.selectionChanged(to: "sports")
        ledger.selectionChanged(to: "ai")
        XCTAssertEqual(ledger.on, ["mine", "cycling", "zzone"])
        XCTAssertEqual(ledger.yours, ["mine", "cycling", "zzone"])
        XCTAssertEqual(ledger.removed, ["f1"], "only tags that were on and went off")
    }

    func testTagsThatArriveAfterAChangeAreOfferedButLeftOff() {
        var ledger = TagLedger(selected: "health")
        ledger.offer(["sleep"], origin: .post)
        XCTAssertTrue(ledger.isOn("sleep"))
        ledger.noteChange()
        XCTAssertFalse(ledger.offer(["melatonin"], origin: .post))
        XCTAssertFalse(ledger.offer(byTopic: ["health": ["insomnia"]]))
        XCTAssertEqual(ledger.on, ["sleep"])
        XCTAssertEqual(ledger.suggested, ["sleep", "melatonin", "insomnia"])
        ledger.selectionChanged(to: "fitness")
        ledger.selectionChanged(to: "health")
        XCTAssertFalse(ledger.isOn("insomnia"), "a late tag is never switched on by the app")

        var editing = TagLedger(existing: ["old"], selected: "ai")
        editing.offer(["new"], origin: .post, switchOn: false)
        XCTAssertEqual(editing.on, ["old"])
    }

    func testTheTagFieldOnTheLedger() {
        var ledger = TagLedger(existing: ["hips"], selected: "fitness")
        ledger.offer(byTopic: ["fitness": ["daily"]])
        ledger.noteChange()
        ledger.offer(["desk"], origin: .post)
        XCTAssertEqual(ledger.enter("zzone", library: ["ankles"]), .added("zzone"))
        XCTAssertEqual(ledger.enter("Ankles", library: ["ankles"]), .switchedOn("ankles"))
        XCTAssertEqual(ledger.enter("#hips", library: []), .alreadyOn("hips"))
        XCTAssertEqual(ledger.enter("daily", library: []), .alreadyOn("daily"))
        XCTAssertEqual(ledger.enter("desk", library: []), .added("desk"), "a ✨ tag new to your library")
        XCTAssertEqual(ledger.enter("zzone", library: []), .alreadyOn("zzone"))
        XCTAssertEqual(ledger.enter("   ", library: []), .empty)
        XCTAssertEqual(ledger.on, ["hips", "daily", "desk", "zzone", "ankles"])
        XCTAssertEqual(ledger.on.filter { $0 == "zzone" }.count, 1, "nothing is added twice")
    }

    func testSiteNamesAreNeverOffered() {
        var ledger = TagLedger(selected: "ai")
        ledger.offer(["tiktok", "prompting"], origin: .post)
        XCTAssertEqual(ledger.on, ["prompting"])
    }

    // MARK: Store

    /// An automatic tag switched off with its topic comes off the save in
    /// the inbox drain, though the person never edited the tags.
    @MainActor func testTagsRemovedApplyEvenWhenTagsWereNotEdited() throws {
        let container = try ModelContainer(for: Bookmark.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let url = URL(string: "https://example.com/gpt-post")!
        let first = BookmarkDraft(url: url, title: "Post", author: nil, platform: nil, kind: nil,
                                  categoryID: "sports", subcategory: nil, tags: ["cycling", "prompting"])
        try Store.save(first, in: context)

        var share = BookmarkDraft(url: url, title: "Post", author: nil, platform: nil, kind: nil,
                                  categoryID: "ai", subcategory: nil, tags: ["prompting"])
        share.tagsRemoved = ["cycling"]
        let bork = try Store.save(share, in: context)
        XCTAssertEqual(bork.tags, ["prompting"])
        XCTAssertEqual(bork.tagsEdited, false)

        // Without a list, nothing comes off: the merge is as before.
        var plain = share
        plain.tagsRemoved = nil
        plain.tags = ["agents"]
        XCTAssertEqual(try Store.save(plain, in: context).tags, ["agents", "prompting"])

        // A new save never starts with a tag it was told to remove.
        var fresh = BookmarkDraft(url: URL(string: "https://example.com/other")!, title: "Other", author: nil,
                                  platform: nil, kind: nil, categoryID: "ai", subcategory: nil, tags: ["a", "b"])
        fresh.tagsRemoved = ["b"]
        XCTAssertEqual(try Store.save(fresh, in: context).tags, ["a"])
    }
}
