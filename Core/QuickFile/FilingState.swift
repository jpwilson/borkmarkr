import Foundation
import Observation

/// Everything the filing screen can write about one save, in one pass.
///
/// `note` is the note box's text, trimmed; `""` means no note (an empty box
/// removes the note). `noteDate` is nil when there is no note. `tagsEdited`
/// and `titleEdited` keep the record's own value (nil included) until the
/// person touches a tag or the title, so Undo puts back exactly what was
/// there. `questIDs` are the side quests (`Mission`) holding the save; the
/// Share Extension has none.
struct FilingValues: Equatable, Sendable {
    var topicID: String?
    var subtopic: String?
    /// `"user"`, `"automatic"`, or nil for a legacy record.
    var source: String?
    /// The tags that are on, what the app writes (`TagLedger.on`).
    var tags: [String]
    /// Tags that were on during this screen and are off now: what the share
    /// sheet sends as `BookmarkDraft.tagsRemoved` (`TagLedger.removed`).
    var tagsRemoved: [String] = []
    var tagsEdited: Bool?
    var title: String
    var titleEdited: Bool?
    var note: String = ""
    var noteDate: Date?
    var questIDs: Set<String> = []
}

/// Writes what the filing screen shows. Two implementations:
/// `BookmarkFilingWriter` (the app, `App/QuickFile/FilingHost.swift`) writes
/// the `Bookmark` itself; `InboxFilingWriter` (the Share Extension) rewrites
/// the inbox draft. A writer skips a pass that changes nothing.
@MainActor
protocol FilingWriter: AnyObject {
    /// Writes `values`. True when something was written.
    @discardableResult
    func write(_ values: FilingValues) -> Bool
    /// Undo: puts `baseline` (the record as the screen opened on it) back,
    /// or, with `removeSave`, removes a save this screen created.
    func restore(_ baseline: FilingValues, removeSave: Bool)
}

/// The filing screen's truth, for the app and the Share Extension alike.
///
/// It owns the wheel (`QuickFileWheel`, whose top seat is the topic), the
/// subtopic, the tags (`TagLedger`), title, note, note date and side quests,
/// the frozen order of the two rails, the "AI suggests" chip, and the
/// baseline for Undo. Views read its values and call its intent methods;
/// nothing else writes the save while the screen is up.
///
/// **What the screen shows is what is saved.** The topic is written when the
/// wheel settles (`wheel.onSettle` → `settled(on:)`); the subtopic, tags and
/// side quests at once; title and note after a short pause in typing
/// (`textPause`), on focus loss (`commitText()`) and on close. Each write is
/// one `FilingValues` pass, and a pass equal to the last one is skipped.
///
/// **Who filed it (`filingSource`).** The person changing the topic or the
/// subtopic makes it `"user"` at once. Done makes it `"user"` whenever a
/// topic is set. A swipe (`dismissed()`) leaves an untouched guess
/// `"automatic"`. No topic is never `"user"`.
///
/// **Subtopic.** Entering a topic selects, in order: the person's earlier
/// pick for it on this screen; the save's own subtopic when it is the save's
/// own topic (editing, or a re-save); a subtopic about this post
/// (`FilingOrder.postSubtopics`, never your habits); else none.
///
/// **A late answer** (`applyLate`) re-deals the wheel while nothing has been
/// changed; afterwards it only becomes the chip (`aiSuggestion`).
///
/// **Undo** (`undo()`) puts back the record as the screen opened on it,
/// title, note and side quests included; a save created on this screen is
/// removed instead.
@MainActor @Observable
final class FilingState {

    enum Mode: Sendable {
        /// The Add sheet, after tap 1 saved the link.
        case adding
        /// "Edit save", for a save you already have.
        case editing
        /// The Share Extension.
        case sharing
    }

    /// The late answer's offer, after the person has changed something:
    /// "✨ AI suggests Health › Sleep".
    struct Suggestion: Equatable, Sendable {
        let topicID: String
        let subtopic: String?
        /// The AI's tags, switched on when the chip is applied.
        let tags: [String]
        var line: String { QuickFileCopy.aiSuggests(topicID, subtopic) }
    }

    // MARK: State

    let mode: Mode
    /// Undo removes the save instead of restoring it.
    let createdHere: Bool
    /// The record as the screen opened on it: what Undo puts back.
    let baseline: FilingValues
    let wheel: QuickFileWheel
    /// The topic written: the wheel's last settle (nil: "Not filed yet").
    /// The wheel's live top (`wheel.selection`) leads it while spinning.
    private(set) var topicID: String? = nil
    private(set) var subtopic: String? = nil
    private(set) var ledger: TagLedger
    /// The title field's text. An empty field saves the title made from
    /// the link (`Categorizer.fallbackTitle`). A title the app made from
    /// the post (`PostContent.isMadeFromPost`, "Name on X: …") is not put in
    /// the field: it opens empty, and the stored title stays until the
    /// person types one of their own.
    private(set) var title: String
    /// The note box's text. Empty removes the note.
    private(set) var note: String
    private(set) var noteDate: Date
    private(set) var questIDs: Set<String>
    /// The person has changed the topic or the subtopic.
    private(set) var changedByPerson = false
    /// Done was pressed.
    private(set) var confirmed = false
    /// Done, swiped away, removed or undone: nothing more is written.
    private(set) var isClosed = false
    /// Undo ran.
    private(set) var isUndone = false
    /// The ranking's guess, for the status line's reason.
    private(set) var guess: FilingCandidate? = nil
    private(set) var input: FilingInput
    /// Every topic that may appear (built-ins and yours). `refresh` renews
    /// it after the topic list made new ones.
    private(set) var topics: [Topic]
    /// Every tag in your library, A–Z: the Tags rail's tail and the tag
    /// field's "one of your tags".
    let library: [String]
    /// Subtopics added on this screen ("+ Add “…” as a subtopic"), by topic.
    private(set) var addedSubs: [String: [String]] = [:]
    private var lateAI: Suggestion? = nil

    /// "+ Add “…” as a subtopic of Fitness": the host keeps it (the app
    /// writes a `CustomSubtopic`). Called before the subtopic is selected.
    @ObservationIgnored var onNewSubtopic: (_ topicID: String, _ name: String) -> Void = { _, _ in }

    private let writer: FilingWriter
    private var catalog: QuickFileRefineSource
    private let memory: FilingMemory
    private let order: [String]
    private let rankedAt: Date
    private let textPause: Duration
    @ObservationIgnored private var ai: Categorizer.Suggestion? = nil
    /// The save's own filing, whose subtopic comes back with its topic.
    private let pin: (topicID: String, subtopic: String?)?
    @ObservationIgnored private var postSubs: [String: [String]]
    /// The person's subtopic picks on this screen, by topic (nil: none).
    @ObservationIgnored private var subPicks: [String: String?] = [:]
    @ObservationIgnored private var subOrder = RailOrder()
    @ObservationIgnored private var tagOrder = RailOrder()
    /// What each topic's Tags row has shown, so it is never taken away.
    @ObservationIgnored private var shownTags: [String: Set<String>] = [:]
    /// Tags typed new on this screen, newest first: they lead every Tags rail.
    @ObservationIgnored private var typedNew: [String] = []
    @ObservationIgnored private var pinnedTyped: [String: [String]] = [:]
    @ObservationIgnored private var lastWritten: FilingValues
    @ObservationIgnored private var textTask: Task<Void, Never>?
    @ObservationIgnored private var holdWrites = false
    @ObservationIgnored private var titleTouched = false
    /// The stored title is one the app made from the post: the field
    /// started empty, and an empty field keeps the stored title.
    @ObservationIgnored private var titleMadeFromPost = false
    @ObservationIgnored private var tagsTouched = false

    // MARK: Building

    /// One for each host: see `adding`, `editing` and `sharing`.
    init(
        mode: Mode,
        record: FilingValues,
        createdHere: Bool,
        entries: [WheelEntry],
        ledger: TagLedger,
        pin: (topicID: String, subtopic: String?)?,
        guess: FilingCandidate?,
        input: FilingInput,
        memory: FilingMemory,
        ai: Categorizer.Suggestion?,
        order: [String],
        topics: [Topic],
        catalog: QuickFileRefineSource,
        library: [String],
        writer: FilingWriter,
        now: Date,
        textPause: Duration
    ) {
        self.mode = mode
        self.createdHere = createdHere
        self.baseline = record
        self.wheel = QuickFileWheel(entries: entries, mode: .refine)
        self.ledger = ledger
        self.pin = pin
        self.guess = guess
        self.input = input
        self.memory = memory
        self.ai = ai
        self.order = order
        self.topics = topics
        self.catalog = catalog
        self.library = library
        self.writer = writer
        self.rankedAt = now
        self.textPause = textPause
        let made = record.titleEdited != true && PostContent.isMadeFromPost(record.title)
        self.titleMadeFromPost = made
        self.title = made ? "" : record.title
        self.note = record.note
        self.noteDate = record.noteDate ?? now
        self.questIDs = record.questIDs
        self.lastWritten = record
        self.postSubs = FilingOrder.postSubtopics(input: input, memory: memory, ai: ai,
                                                  taxonomyOrder: order, now: now)
        let top = wheel.selection.item.topicID
        topicID = top
        subtopic = top.flatMap { openingSubtopic(for: $0) }
        wheel.onSettle = { [weak self] item in self?.settled(on: item) }
    }

    /// A save the Add sheet has just written (tap 1), or re-saved.
    ///
    /// The wheel is the ranking's list (`QuickFileWheelList.make`): the guess
    /// for this post (✨, or ✓ for a filing you made), your recent topics,
    /// then A–Z; "Not filed yet" leads when there is no guess, and then the
    /// save is written with no topic. Tags: the post's own hashtags and the
    /// AI's are `.post`; the Categorizer's tags for every topic are
    /// `.guesser`, on only for the selected topic. A save created here starts
    /// with no `.existing` tags (what tap 1 wrote is re-offered by origin, so
    /// #cycling on a GPT post goes off); a re-save keeps its own tags.
    /// Writes the opening values at once.
    static func adding(
        record: FilingValues,
        createdHere: Bool,
        input: FilingInput,
        ranking: FilingRanking,
        memory: FilingMemory,
        ai: Categorizer.Suggestion? = nil,
        order: [String],
        topics: [Topic],
        catalog: QuickFileRefineSource,
        library: [String],
        writer: FilingWriter,
        now: Date = .now,
        textPause: Duration = defaultTextPause
    ) -> FilingState {
        let entries = QuickFileWheelList.make(ranking: ranking, memory: memory, topics: topics)
        let lead = entries.first?.item.topicID
        var ledger = TagLedger(existing: createdHere ? [] : record.tags, selected: lead)
        offerPostTags(&ledger, input: input, ai: ai, switchOn: true)
        let pin = createdHere ? nil : record.topicID.map { (topicID: $0, subtopic: record.subtopic) }
        let state = FilingState(
            mode: .adding, record: record, createdHere: createdHere, entries: entries, ledger: ledger,
            pin: pin, guess: QuickFileWheelList.guess(in: ranking), input: input, memory: memory, ai: ai,
            order: order, topics: topics, catalog: catalog, library: library, writer: writer,
            now: now, textPause: textPause)
        state.flush()
        return state
    }

    /// "Edit save": the wheel leads with the save's own filing (✓ when it is
    /// yours, ✨ when it is still the app's guess, "Not filed yet" when it has
    /// none), then the ranking's guess when it differs (✨), recents, A–Z.
    /// Its tags, title, note and side quests as they are; suggestions are
    /// offered, never switched on. Nothing is written until the person acts.
    static func editing(
        record: FilingValues,
        input: FilingInput,
        ranking: FilingRanking,
        memory: FilingMemory,
        order: [String],
        topics: [Topic],
        catalog: QuickFileRefineSource,
        library: [String],
        writer: FilingWriter,
        now: Date = .now,
        textPause: Duration = defaultTextPause
    ) -> FilingState {
        let lead: QuickFileWheelList.Lead
        switch record.topicID {
        case .some(let id): lead = record.source == "automatic" ? .guess(id) : .yours(id)
        case .none: lead = .unfiled
        }
        let guess = QuickFileWheelList.guess(in: ranking)
        let also = guess?.categoryID == record.topicID ? nil : guess?.categoryID
        let entries = QuickFileWheelList.make(
            lead: lead, alsoGuess: also,
            recents: QuickFileWheelList.recentTopics(memory: memory, limit: QuickFileWheelList.recentLimit + 2),
            topics: topics)
        var ledger = TagLedger(existing: record.tags, selected: record.topicID)
        offerPostTags(&ledger, input: input, ai: nil, switchOn: false)
        let state = FilingState(
            mode: .editing, record: record, createdHere: false, entries: entries, ledger: ledger,
            pin: record.topicID.map { (topicID: $0, subtopic: record.subtopic) }, guess: guess,
            input: input, memory: memory, ai: nil, order: order, topics: topics, catalog: catalog,
            library: library, writer: writer, now: now, textPause: textPause)
        state.flush()
        return state
    }

    /// The Share Extension, from the draft tap 1 enqueued and the app's
    /// snapshot (memory, your topics and subtopics, most-used subtopics,
    /// recent tags, the tag library). Ranked as of `now`, never from
    /// SwiftData. The extension can't see an existing save's tags, so none
    /// are `.existing`; what it switches off goes out as `tagsRemoved`.
    /// Writes the opening values (the wheel's guess) at once.
    static func sharing(
        saved: BookmarkDraft,
        snapshot: FilingSnapshot?,
        writer: FilingWriter,
        now: Date = .now,
        textPause: Duration = defaultTextPause
    ) -> FilingState {
        let custom = (snapshot?.customTopics ?? []).map(\.asTopic)
        if !custom.isEmpty { Taxonomy.installCustomTopics(custom) }
        let order = Taxonomy.all.map(\.id) + custom.map(\.id).sorted { FilingParity.less($0, $1) }
        let topics = Taxonomy.all + custom.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        let memory = snapshot?.memory ?? .empty
        let input = FilingInput(url: saved.url, title: saved.title, text: saved.text,
                                description: nil, author: saved.author, ocrText: nil)
        let ranking = FilingSuggest.rank(input, memory: memory, taxonomyOrder: order, now: now)
        let customSubs = snapshot?.customSubs ?? [:]
        let subUse = snapshot?.subUse ?? [:]
        let recent = snapshot?.recentTags ?? [:]
        let catalog = QuickFileRefineSource(
            subs: { subs(of: $0, custom: customSubs) },
            used: { subUse[$0] ?? [] },
            recentTags: { QuickFileRefine.recentTags(in: recent, categoryID: $0, subcategory: $1) })
        let entries = QuickFileWheelList.make(ranking: ranking, memory: memory, topics: topics)
        var ledger = TagLedger(selected: entries.first?.item.topicID)
        offerPostTags(&ledger, input: input, ai: nil, switchOn: true)
        let state = FilingState(
            mode: .sharing, record: FilingValues(draft: saved), createdHere: false, entries: entries,
            ledger: ledger, pin: nil, guess: QuickFileWheelList.guess(in: ranking), input: input,
            memory: memory, ai: nil, order: order, topics: topics, catalog: catalog,
            library: library(snapshot), writer: writer, now: now, textPause: textPause)
        state.flush()
        return state
    }

    /// The share sheet's tag library: the snapshot's `allTags`, or from a
    /// snapshot written before it had them, the recent tags it does carry.
    static func library(_ snapshot: FilingSnapshot?) -> [String] {
        if let all = snapshot?.allTags { return all }
        return FilingOrder.tagLibrary(Array((snapshot?.recentTags ?? [:]).values))
    }

    /// How long typing in the title or note pauses before it is written.
    static let defaultTextPause: Duration = .milliseconds(400)

    // MARK: Reading

    /// "Fitness › Mobility", "Fitness", or "Not filed yet". Follows the wheel
    /// live while it spins; the subtopic shows once it has settled there.
    var readout: String {
        guard let live = wheel.selection.item.topicID else { return QuickFileCopy.notFiled }
        let name = QuickFileCopy.topicName(live)
        guard live == topicID, let subtopic else { return name }
        return "\(name) › \(subtopic)"
    }

    /// The status line over the wheel: "Your pick" while the person's
    /// change waits for Done, "Filed by you" for their earlier filing.
    var status: QuickFileCopy.Status {
        QuickFileCopy.status(topicID: topicID, yours: isYours, picked: changedByPerson && !confirmed,
                             guess: guess, input: input)
    }

    /// The filing counts as the person's: they changed it, pressed Done, or
    /// it is the ✓ filing the save already had.
    var isYours: Bool {
        if changedByPerson || confirmed { return true }
        guard let topicID else { return false }
        return wheel.entries.first { $0.item == .topic(topicID) }?.mark == .yours
    }

    /// The late answer's chip, when it differs from what is selected.
    var aiSuggestion: Suggestion? {
        guard let lateAI else { return nil }
        if lateAI.topicID == topicID,
           lateAI.subtopic == nil || lateAI.subtopic?.caseInsensitiveCompare(subtopic ?? "") == .orderedSame {
            return nil
        }
        return lateAI
    }

    /// Every subtopic of the selected topic, built-in, yours and added here.
    var allSubtopics: [String] {
        guard let topicID else { return [] }
        return allSubs(topicID)
    }

    /// The Subtopics rail for the selected topic: likely ones (✨ about this
    /// post, then your most used), then A–Z. Its order is frozen per topic
    /// while the screen is up; a chip never moves.
    var subtopicChips: [FilingOrder.SubChip] {
        guard let topicID else { return [] }
        let rail = FilingOrder.subtopicRail(all: allSubs(topicID), evidence: postSubs[topicID] ?? [],
                                            used: catalog.used(topicID))
        return subOrder.arrange(rail, for: topicID) { $0.name.lowercased() }
    }

    /// The Tags row (after "+ Tag"): on, ✨ suggestions, then recent in this
    /// topic, about ten in all (`FilingOrder.shortTagRail`). Frozen per topic;
    /// tags typed new lead, and one switched off stays where it was.
    var tagChips: [FilingOrder.TagChip] {
        let key = topicID ?? ""
        let rail = FilingOrder.shortTagRail(tagRail(library: []), keep: shownTags[key] ?? [])
        shownTags[key, default: []].formUnion(rail.map(\.tag))
        let pinned = pinnedTyped[key] ?? []
        for tag in typedNew.reversed() where !pinned.contains(tag) {
            tagOrder.insertFirst(tag, for: key)
            pinnedTyped[key, default: []].append(tag)
        }
        return tagOrder.arrange(rail, for: key, id: \.tag)
    }

    /// Every tag there is, the likely ones first: what typing searches and
    /// "All tags" lists. Long, so only read while one of those is open.
    var allTagChips: [FilingOrder.TagChip] { tagRail(library: library) }

    /// The tags the person switched or typed here are always among them, on
    /// or off, whether or not the library has them yet.
    private func tagRail(library: [String]) -> [FilingOrder.TagChip] {
        let recent = topicID.map { catalog.recentTags($0, subtopic) } ?? []
        let mine = ledger.entries.filter { $0.touched || $0.origin == .existing }.map(\.tag)
        return FilingOrder.tagRail(on: ledger.on, suggested: ledger.suggested, recent: recent, library: library + mine)
    }

    var subtopicCount: Int { allSubtopics.count }
    var tagsOnCount: Int { ledger.on.count }

    /// What would be written now.
    var values: FilingValues {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // Typed into and emptied again, a field that started empty over a
        // made title gives that title back rather than the link's.
        let ownTitle = titleTouched && !(titleMadeFromPost && trimmedTitle.isEmpty)
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return FilingValues(
            topicID: topicID,
            subtopic: topicID == nil ? nil : subtopic,
            source: source,
            tags: ledger.on,
            tagsRemoved: ledger.removed,
            tagsEdited: tagsTouched ? true : baseline.tagsEdited,
            title: ownTitle ? (trimmedTitle.isEmpty ? Categorizer.fallbackTitle(for: input.url) : trimmedTitle)
                            : baseline.title,
            titleEdited: ownTitle ? true : baseline.titleEdited,
            note: trimmedNote,
            noteDate: trimmedNote.isEmpty ? nil : noteDate,
            questIDs: questIDs)
    }

    /// The toast after closing: "Saved to Fitness › Mobility" (a new save),
    /// "Filed to Fitness › Mobility" (editing), or "Saved to your library".
    var closingLine: String {
        guard let topicID else { return mode == .editing ? "Not filed" : "Saved to your library" }
        let name = QuickFileCopy.topicName(topicID)
        let path = subtopic.map { "\(name) › \($0)" } ?? name
        return (mode == .editing ? "Filed to " : "Saved to ") + path
    }

    /// The topics and subtopics changed elsewhere while the screen was up
    /// (the topic list can make new ones): the Subtopics rails are rebuilt
    /// from `catalog`, and `topics` replaced when given. Writes nothing.
    func refresh(catalog: QuickFileRefineSource, topics: [Topic]? = nil) {
        self.catalog = catalog
        if let topics { self.topics = topics }
        subOrder = RailOrder()
    }

    // MARK: The person's actions

    /// The wheel came to rest on `item` (wired to `wheel.onSettle`; views
    /// turn the wheel, never call this themselves). The person's change:
    /// `"user"`, the tags follow the topic, the subtopic is chosen by the
    /// rule above, and it is written.
    func settled(on item: WheelItem) {
        guard !isClosed else { return }
        changedByPerson = true
        let topic = item.topicID
        topicID = topic
        ledger.selectionChanged(to: topic)
        subtopic = nil   // the last topic's subtopic is not this one's
        subtopic = topic.flatMap { openingSubtopic(for: $0) }
        flush()
    }

    /// A subtopic chip. `nil` is no subtopic.
    func setSubtopic(_ name: String?) {
        guard !isClosed, let topicID else { return }
        let spelled = name.map { canonicalSub($0, in: topicID) }
        changedByPerson = true
        ledger.noteChange()
        subtopic = spelled
        subPicks[topicID] = .some(spelled)
        flush()
    }

    /// A tap on a subtopic chip: selects it, or clears it when it is the
    /// selected one.
    func tapSubtopic(_ name: String) {
        let same = subtopic?.caseInsensitiveCompare(name) == .orderedSame
        setSubtopic(same ? nil : name)
    }

    /// "+ Add “…” as a subtopic of Fitness": selects it, adding it first
    /// (and telling the host, `onNewSubtopic`) when the topic lacks it.
    func addSubtopic(_ raw: String) {
        guard !isClosed, let topicID else { return }
        let name = TaxonomyName.formatted(raw)
        guard !name.isEmpty else { return }
        if !allSubs(topicID).contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            addedSubs[topicID, default: []].append(name)
            onNewSubtopic(topicID, name)
        }
        setSubtopic(name)
    }

    /// "All topics": the pick spun to the top, with its subtopic, as if spun to.
    func pick(topicID id: String, subtopic sub: String? = nil) {
        guard !isClosed else { return }
        changedByPerson = true
        holdWrites = true
        if wheel.selection.item != .topic(id) { wheel.jump(to: .topic(id)) }
        if topicID != id { settled(on: .topic(id)) }
        holdWrites = false
        if let sub { setSubtopic(sub) } else { flush() }
    }

    /// A tag chip: on ↔ off; the tag is the person's from now on.
    func toggleTag(_ tag: String) {
        guard !isClosed else { return }
        ledger.toggle(tag)
        tagsTouched = true
        flush()
    }

    /// Return in the tag field (or the "+ Add #…" chip). The outcome's
    /// `message` is the line under the field; `.empty` closes it.
    @discardableResult
    func enterTag(_ raw: String) -> TagEntryOutcome {
        guard !isClosed else { return .empty }
        let outcome = ledger.enter(raw, library: Set(library))
        switch outcome {
        case .added(let tag):
            typedNew.removeAll { $0 == tag }
            typedNew.insert(tag, at: 0)
            tagsTouched = true
            flush()
        case .switchedOn:
            tagsTouched = true
            flush()
        case .alreadyOn, .empty:
            break
        }
        return outcome
    }

    /// The title field changed. Written after a pause in typing.
    func setTitle(_ text: String) {
        guard !isClosed, text != title else { return }
        title = text
        titleTouched = true
        ledger.noteChange()
        scheduleText()
    }

    /// The page's own title arrived: shown, unless the person has typed one.
    /// Not written from here (the host's preview write keeps it).
    func setFetchedTitle(_ text: String) {
        guard !isClosed, !titleTouched, !text.isEmpty else { return }
        if PostContent.isMadeFromPost(text) {
            titleMadeFromPost = true
            title = ""
            return
        }
        titleMadeFromPost = false
        title = text
    }

    /// The note box changed. Written after a pause in typing; empty removes
    /// the note.
    func setNote(_ text: String) {
        guard !isClosed, text != note else { return }
        note = text
        ledger.noteChange()
        scheduleText()
    }

    /// The note's date. Written at once.
    func setNoteDate(_ date: Date) {
        guard !isClosed, date != noteDate else { return }
        noteDate = date
        ledger.noteChange()
        flush()
    }

    /// Focus left the title or the note: written now.
    func commitText() {
        textTask?.cancel()
        textTask = nil
        flush()
    }

    /// A side quest chip (app only): on ↔ off. Written at once.
    func toggleQuest(_ id: String) {
        guard !isClosed else { return }
        if questIDs.contains(id) { questIDs.remove(id) } else { questIDs.insert(id) }
        ledger.noteChange()
        flush()
    }

    /// Taps the "AI suggests" chip: its topic spun to the top, its subtopic
    /// and its tags switched on. The person's choice.
    func applySuggestion() {
        guard !isClosed, let suggestion = aiSuggestion else { return }
        holdWrites = true
        if wheel.selection.item != .topic(suggestion.topicID) { wheel.jump(to: .topic(suggestion.topicID)) }
        if topicID != suggestion.topicID { settled(on: .topic(suggestion.topicID)) }
        for tag in suggestion.tags where !ledger.isOn(tag) {
            ledger.toggle(tag)
            tagsTouched = true
        }
        holdWrites = false
        lateAI = nil
        setSubtopic(suggestion.subtopic)
    }

    // MARK: Late answers

    /// The page, the on-screen text or the model has answered: `ranking` is
    /// the new ranking, `ai` the model's answer (nil for the page alone),
    /// `tags` the post's own tags it brought (the AI's), `byTopic` the
    /// Categorizer's tags for every topic over the new words, and `input`
    /// what was ranked.
    ///
    /// While nothing has been changed (no touch on the wheel, no change in
    /// `ledger.anyChange`), the wheel re-deals with the new guess at the top,
    /// its subtopic about the post and its tags follow, and it is written as
    /// the app's guess. After any change nothing moves: the tags are offered
    /// (✨, off) and the AI's answer becomes the chip. Editing never re-deals.
    func applyLate(
        ranking: FilingRanking,
        ai: Categorizer.Suggestion? = nil,
        tags: [String] = [],
        byTopic: [String: [String]] = [:],
        input: FilingInput? = nil
    ) {
        guard !isClosed else { return }
        if let input { self.input = input }
        if let ai { self.ai = ai }
        postSubs = FilingOrder.postSubtopics(input: self.input, memory: memory, ai: self.ai,
                                             taxonomyOrder: order, now: rankedAt)
        if let ai, let id = ai.categoryID, topics.contains(where: { $0.id == id }) {
            lateAI = Suggestion(topicID: id, subtopic: ai.subcategory.map { canonicalSub($0, in: id) },
                                tags: (ai.tags + tags).compactMap(QuickFileRefine.cleanTag))
        }
        let untouched = mode != .editing && !wheel.touched && !ledger.anyChange && !changedByPerson
        if untouched {
            wheel.redeal(QuickFileWheelList.make(ranking: ranking, memory: memory, topics: topics))
            guess = QuickFileWheelList.guess(in: ranking)
            let top = wheel.selection.item.topicID
            topicID = top
            ledger.selectionChanged(to: top, byPerson: false)
            ledger.offer(tags, origin: .post)
            ledger.offer(byTopic: byTopic)
            subtopic = nil
            subtopic = top.flatMap { openingSubtopic(for: $0) }
        } else {
            ledger.offer(tags, origin: .post)
            ledger.offer(byTopic: byTopic)
        }
        flush()
    }

    // MARK: Closing

    /// Done: what is shown is the person's filing (`"user"` when a topic is
    /// set). Returns the toast's line. Undo stays available.
    @discardableResult
    func done() -> String {
        if !isClosed {
            confirmed = true
            close()
        }
        return closingLine
    }

    /// Swiped away: what is shown is written; an untouched guess stays the
    /// app's. Returns the toast's line.
    @discardableResult
    func dismissed() -> String {
        if !isClosed { close() }
        return closingLine
    }

    /// The save was removed ("Remove this save"): nothing more is written.
    func stop() {
        textTask?.cancel()
        textTask = nil
        isClosed = true
    }

    /// The toast's Undo: everything this screen changed goes back, or the
    /// save it created is removed. Once.
    func undo() {
        guard !isUndone else { return }
        stop()
        isUndone = true
        writer.restore(baseline, removeSave: createdHere)
        lastWritten = baseline
    }

    /// Writes `values` unless they equal the last pass. Views never need it;
    /// it is how every rule above writes.
    func flush() {
        guard !isClosed, !holdWrites else { return }
        let next = values
        guard next != lastWritten else { return }
        lastWritten = next
        writer.write(next)
    }

    // MARK: Private

    private func close() {
        textTask?.cancel()
        textTask = nil
        flush()
        isClosed = true
    }

    private var source: String? {
        guard let topicID else {
            // Not filed stays not filed: never the person's.
            return baseline.topicID == nil ? baseline.source : "automatic"
        }
        if changedByPerson || confirmed { return "user" }
        if topicID == baseline.topicID, subtopic == baseline.subtopic { return baseline.source }
        return "automatic"
    }

    private func scheduleText() {
        textTask?.cancel()
        let pause = textPause
        textTask = Task { [weak self] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            self?.commitText()
        }
    }

    private func openingSubtopic(for topic: String) -> String? {
        if let picked = subPicks[topic] { return picked }
        if let pin, pin.topicID == topic { return pin.subtopic }
        let rail = FilingOrder.subtopicRail(all: allSubs(topic), evidence: postSubs[topic] ?? [],
                                            used: catalog.used(topic))
        return FilingOrder.preselectedSubtopic(rail)
    }

    /// The catalog's subtopics of `topic` (built-in and yours), plus any
    /// added on this screen, plus the save's own subtopic and the selected
    /// one when the catalog doesn't list them (a custom one from another
    /// device, an old filing, or one made in the topic list), so the
    /// selected subtopic always has a chip to show selected, in every mode.
    private func allSubs(_ topic: String) -> [String] {
        let base = catalog.subs(topic)
        var extra = addedSubs[topic] ?? []
        if let pin, pin.topicID == topic, let own = pin.subtopic {
            extra.append(own)
        }
        if topicID == topic, let subtopic {
            extra.append(subtopic)
        }
        extra.removeAll { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var added: [String] = []
        for name in extra where !(base + added).contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            added.append(name)
        }
        return added.isEmpty ? base : TopicPickerQuery.alphabetical(base + added)
    }

    private func canonicalSub(_ name: String, in topic: String) -> String {
        allSubs(topic).first { $0.caseInsensitiveCompare(name) == .orderedSame } ?? name
    }

    /// The post's hashtags and the AI's tags as `.post`, then the
    /// Categorizer's tags for every topic as `.guesser`.
    private static func offerPostTags(_ ledger: inout TagLedger, input: FilingInput,
                                      ai: Categorizer.Suggestion?, switchOn: Bool) {
        ledger.offer(Categorizer.postHashtags(title: input.title, text: input.text, description: input.description),
                     origin: .post, switchOn: switchOn)
        if let ai { ledger.offer(ai.tags, origin: .post, switchOn: switchOn) }
        ledger.offer(byTopic: Categorizer.tagsByTopic(url: input.url, title: input.title, text: input.text,
                                                      description: input.description, author: input.author),
                     switchOn: switchOn)
    }

    /// A topic's subtopics as the app's picker lists them, from a snapshot's
    /// custom subtopics (`MergedTaxonomy.subs` without SwiftData).
    static func subs(of topicID: String, custom: [String: [String]]) -> [String] {
        guard let topic = Taxonomy.category(id: topicID) else {
            return TopicPickerQuery.alphabetical(custom[topicID] ?? [])
        }
        let yours = (custom[topicID] ?? []).filter { name in
            !topic.subs.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
        }
        return TopicPickerQuery.alphabetical(topic.subs + yours)
    }
}
