import Foundation
import SwiftData

extension FilingValues {
    /// A save as the filing screen reads it: the baseline Undo puts back.
    /// `questIDs` are the side quests holding it (`FilingHost.questIDs`).
    init(bookmark: Bookmark, questIDs: Set<String>) {
        let note = (bookmark.noteText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(topicID: bookmark.categoryID, subtopic: bookmark.subcategory, source: bookmark.filingSource,
                  tags: bookmark.tags, tagsRemoved: [], tagsEdited: bookmark.tagsEdited,
                  title: bookmark.title, titleEdited: bookmark.titleEdited,
                  note: note, noteDate: note.isEmpty ? nil : bookmark.noteDate, questIDs: questIDs)
    }
}

/// The app's writer: straight onto the `Bookmark`, then `touch()`, save, and
/// a snapshot for the Share Extension. Side quests are attached and detached
/// on their `Mission`s.
///
/// It writes only what changed since its last pass (starting from the save
/// as the screen opened on it), so a field the screen didn't change (a title
/// the page filled in meanwhile, say) is never put back, and a pass that
/// changes nothing writes nothing.
@MainActor
final class BookmarkFilingWriter: FilingWriter {
    let bookmark: Bookmark
    private let context: ModelContext
    private var last: FilingValues
    /// The save as it was when this writer was made.
    let baseline: FilingValues

    init(bookmark: Bookmark, context: ModelContext) {
        self.bookmark = bookmark
        self.context = context
        let start = FilingValues(bookmark: bookmark, questIDs: FilingHost.questIDs(for: bookmark, in: context))
        self.baseline = start
        self.last = start
    }

    @discardableResult
    func write(_ values: FilingValues) -> Bool {
        guard bookmark.deletedAt == nil else { return false }
        let bork = bookmark
        var changed = false
        func set<T: Equatable>(_ path: ReferenceWritableKeyPath<Bookmark, T>, _ value: T) {
            guard bork[keyPath: path] != value else { return }
            bork[keyPath: path] = value
            changed = true
        }
        if values.topicID != last.topicID || values.subtopic != last.subtopic || values.source != last.source {
            set(\.categoryID, values.topicID)
            set(\.subcategory, values.subtopic)
            set(\.filingSource, values.source)
        }
        if Set(values.tags) != Set(last.tags) || values.tagsEdited != last.tagsEdited {
            if Set(bork.tags) != Set(values.tags) { set(\.tags, values.tags) }
            if values.tagsEdited == true { set(\.tagsEdited, true) }
        }
        if values.title != last.title || values.titleEdited != last.titleEdited {
            // A post whose words live only in its title keeps them.
            if let words = PostContent.wordsToKeep(replacingTitle: bork.title, with: values.title, text: bork.text) {
                set(\.text, Optional(words))
            }
            set(\.title, values.title)
            if values.titleEdited == true { set(\.titleEdited, true) }
        }
        if values.note != last.note || values.noteDate != last.noteDate {
            set(\.noteText, values.note.isEmpty ? nil : values.note)
            set(\.noteDate, values.note.isEmpty ? nil : values.noteDate)
        }
        let quests = moveQuests(from: last.questIDs, to: values.questIDs)
        last = values
        guard changed || quests else { return false }
        if changed { bork.touch() }
        try? context.save()
        QuickFileBridge.scheduleSnapshot(context: context)
        return true
    }

    func restore(_ baseline: FilingValues, removeSave: Bool) {
        let bork = bookmark
        moveQuests(from: last.questIDs, to: removeSave ? [] : baseline.questIDs)
        if removeSave {
            // A tombstone, like any delete, so pasting the link again starts over.
            bork.deletedAt = .now
        } else {
            bork.categoryID = baseline.topicID
            bork.subcategory = baseline.subtopic
            bork.filingSource = baseline.source
            bork.tags = baseline.tags
            bork.tagsEdited = baseline.tagsEdited
            bork.title = baseline.title
            bork.titleEdited = baseline.titleEdited
            bork.noteText = baseline.note.isEmpty ? nil : baseline.note
            bork.noteDate = baseline.noteDate
        }
        bork.touch()
        try? context.save()
        QuickFileBridge.scheduleSnapshot(context: context)
        last = baseline
    }

    /// Attaches and detaches this save so the quests holding it are `new`.
    @discardableResult
    private func moveQuests(from old: Set<String>, to new: Set<String>) -> Bool {
        guard old != new else { return false }
        let id = bookmark.id
        for mission in FilingHost.missions(in: context) {
            let wanted = new.contains(mission.id)
            if wanted, !mission.contains(id) { mission.attach(id) }
            if !wanted, old.contains(mission.id), mission.contains(id) { mission.detach(id) }
        }
        return true
    }
}

/// Builds the filing screen's state in the app, from the library.
@MainActor
enum FilingHost {

    /// Live side quests (not deleted).
    static func missions(in context: ModelContext) -> [Mission] {
        let live = FetchDescriptor<Mission>(predicate: #Predicate { $0.deletedAt == nil })
        return (try? context.fetch(live)) ?? []
    }

    /// The side quests holding `bookmark`.
    static func questIDs(for bookmark: Bookmark, in context: ModelContext) -> Set<String> {
        Set(missions(in: context).filter { $0.contains(bookmark.id) }.map(\.id))
    }

    /// Every topic the wheel may hold: the built-ins, then yours A–Z.
    static func topics(custom: [CustomTopic]) -> [Topic] {
        MergedTaxonomy(topics: custom).allTopics
    }

    /// Where the rails' lists come from: every subtopic (built-in and yours),
    /// your most-used ones per topic, and recent tags per filing.
    static func catalog(bookmarks: [Bookmark], customTopics: [CustomTopic],
                        customSubtopics: [CustomSubtopic]) -> QuickFileRefineSource {
        let merged = MergedTaxonomy(topics: customTopics, subtopics: customSubtopics)
        let uses: [QuickFileRefine.Use] = bookmarks.compactMap { bork in
            guard bork.deletedAt == nil, bork.filingSource == "user", let id = bork.categoryID else { return nil }
            return QuickFileRefine.Use(categoryID: id, subcategory: bork.subcategory, at: bork.updatedAt)
        }
        let used = QuickFileRefine.subUse(uses)
        let items = bookmarks.filter { $0.deletedAt == nil }.map {
            TagRecency.Item(categoryID: $0.categoryID, subcategory: $0.subcategory, tags: $0.tags, at: $0.updatedAt)
        }
        return QuickFileRefineSource(
            subs: { id in merged.topic(id: id).map { merged.subs(for: $0) } ?? [] },
            used: { used[$0] ?? [] },
            recentTags: { TagRecency.suggestions(in: items, categoryID: $0, subcategory: $1, limit: 12) })
    }

    /// Every tag in your library, A–Z.
    static func library(_ bookmarks: [Bookmark]) -> [String] {
        FilingOrder.tagLibrary(bookmarks.filter { $0.deletedAt == nil }.map(\.tags))
    }

    /// The Add sheet, right after tap 1 wrote (or re-saved) `bookmark`.
    /// `input` and `ranking` are the ones tap 1 used (`ranking` with the
    /// save's own filing pinned when it was a re-save); `createdHere` makes
    /// Undo remove the save. Writes the opening values at once.
    static func adding(
        _ bookmark: Bookmark,
        createdHere: Bool,
        input: FilingInput,
        ranking: FilingRanking,
        memory: FilingMemory,
        ai: Categorizer.Suggestion? = nil,
        bookmarks: [Bookmark],
        customTopics: [CustomTopic],
        customSubtopics: [CustomSubtopic],
        context: ModelContext
    ) -> FilingState {
        let writer = BookmarkFilingWriter(bookmark: bookmark, context: context)
        let state = FilingState.adding(
            record: writer.baseline, createdHere: createdHere, input: input, ranking: ranking,
            memory: memory, ai: ai, order: QuickFileBridge.taxonomyOrder(customIDs: customTopics.map(\.id)),
            topics: topics(custom: customTopics),
            catalog: catalog(bookmarks: bookmarks, customTopics: customTopics, customSubtopics: customSubtopics),
            library: library(bookmarks), writer: writer)
        keepSubtopics(state, context: context)
        return state
    }

    /// "Edit save" for `bookmark`: ranked from what the save says (no pin,
    /// so the guess can differ from its filing; the model is not asked).
    static func editing(
        _ bookmark: Bookmark,
        bookmarks: [Bookmark],
        customTopics: [CustomTopic],
        customSubtopics: [CustomSubtopic],
        context: ModelContext
    ) -> FilingState {
        let writer = BookmarkFilingWriter(bookmark: bookmark, context: context)
        let order = QuickFileBridge.taxonomyOrder(customIDs: customTopics.map(\.id))
        let memory = QuickFileBridge.memory(bookmarks)
        let input = QuickFileBridge.input(for: bookmark, ocr: nil)
        let ranking = FilingSuggest.rank(input, memory: memory, taxonomyOrder: order)
        let state = FilingState.editing(
            record: writer.baseline, input: input, ranking: ranking, memory: memory, order: order,
            topics: topics(custom: customTopics),
            catalog: catalog(bookmarks: bookmarks, customTopics: customTopics, customSubtopics: customSubtopics),
            library: library(bookmarks), writer: writer)
        keepSubtopics(state, context: context)
        return state
    }

    /// After the topic list ("All topics") closes, confirmed or not, and
    /// before its pick is applied: the screen learns the topics and
    /// subtopics made there. Read live from `context`, not from a view's
    /// `@Query` arrays, which may not have caught up yet.
    static func refresh(_ state: FilingState, context: ModelContext) {
        let topicsNow = (try? context.fetch(FetchDescriptor<CustomTopic>(
            predicate: #Predicate { $0.deletedAt == nil }))) ?? []
        let subsNow = (try? context.fetch(FetchDescriptor<CustomSubtopic>(
            predicate: #Predicate { $0.deletedAt == nil }))) ?? []
        let bookmarks = (try? context.fetch(FetchDescriptor<Bookmark>(
            predicate: #Predicate { $0.deletedAt == nil }))) ?? []
        state.refresh(
            catalog: catalog(bookmarks: bookmarks, customTopics: topicsNow, customSubtopics: subsNow),
            topics: topics(custom: topicsNow))
    }

    /// "+ Add “…” as a subtopic" keeps a `CustomSubtopic`, as the topic
    /// picker does.
    private static func keepSubtopics(_ state: FilingState, context: ModelContext) {
        state.onNewSubtopic = { topicID, name in
            context.insert(CustomSubtopic(categoryID: topicID, name: name))
            try? context.save()
        }
    }
}
