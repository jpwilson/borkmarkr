import XCTest
import SwiftData
@testable import borkmarkr

/// The filing screen's state (`FilingState`) and its two writers: what is
/// written when, who it is recorded as filed by, the subtopic and tag rules,
/// late answers, and Undo.
@MainActor
final class FilingStateTests: XCTestCase {

    // MARK: Fixtures

    final class FakeWriter: FilingWriter {
        var writes: [FilingValues] = []
        var restored: (values: FilingValues, removeSave: Bool)?
        var last: FilingValues? { writes.last }
        func write(_ values: FilingValues) -> Bool { writes.append(values); return true }
        func restore(_ baseline: FilingValues, removeSave: Bool) { restored = (baseline, removeSave) }
    }

    private let now = Date()
    private let gptURL = URL(string: "https://www.tiktok.com/@someone/video/1")!
    private let gptTitle = "GPT prompting tips for your cycling commute"
    private let blandURL = URL(string: "https://example.com/p/123")!
    private let blandTitle = "Hello there"

    private func catalog(used: [String: [String]] = [:]) -> QuickFileRefineSource {
        QuickFileRefineSource(subs: { Taxonomy.category(id: $0)?.subs ?? [] },
                              used: { used[$0] ?? [] },
                              recentTags: { _, _ in [] })
    }

    private func input(_ url: URL, _ title: String) -> FilingInput {
        FilingInput(url: url, title: title, text: nil, description: nil, author: nil, ocrText: nil)
    }

    /// What tap 1 writes today: the Categorizer's guess and tags, automatic.
    private func tapOne(_ url: URL, _ title: String) -> FilingValues {
        let offline = Categorizer.suggest(url: url, title: title)
        return FilingValues(topicID: offline.categoryID, subtopic: offline.subcategory, source: "automatic",
                            tags: offline.tags, tagsEdited: false, title: title, titleEdited: false)
    }

    private func adding(
        _ url: URL, _ title: String, memory: FilingMemory = .empty, ai: Categorizer.Suggestion? = nil,
        used: [String: [String]] = [:], library: [String] = [], writer: FilingWriter,
        record: FilingValues? = nil, createdHere: Bool = true, pause: Duration = .seconds(60)
    ) -> FilingState {
        let input = input(url, title)
        let ranking = FilingSuggest.rank(input, memory: memory, ai: ai, now: now)
        return FilingState.adding(
            record: record ?? tapOne(url, title), createdHere: createdHere, input: input, ranking: ranking,
            memory: memory, ai: ai, order: Taxonomy.all.map(\.id), topics: Taxonomy.all,
            catalog: catalog(used: used), library: library, writer: writer, now: now, textPause: pause)
    }

    private func editing(_ record: FilingValues, url: URL, writer: FilingWriter,
                         pause: Duration = .seconds(60)) -> FilingState {
        let input = input(url, record.title)
        return FilingState.editing(
            record: record, input: input, ranking: FilingSuggest.rank(input, memory: .empty, now: now),
            memory: .empty, order: Taxonomy.all.map(\.id), topics: Taxonomy.all, catalog: catalog(),
            library: [], writer: writer, now: now, textPause: pause)
    }

    private func aiAnswer(_ topic: String, _ sub: String?, tags: [String]) -> Categorizer.Suggestion {
        Categorizer.Suggestion(categoryID: topic, subcategory: sub, tags: tags, score: 30)
    }

    private func container() throws -> ModelContext {
        let container = try ModelContainer(
            for: Bookmark.self, Mission.self, CustomSubtopic.self, CustomTopic.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return ModelContext(container)
    }

    /// Tap 1 in the app: the draft `AddSheet.commit` writes.
    private func savedBork(_ url: URL, _ title: String, in context: ModelContext) throws -> Bookmark {
        let offline = Categorizer.suggest(url: url, title: title)
        var draft = BookmarkDraft(url: url, title: title, author: nil, platform: Platform.detect(from: url),
                                  kind: nil, categoryID: offline.categoryID, subcategory: offline.subcategory,
                                  tags: offline.tags)
        draft.filingSource = "automatic"
        return try Store.save(draft, in: context)
    }

    // MARK: The wheel and the source

    func testNoGuessStoresNoTopic() {
        XCTAssertNil(FilingSuggest.rank(input(blandURL, blandTitle), memory: .empty, now: now).preselect)
        let writer = FakeWriter()
        var record = tapOne(blandURL, blandTitle)
        record.topicID = "fitness"   // whatever tap 1 guessed offline
        let state = adding(blandURL, blandTitle, writer: writer, record: record)
        XCTAssertEqual(state.wheel.selection.item, .unfiled)
        XCTAssertNil(state.topicID)
        XCTAssertEqual(writer.writes.count, 1)
        XCTAssertNil(writer.last?.topicID)
        XCTAssertEqual(writer.last?.source, "automatic")
        XCTAssertEqual(state.status, .notFiled)
        XCTAssertEqual(state.readout, QuickFileCopy.notFiled)
        state.done()
        XCTAssertNil(writer.last?.topicID)
        XCTAssertNotEqual(writer.last?.source, "user", "not filed stays not filed, Done or not")
    }

    func testTheGuessIsWrittenAsTheAppsAtOnce() {
        let writer = FakeWriter()
        let state = adding(gptURL, gptTitle, writer: writer)
        let lead = state.wheel.entries[0]
        XCTAssertEqual(lead.mark, .guess)
        XCTAssertEqual(state.values.topicID, lead.item.topicID)
        XCTAssertEqual(state.values.source, "automatic")
        XCTAssertLessThanOrEqual(writer.writes.count, 1)
        if case .guess = state.status {} else { XCTFail("status is our guess: \(state.status)") }
        XCTAssertFalse(state.isYours)
    }

    func testThePersonSpinningWritesUserAtOnce() {
        let writer = FakeWriter()
        let state = adding(gptURL, gptTitle, writer: writer)
        let before = writer.writes.count
        state.wheel.spin(toSeat: 2)
        XCTAssertEqual(writer.writes.count, before + 1)
        XCTAssertEqual(writer.last?.topicID, state.wheel.selection.item.topicID)
        XCTAssertEqual(writer.last?.source, "user")
        XCTAssertEqual(state.status, .picked, "a pick before Done is “Your pick”, not “Filed by you”")
        XCTAssertEqual(state.status.line, "Your pick")
    }

    // MARK: The status line before Done

    func testAPickIsYourPickUntilDone() {
        let writer = FakeWriter()
        let state = adding(gptURL, gptTitle, writer: writer)
        state.pick(topicID: "fitness", subtopic: "Mobility")
        XCTAssertEqual(state.status, .picked)
        XCTAssertEqual(state.status.symbol, "hand.tap")
        XCTAssertEqual(writer.last?.source, "user", "what is written does not change")
        state.done()
        XCTAssertEqual(state.status, .yours)
    }

    func testAnUntouchedSaveYouFiledIsFiledByYou() {
        let writer = FakeWriter()
        let record = FilingValues(topicID: "health", subtopic: "Sleep", source: "user",
                                  tags: [], title: gptTitle)
        let state = editing(record, url: gptURL, writer: writer)
        XCTAssertEqual(state.status, .yours)
        XCTAssertEqual(state.status.line, "Filed by you")
        state.toggleTag("desk")
        XCTAssertEqual(state.status, .yours, "a tag is no change of filing")
        state.setSubtopic("Naps")
        XCTAssertEqual(state.status, .picked, "changed on this screen: “Your pick”")
    }

    // MARK: Topics and subtopics made in the topic list

    func testARefreshedCatalogShowsSubtopicsMadeInTheList() {
        let writer = FakeWriter()
        let state = adding(gptURL, gptTitle, writer: writer)
        state.pick(topicID: "fitness")
        let before = state.subtopicCount
        XCTAssertFalse(state.allSubtopics.contains("Zz new one"))
        // The list made "Zz new one" under Fitness, and a new topic with two.
        let custom: [String: [String]] = ["fitness": ["Zz new one"], "zztopic": ["Alpha", "Beta"]]
        let topic = Topic(id: "zztopic", name: "Zztopic", hue: 120, subs: [])
        state.refresh(catalog: QuickFileRefineSource(
            subs: { id in (Taxonomy.category(id: id)?.subs ?? []) + (custom[id] ?? []) },
            used: { _ in [] }, recentTags: { _, _ in [] }),
            topics: Taxonomy.all + [topic])
        XCTAssertEqual(state.subtopicCount, before + 1)
        XCTAssertTrue(state.subtopicChips.contains { $0.name == "Zz new one" })
        XCTAssertTrue(state.topics.contains { $0.id == "zztopic" })
        state.pick(topicID: "zztopic", subtopic: "Alpha")
        XCTAssertEqual(state.subtopic, "Alpha")
        XCTAssertEqual(state.subtopicChips.map(\.name).sorted(), ["Alpha", "Beta"])
        XCTAssertEqual(writer.last?.topicID, "zztopic")
        XCTAssertEqual(writer.last?.subtopic, "Alpha")
    }

    func testTheSelectedSubtopicIsInTheRowWhenTheCatalogLacksIt() {
        let writer = FakeWriter()
        let state = adding(gptURL, gptTitle, writer: writer)
        // Picked from the list, which made it; this catalog never heard of it.
        state.pick(topicID: "fitness", subtopic: "Zz unknown")
        XCTAssertEqual(state.subtopic, "Zz unknown")
        XCTAssertTrue(state.allSubtopics.contains("Zz unknown"))
        XCTAssertTrue(state.subtopicChips.contains { $0.name == "Zz unknown" })
        XCTAssertEqual(state.readout, "Fitness › Zz unknown")
        // Spinning away leaves the old topic's subtopic behind.
        state.pick(topicID: "health")
        XCTAssertFalse(state.allSubtopics.contains("Zz unknown"))
    }

    func testDoneConfirmsTheUntouchedGuess() {
        let writer = FakeWriter()
        let state = adding(gptURL, gptTitle, writer: writer)
        XCTAssertEqual(state.values.source, "automatic")
        let line = state.done()
        XCTAssertEqual(writer.last?.source, "user")
        XCTAssertTrue(line.hasPrefix("Saved to "))
        XCTAssertTrue(state.isClosed)
        state.toggleTag("late")
        XCTAssertFalse(writer.last?.tags.contains("late") ?? true, "nothing is written after closing")
    }

    func testSwipeLeavesAnUntouchedGuessAutomatic() {
        let writer = FakeWriter()
        let state = adding(gptURL, gptTitle, writer: writer)
        let before = writer.writes.count
        state.dismissed()
        XCTAssertEqual(writer.writes.count, before, "nothing changed, nothing written")
        XCTAssertEqual(state.values.source, "automatic")
    }

    func testSwipeAfterATagChangeStillLeavesTheGuessAutomatic() {
        let writer = FakeWriter()
        let state = adding(gptURL, gptTitle, writer: writer)
        state.toggleTag("mine")
        state.dismissed()
        XCTAssertEqual(writer.last?.source, "automatic", "a tag is no change of filing")
        XCTAssertTrue(writer.last?.tags.contains("mine") ?? false)
        XCTAssertEqual(writer.last?.tagsEdited, true)
    }

    func testNothingIsWrittenTwice() {
        let writer = FakeWriter()
        let record = FilingValues(topicID: "fitness", subtopic: "Mobility", source: "user",
                                  tags: ["hips"], tagsEdited: false, title: "Hip flow", titleEdited: false)
        let state = editing(record, url: blandURL, writer: writer)
        XCTAssertEqual(writer.writes.count, 0, "opening an edit writes nothing")
        state.setSubtopic("Mobility")
        state.flush()
        state.commitText()
        XCTAssertEqual(writer.writes.count, 0, "the same values are not written again")
        state.toggleTag("desk")
        XCTAssertEqual(writer.writes.count, 1)
        state.flush()
        state.done()
        XCTAssertEqual(writer.writes.count, 1, "Done on a filing that is already yours writes nothing new")
    }

    func testEditOpensOnTheSavesOwnFilingThenTheGuess() {
        let writer = FakeWriter()
        let record = FilingValues(topicID: "health", subtopic: "Sleep", source: "user",
                                  tags: [], title: gptTitle)
        let state = editing(record, url: gptURL, writer: writer)
        XCTAssertEqual(state.wheel.entries[0], WheelEntry(.topic("health"), mark: .yours))
        XCTAssertEqual(state.wheel.entries[1].mark, .guess, "the ranking's different guess goes second")
        XCTAssertEqual(state.subtopic, "Sleep")
        XCTAssertEqual(state.status, .yours)
        XCTAssertEqual(state.readout, "Health › Sleep")
        XCTAssertEqual(state.ledger.on, [], "suggestions are offered, never switched on, when editing")
        XCTAssertNotNil(state.ledger.entry("prompting"), "the post's tags are there to switch on")
        XCTAssertFalse(state.ledger.isOn("prompting"))
    }

    // MARK: Subtopics

    func testASubtopicIsPreselectedWhenItIsAboutThePost() {
        let writer = FakeWriter()
        let state = adding(gptURL, gptTitle, writer: writer)
        let topic = try? XCTUnwrap(state.topicID)
        let about = FilingOrder.postSubtopics(input: input(gptURL, gptTitle), memory: .empty, now: now)
        XCTAssertNotNil(state.subtopic)
        XCTAssertEqual(state.subtopic, about[topic ?? ""]?.first)
        XCTAssertEqual(state.values.subtopic, state.subtopic)
    }

    func testSpinningToARecentTopicSelectsNoSubtopic() {
        let memory = FilingMemory.build(from: [
            FilingHistoryItem(categoryID: "fitness", subcategory: "Mobility", creator: nil, domain: nil,
                              at: now.addingTimeInterval(-3600)),
        ], now: now)
        let writer = FakeWriter()
        let state = adding(blandURL, blandTitle, memory: memory, used: ["fitness": ["Mobility"]], writer: writer)
        XCTAssertEqual(state.wheel.entries[1].item, .topic("fitness"), "your recent topic follows the lead")
        state.wheel.spin(toSeat: 1)
        XCTAssertEqual(state.topicID, "fitness")
        XCTAssertNil(state.subtopic, "last time's subtopic is not picked by itself")
        XCTAssertEqual(state.readout, "Fitness")
        XCTAssertEqual(state.subtopicChips.first, FilingOrder.SubChip(name: "Mobility", likely: true, fromPost: false))
        XCTAssertEqual(writer.last?.topicID, "fitness")
        XCTAssertNil(writer.last?.subtopic)
    }

    func testSubtopicChipsSelectClearAndComeBackWithTheirTopic() {
        let writer = FakeWriter()
        let state = adding(blandURL, blandTitle, writer: writer)
        state.pick(topicID: "fitness")
        let order = state.subtopicChips.map(\.name)
        state.tapSubtopic("yoga")
        XCTAssertEqual(state.subtopic, "Yoga", "shown in the topic's spelling")
        XCTAssertEqual(writer.last?.subtopic, "Yoga")
        XCTAssertEqual(writer.last?.source, "user")
        XCTAssertEqual(state.subtopicChips.map(\.name), order, "chips never move")
        state.tapSubtopic("Yoga")
        XCTAssertNil(state.subtopic, "tapping the selected one again clears it")
        state.tapSubtopic("Running")
        state.pick(topicID: "health")
        XCTAssertNil(state.subtopic)
        state.pick(topicID: "fitness")
        XCTAssertEqual(state.subtopic, "Running", "your pick for a topic comes back with it")
    }

    func testAddingASubtopicSelectsItAndTellsTheHost() {
        let writer = FakeWriter()
        let state = adding(blandURL, blandTitle, writer: writer)
        var kept: [String] = []
        state.onNewSubtopic = { kept.append("\($0)/\($1)") }
        state.pick(topicID: "fitness")
        state.addSubtopic("kettlebells")
        XCTAssertEqual(kept, ["fitness/Kettlebells"])
        XCTAssertEqual(state.subtopic, "Kettlebells")
        XCTAssertTrue(state.allSubtopics.contains("Kettlebells"))
        state.addSubtopic("YOGA")
        XCTAssertEqual(kept.count, 1, "an existing subtopic is selected, not added")
        XCTAssertEqual(state.subtopic, "Yoga")
    }

    func testEditShowsTheSavesCustomSubtopicSelected() throws {
        let context = try container()
        let mine = CustomSubtopic(categoryID: "fitness", name: "Kettlebells")
        context.insert(mine)
        let bork = try savedBork(blandURL, blandTitle, in: context)
        bork.categoryID = "fitness"
        bork.subcategory = "Kettlebells"
        bork.filingSource = "user"
        try context.save()

        let state = FilingHost.editing(bork, bookmarks: [bork], customTopics: [], customSubtopics: [mine],
                                       context: context)
        XCTAssertEqual(state.subtopic, "Kettlebells")
        XCTAssertEqual(state.readout, "Fitness › Kettlebells")
        XCTAssertTrue(state.subtopicChips.contains { $0.name == "Kettlebells" }, "your subtopic has no chip")
        XCTAssertEqual(state.allSubtopics.filter { $0 == "Kettlebells" }.count, 1, "listed once")
        XCTAssertTrue(state.allSubtopics.contains("Yoga"), "the built-ins are still there")
    }

    func testEditShowsASubtopicItsTopicDoesNotListSelected() {
        let writer = FakeWriter()
        // An old filing: Health doesn't list "Afternoon naps".
        XCTAssertFalse(Taxonomy.category(id: "health")?.subs.contains("Afternoon naps") ?? true)
        let record = FilingValues(topicID: "health", subtopic: "Afternoon naps", source: "user",
                                  tags: [], title: blandTitle)
        let state = editing(record, url: blandURL, writer: writer)
        XCTAssertEqual(state.subtopic, "Afternoon naps")
        XCTAssertEqual(state.readout, "Health › Afternoon naps")
        XCTAssertTrue(state.subtopicChips.contains { $0.name == "Afternoon naps" }, "the save's subtopic has no chip")
        XCTAssertEqual(state.subtopicCount, (Taxonomy.category(id: "health")?.subs.count ?? 0) + 1)
        XCTAssertTrue(writer.writes.isEmpty || writer.last?.subtopic == "Afternoon naps", "opening rewrote it")

        // Away and back: the chip is still there; another topic doesn't get it.
        state.pick(topicID: "fitness")
        XCTAssertFalse(state.subtopicChips.contains { $0.name == "Afternoon naps" })
        state.pick(topicID: "health")
        XCTAssertTrue(state.subtopicChips.contains { $0.name == "Afternoon naps" })
    }

    // MARK: Tags

    /// JP, 1.5.1: the row was the whole library, hundreds of chips long.
    func testTheTagsRowIsShortAndAChipSwitchedOffStays() {
        let library = (0..<2_000).map { "tag\($0)" }
        let state = adding(blandURL, blandTitle, library: library, writer: FakeWriter())
        XCTAssertLessThanOrEqual(state.tagChips.filter { !$0.isOn }.count, FilingOrder.tagLimit)
        XCTAssertFalse(state.tagChips.contains { $0.group == .library }, "the library is in the row")
        XCTAssertEqual(state.allTagChips.count, 2_000 + state.tagChips.filter { !library.contains($0.tag) }.count)
        state.toggleTag("tag7")
        XCTAssertTrue(state.tagChips.contains { $0.tag == "tag7" && $0.isOn })
        state.toggleTag("tag7")
        XCTAssertTrue(state.tagChips.contains { $0.tag == "tag7" && !$0.isOn }, "it went from under the finger")
        state.enterTag("brand new")
        XCTAssertEqual(state.tagChips.first?.tag, "brand new")
        state.toggleTag("brand new")
        XCTAssertTrue(state.tagChips.contains { $0.tag == "brand new" && !$0.isOn })
    }

    func testTheTagFieldsThreeOutcomesAreWritten() {
        let writer = FakeWriter()
        let state = adding(blandURL, blandTitle, library: ["desk", "hips"], writer: writer)
        XCTAssertEqual(state.enterTag("Morning"), .added("morning"))
        XCTAssertEqual(writer.last?.tags, ["morning"])
        XCTAssertEqual(state.tagChips.first?.tag, "morning", "a new tag leads the rail")
        XCTAssertEqual(state.enterTag("#desk"), .switchedOn("desk"))
        XCTAssertEqual(writer.last?.tags, ["morning", "desk"])
        let count = writer.writes.count
        XCTAssertEqual(state.enterTag("desk"), .alreadyOn("desk"))
        XCTAssertEqual(writer.writes.count, count, "nothing is added twice")
        XCTAssertEqual(state.enterTag("  "), .empty)
        XCTAssertEqual(state.tagsOnCount, 2)
    }

    /// FLOWS A6 end to end, through the real writer: a GPT post whose title
    /// also says "cycling". Tap 1 may file it under Sports with #cycling; the
    /// AI then answers AI › Prompting. #cycling goes off with Sports, comes
    /// back when the person spins to Sports, and goes again when they spin back.
    func testGPTPostWithCyclingEndToEnd() throws {
        let context = try container()
        let bork = try savedBork(gptURL, gptTitle, in: context)
        let state = FilingHost.adding(bork, createdHere: true, input: input(gptURL, gptTitle),
                                      ranking: FilingSuggest.rank(input(gptURL, gptTitle), memory: .empty, now: now),
                                      memory: .empty, bookmarks: [bork], customTopics: [], customSubtopics: [],
                                      context: context)
        let lead = try XCTUnwrap(state.topicID)
        let byTopic = Categorizer.tagsByTopic(url: gptURL, title: gptTitle)
        XCTAssertEqual(Set(bork.tags), Set(byTopic[lead] ?? []), "only the selected topic's tags")

        let ai = aiAnswer("ai", "Prompting", tags: ["chatgpt"])
        state.applyLate(ranking: FilingSuggest.rank(input(gptURL, gptTitle), memory: .empty, ai: ai, now: now),
                        ai: ai, tags: ai.tags)
        XCTAssertEqual(state.topicID, "ai", "an untouched wheel re-deals")
        XCTAssertEqual(bork.categoryID, "ai")
        XCTAssertEqual(bork.subcategory, "Prompting")
        XCTAssertEqual(bork.filingSource, "automatic")
        XCTAssertFalse(bork.tags.contains("cycling"))
        XCTAssertEqual(Set(bork.tags), ["prompting", "chatgpt"])

        state.pick(topicID: "sports")
        XCTAssertEqual(bork.categoryID, "sports")
        XCTAssertEqual(bork.filingSource, "user")
        XCTAssertEqual(Set(bork.tags), ["cycling", "chatgpt"])
        XCTAssertEqual(bork.subcategory, "Cycling", "the post is about cycling too")

        state.pick(topicID: "ai")
        XCTAssertEqual(Set(bork.tags), ["prompting", "chatgpt"])
        state.done()
        XCTAssertEqual(bork.filingSource, "user")
    }

    // MARK: Late answers

    func testALateAnswerBeforeAnyChangeRedealsTheWheel() {
        let writer = FakeWriter()
        let state = adding(blandURL, blandTitle, writer: writer)
        XCTAssertNil(state.topicID)
        let ai = aiAnswer("health", "Sleep", tags: ["melatonin"])
        state.applyLate(ranking: FilingSuggest.rank(input(blandURL, blandTitle), memory: .empty, ai: ai, now: now),
                        ai: ai, tags: ai.tags)
        XCTAssertEqual(state.wheel.selection, WheelEntry(.topic("health"), mark: .guess))
        XCTAssertEqual(state.topicID, "health")
        XCTAssertEqual(state.subtopic, "Sleep")
        XCTAssertNil(state.aiSuggestion, "no chip for what is already shown")
        XCTAssertEqual(writer.last?.topicID, "health")
        XCTAssertEqual(writer.last?.subtopic, "Sleep")
        XCTAssertEqual(writer.last?.source, "automatic")
        XCTAssertTrue(writer.last?.tags.contains("melatonin") ?? false)
        XCTAssertFalse(state.isYours)
    }

    func testALateAnswerAfterAChangeOnlyBecomesTheChip() {
        let writer = FakeWriter()
        let state = adding(blandURL, blandTitle, writer: writer)
        state.pick(topicID: "fitness")
        let ai = aiAnswer("health", "Sleep", tags: ["melatonin"])
        state.applyLate(ranking: FilingSuggest.rank(input(blandURL, blandTitle), memory: .empty, ai: ai, now: now),
                        ai: ai, tags: ai.tags)
        XCTAssertEqual(state.topicID, "fitness", "nothing moves after a change")
        XCTAssertEqual(state.wheel.selection.item, .topic("fitness"))
        XCTAssertEqual(state.aiSuggestion?.line, "AI suggests Health › Sleep")
        XCTAssertFalse(state.ledger.isOn("melatonin"), "late tags are offered, off")
        XCTAssertTrue(state.ledger.suggested.contains("melatonin"))
        XCTAssertEqual(writer.last?.topicID, "fitness")

        let count = writer.writes.count
        state.applySuggestion()
        XCTAssertEqual(writer.writes.count, count + 1, "the chip writes once")
        XCTAssertEqual(state.topicID, "health")
        XCTAssertEqual(state.subtopic, "Sleep")
        XCTAssertTrue(state.ledger.isOn("melatonin"))
        XCTAssertEqual(writer.last?.source, "user")
        XCTAssertNil(state.aiSuggestion)
    }

    func testALateAnswerNeverRedealsAnEdit() {
        let writer = FakeWriter()
        let record = FilingValues(topicID: "fitness", subtopic: nil, source: "automatic", tags: [], title: blandTitle)
        let state = editing(record, url: blandURL, writer: writer)
        let ai = aiAnswer("health", "Sleep", tags: [])
        state.applyLate(ranking: FilingSuggest.rank(input(blandURL, blandTitle), memory: .empty, ai: ai, now: now), ai: ai)
        XCTAssertEqual(state.topicID, "fitness")
        XCTAssertEqual(writer.writes.count, 0)
        XCTAssertEqual(state.aiSuggestion?.topicID, "health")
    }

    // MARK: Title, note, side quests

    func testTitleAndNoteWaitForAPauseInTyping() async throws {
        let writer = FakeWriter()
        let state = adding(blandURL, blandTitle, writer: writer, pause: .milliseconds(50))
        let count = writer.writes.count
        state.setTitle("My title")
        state.setNote("Why I kept it")
        XCTAssertEqual(writer.writes.count, count, "not on every keystroke")
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(writer.writes.count, count + 1)
        XCTAssertEqual(writer.last?.title, "My title")
        XCTAssertEqual(writer.last?.titleEdited, true)
        XCTAssertEqual(writer.last?.note, "Why I kept it")
        XCTAssertNotNil(writer.last?.noteDate)
    }

    func testFocusLossWritesTextAndAnEmptyNoteRemovesTheNote() {
        let writer = FakeWriter()
        let record = FilingValues(topicID: "fitness", subtopic: nil, source: "user", tags: [],
                                  title: "Old", titleEdited: false, note: "Old note", noteDate: now)
        let state = editing(record, url: blandURL, writer: writer)
        state.setNote("")
        state.setTitle("   ")
        state.commitText()
        XCTAssertEqual(writer.last?.note, "")
        XCTAssertNil(writer.last?.noteDate)
        XCTAssertEqual(writer.last?.title, Categorizer.fallbackTitle(for: blandURL), "an empty title falls back")
    }

    /// I2: a title the app made from the post ("Name on X: …") is not
    /// offered as the person's: the field opens empty, nothing is written
    /// by opening and closing it, a typed title is stored, and a field typed
    /// into and emptied again keeps the stored title.
    func testATitleMadeFromThePostOpensEmpty() {
        let url = URL(string: "https://x.com/agentnotes/status/2133000000000000001")!
        let made = "Agent Notes on X: \"Teams of agents beat one big agent.\n\nGive every agent a brief.\""
        let record = FilingValues(topicID: "ai", subtopic: nil, source: "user", tags: [],
                                  title: made, titleEdited: false)
        let writer = FakeWriter()
        let state = editing(record, url: url, writer: writer)
        XCTAssertEqual(state.title, "", "the made title is not put in the field")
        state.commitText()
        XCTAssertEqual(state.values.title, made, "opening and closing changes nothing")
        XCTAssertEqual(state.values.titleEdited, false)

        state.setTitle("Agent teams")
        state.commitText()
        XCTAssertEqual(writer.last?.title, "Agent teams")
        XCTAssertEqual(writer.last?.titleEdited, true)

        state.setTitle("")
        state.commitText()
        XCTAssertEqual(writer.last?.title, made, "emptied again: the stored title stays")
        XCTAssertEqual(writer.last?.titleEdited, false)

        // A title the person wrote, or a real page title, shows as before.
        let own = FilingValues(topicID: "ai", subtopic: nil, source: "user", tags: [],
                               title: "Agent Notes on X", titleEdited: true)
        XCTAssertEqual(editing(own, url: url, writer: FakeWriter()).title, "Agent Notes on X")
        let page = FilingValues(topicID: "ai", subtopic: nil, source: "user", tags: [],
                                title: "How to build agent teams", titleEdited: false)
        XCTAssertEqual(editing(page, url: url, writer: FakeWriter()).title, "How to build agent teams")
    }

    func testATitleTypedReturnIsANewLineBreakOnly() {
        // The field writes its value back as it takes focus: not Return.
        let stored = "First line\n\nsecond"
        XCTAssertEqual(FilingTitleInput.apply(old: stored, new: stored).returned, false)
        XCTAssertEqual(FilingTitleInput.apply(old: stored, new: stored + "x").text, stored + "x")
        let typed = FilingTitleInput.apply(old: "My title", new: "My title\n")
        XCTAssertTrue(typed.returned)
        XCTAssertEqual(typed.text, "My title")
    }

    func testCloseWritesTextStillWaitingForItsPause() {
        let writer = FakeWriter()
        let state = adding(blandURL, blandTitle, writer: writer)
        state.setNote("typed, then Done")
        state.done()
        XCTAssertEqual(writer.last?.note, "typed, then Done")
    }

    func testUndoRestoresEverythingIncludingTitleNoteAndQuests() throws {
        let context = try container()
        let bork = try savedBork(blandURL, blandTitle, in: context)
        bork.categoryID = "fitness"
        bork.subcategory = "Yoga"
        bork.filingSource = "user"
        bork.tags = ["mat"]
        bork.noteText = "Old note"
        bork.noteDate = now
        let kept = Mission(title: "Stretch daily")
        let other = Mission(title: "Run 5k")
        context.insert(kept)
        context.insert(other)
        kept.attach(bork.id)
        try context.save()

        let state = FilingHost.editing(bork, bookmarks: [bork], customTopics: [], customSubtopics: [],
                                       context: context)
        XCTAssertEqual(state.questIDs, [kept.id])
        state.pick(topicID: "health", subtopic: "Sleep")
        state.toggleTag("mat")
        state.setTitle("New title")
        state.setNote("New note")
        state.toggleQuest(kept.id)
        state.toggleQuest(other.id)
        state.done()
        XCTAssertEqual(bork.categoryID, "health")
        XCTAssertEqual(bork.title, "New title")
        XCTAssertEqual(bork.noteText, "New note")
        XCTAssertEqual(bork.tags, [])
        XCTAssertFalse(kept.contains(bork.id))
        XCTAssertTrue(other.contains(bork.id))

        state.undo()
        XCTAssertEqual(bork.categoryID, "fitness")
        XCTAssertEqual(bork.subcategory, "Yoga")
        XCTAssertEqual(bork.filingSource, "user")
        XCTAssertEqual(bork.tags, ["mat"])
        XCTAssertEqual(bork.title, blandTitle)
        XCTAssertEqual(bork.titleEdited, false)
        XCTAssertEqual(bork.noteText, "Old note")
        XCTAssertTrue(kept.contains(bork.id))
        XCTAssertFalse(other.contains(bork.id))
        XCTAssertNil(bork.deletedAt)
    }

    func testUndoRemovesASaveCreatedHere() throws {
        let context = try container()
        let bork = try savedBork(gptURL, gptTitle, in: context)
        let state = FilingHost.adding(bork, createdHere: true, input: input(gptURL, gptTitle),
                                      ranking: FilingSuggest.rank(input(gptURL, gptTitle), memory: .empty, now: now),
                                      memory: .empty, bookmarks: [bork], customTopics: [], customSubtopics: [],
                                      context: context)
        state.done()
        state.undo()
        XCTAssertNotNil(bork.deletedAt)
        let writer = FakeWriter()
        let fake = adding(gptURL, gptTitle, writer: writer, createdHere: false)
        fake.undo()
        XCTAssertEqual(writer.restored?.removeSave, false)
        XCTAssertEqual(writer.restored?.values, fake.baseline)
    }

    func testTheBookmarkWriterSkipsAPassThatChangesNothing() throws {
        let context = try container()
        let bork = try savedBork(blandURL, blandTitle, in: context)
        let writer = BookmarkFilingWriter(bookmark: bork, context: context)
        var values = writer.baseline
        XCTAssertFalse(writer.write(values))
        values.topicID = "fitness"
        values.source = "user"
        XCTAssertTrue(writer.write(values))
        let stamp = bork.updatedAt
        XCTAssertFalse(writer.write(values), "the same pass again writes nothing")
        XCTAssertEqual(bork.updatedAt, stamp)
    }

    // MARK: The Share Extension

    func testTheShareSheetWritesItsInboxDraft() throws {
        var sent: [BookmarkDraft] = []
        let saved = BookmarkDraft.handedOver(url: gptURL, caption: gptTitle)
        let writer = InboxFilingWriter(saved: saved) { sent.append($0) }
        let state = FilingState.sharing(saved: saved, snapshot: nil, writer: writer, now: now)
        let lead = try XCTUnwrap(state.topicID)
        XCTAssertEqual(writer.written.categoryID, lead, "the opening guess is in the inbox")
        let tag = try XCTUnwrap(state.ledger.on.first)
        state.toggleTag(tag)
        XCTAssertEqual(sent.last?.tagsRemoved, [tag])
        XCTAssertEqual(sent.last?.tagsEdited, true)
        state.setTitle("Better title")
        state.setNote("For later")
        state.commitText()
        XCTAssertEqual(sent.last?.title, "Better title")
        XCTAssertEqual(sent.last?.titleEdited, true)
        XCTAssertEqual(sent.last?.noteText, "For later")
        XCTAssertNotNil(sent.last?.noteDate)
        XCTAssertNotEqual(sent.last?.filingSource, "user")
        let count = sent.count
        state.done()
        XCTAssertEqual(sent.count, count + 1)
        XCTAssertEqual(sent.last?.filingSource, "user")
        XCTAssertEqual(sent.last?.categoryID, lead)
        state.dismissed()
        XCTAssertEqual(sent.count, count + 1, "nothing is written twice")
    }

    func testTheShareSheetWithNoGuessEnqueuesNoTopic() {
        var sent: [BookmarkDraft] = []
        var saved = BookmarkDraft.handedOver(url: blandURL, caption: blandTitle)
        saved.categoryID = "fitness"
        let writer = InboxFilingWriter(saved: saved) { sent.append($0) }
        let state = FilingState.sharing(saved: saved, snapshot: nil, writer: writer, now: now)
        XCTAssertNil(state.topicID)
        XCTAssertNil(sent.last?.categoryID)
        state.done()
        XCTAssertNotEqual(sent.last?.filingSource, "user")
    }

    func testARebasedInboxDraftKeepsTheScreensValues() {
        var sent: [BookmarkDraft] = []
        let saved = BookmarkDraft.handedOver(url: blandURL, caption: blandTitle)
        let writer = InboxFilingWriter(saved: saved) { sent.append($0) }
        let state = FilingState.sharing(saved: saved, snapshot: nil, writer: writer, now: now)
        state.pick(topicID: "fitness", subtopic: "Yoga")
        var page = saved
        page.title = "The page's own title"
        page.previewFetched = true
        writer.rebase(page)
        XCTAssertEqual(sent.last?.title, "The page's own title")
        XCTAssertEqual(sent.last?.categoryID, "fitness")
        XCTAssertEqual(sent.last?.subcategory, "Yoga")
        XCTAssertEqual(sent.last?.filingSource, "user")
    }
}
