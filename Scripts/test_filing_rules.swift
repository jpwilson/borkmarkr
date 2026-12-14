import Foundation

/// The filing screen's pure rules, outside Xcode: the wheel's list and turn,
/// the Subtopics and Tags rails, the tag field's three outcomes and honest
/// tags. The full suites are the XCTests (QuickFileWheelTests,
/// WheelListTests, FilingOrderTests, TagLedgerTests); this is the quick CI
/// check that the same files still compile and keep their main rules.
///
/// Compile (the file list is the workflow's):
/// `swiftc -parse-as-library -o /tmp/filing-rules-tests Core/Platform.swift Core/TagRecency.swift Core/Taxonomy.swift Core/Categorizer.swift Core/FilingSuggest.swift Core/FilingMemory.swift Core/TopicPickerQuery.swift Core/QuickFile/QuickFileRefine.swift Core/QuickFile/QuickFileCopy.swift Core/QuickFile/FilingOrder.swift Core/QuickFile/TagLedger.swift Core/QuickFile/QuickFileWheel.swift Core/QuickFile/QuickFileWheelList.swift Scripts/test_filing_rules.swift`

@main
enum FilingRulesTests {
    @MainActor
    static func main() {
        var failures = 0
        func expect(_ cond: Bool, _ message: String) {
            if cond { print("ok   \(message)") } else { failures += 1; print("FAIL \(message)") }
        }

        // The wheel: a quarter turn anticlockwise moves two on; it wraps.
        let entries = ["fitness", "health", "ai", "recipes"].map { WheelEntry(.topic($0), mark: .none) }
        let wheel = QuickFileWheel(entries: entries, mode: .refine)
        var settled: [WheelItem] = []
        wheel.onSettle = { settled.append($0) }
        wheel.turn(-2)
        expect(wheel.settle() && wheel.selection.item == .topic("ai"), "two detents anticlockwise select the third")
        expect(settled == [.topic("ai")], "settling writes once")
        expect(!wheel.settle(), "settling again on the same topic writes nothing")
        wheel.turn(-2)
        _ = wheel.settle()
        expect(wheel.selection.item == .topic("fitness"), "the list wraps")
        expect(QuickFileWheel(entries: [], mode: .refine).selection.item == .unfiled, "an empty list is Not filed yet")

        // Subtopics: likely ones first (✨ evidence, then used), then A–Z.
        let rail = FilingOrder.subtopicRail(all: ["Cardio", "Mobility", "Running", "Yoga"],
                                            evidence: ["mobility"], used: ["Yoga"])
        expect(rail.map(\.name) == ["Mobility", "Yoga", "Cardio", "Running"], "subtopic rail order: \(rail.map(\.name))")
        expect(rail.first?.fromPost == true && rail[1].fromPost == false, "only evidence is ✨")
        expect(FilingOrder.preselectedSubtopic(rail) == "Mobility", "a subtopic about the post is preselected")
        expect(FilingOrder.preselectedSubtopic(FilingOrder.subtopicRail(all: ["Yoga"], evidence: [], used: ["Yoga"])) == nil,
               "a used subtopic is not picked by itself")

        // Tags: on, ✨ suggested, recent, then the library A–Z, each once.
        let tags = FilingOrder.tagRail(on: ["hips"], suggested: ["desk"], recent: ["ankles"],
                                       library: ["zone 2", "hips", "abs"])
        expect(tags.map(\.tag) == ["hips", "desk", "ankles", "abs", "zone 2"], "tag rail order: \(tags.map(\.tag))")

        // The tag field's three outcomes.
        var ledger = TagLedger(existing: ["hips"], selected: "fitness")
        expect(ledger.enter("  #Desk ", library: []) == .added("desk"), "a new tag is added")
        expect(ledger.enter("hips", library: ["hips"]) == .alreadyOn("hips"), "a tag already on says so")
        expect(ledger.enter("abs", library: ["abs"]) == .switchedOn("abs"), "one of your tags is switched on")
        expect(ledger.on.sorted() == ["abs", "desk", "hips"], "nothing added twice: \(ledger.on)")

        // Honest tags: a guesser tag follows its topic until the person
        // touches it.
        var honest = TagLedger(existing: [], selected: "fitness")
        _ = honest.offer(byTopic: ["fitness": ["mobility"], "ai": ["prompting"]])
        expect(honest.isOn("mobility") && !honest.isOn("prompting"), "only the selected topic's guesser tags are on")
        _ = honest.selectionChanged(to: "ai")
        expect(!honest.isOn("mobility") && honest.isOn("prompting"), "they switch with the topic")
        honest.toggle("prompting")
        _ = honest.selectionChanged(to: "fitness")
        expect(!honest.isOn("prompting"), "a tag the person touched stays as they left it")

        print(failures == 0 ? "\nAll filing rules pass." : "\n\(failures) failure(s).")
        exit(failures == 0 ? 0 : 1)
    }
}
