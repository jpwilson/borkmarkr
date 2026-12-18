import Foundation

extension FilingValues {
    /// What a draft says, as the filing screen reads it (the Share
    /// Extension's baseline). No side quests there.
    init(draft: BookmarkDraft) {
        let note = (draft.noteText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(topicID: draft.categoryID, subtopic: draft.subcategory,
                  source: draft.filingSource ?? "automatic",
                  tags: draft.tags, tagsRemoved: draft.tagsRemoved ?? [],
                  tagsEdited: draft.tagsEdited, title: draft.title, titleEdited: draft.titleEdited,
                  note: note, noteDate: note.isEmpty ? nil : draft.noteDate, questIDs: [])
    }
}

/// The Share Extension's writer: every pass rewrites the one inbox file for
/// this link (`Store.enqueue` names it after the link's identity), composed
/// whole from `base` (what tap 1 enqueued, plus whatever the page added,
/// `rebase`) and the screen's values, as `QuickFileShareSession.current()`
/// does today:
///
/// - the topic and subtopic, with `filingSource` (`"user"` wins over any
///   guess in `Store.save`; `"automatic"` with no topic leaves an existing
///   save's filing alone, and a new save unfiled);
/// - `tags` = the ledger's `on`, `tagsRemoved` = its `removed` (the extension
///   can't see an existing save's own tags; `Store.save` takes these off
///   whether or not `tagsEdited` is set), `tagsEdited` only once the person
///   touched a tag;
/// - the title, with `titleEdited`, only once the person changed it;
/// - `noteText` / `noteDate` when the box has text. An empty box sends nil,
///   which can't remove an older note on a re-shared save (the inbox
///   carries no "remove"); a new save simply has none.
///
/// A pass whose draft equals the last one written is skipped.
@MainActor
final class InboxFilingWriter: FilingWriter {
    /// What stays under the screen's values: tap 1's draft, then the page's.
    private(set) var base: BookmarkDraft
    /// The last draft enqueued.
    private(set) var written: BookmarkDraft
    private let baseline: FilingValues
    private var values: FilingValues?
    private let enqueue: (BookmarkDraft) throws -> Void

    /// `saved` is the draft tap 1 already enqueued.
    init(saved: BookmarkDraft, enqueue: @escaping (BookmarkDraft) throws -> Void = { try Store.enqueue($0) }) {
        self.base = saved
        self.written = saved
        self.baseline = FilingValues(draft: saved)
        self.enqueue = enqueue
    }

    @discardableResult
    func write(_ values: FilingValues) -> Bool {
        self.values = values
        return send(compose(values))
    }

    /// The extension has no Undo this round (DESIGN, plan B §8). Writes the
    /// draft as tap 1 left it; it can't remove a save.
    func restore(_ baseline: FilingValues, removeSave: Bool) {
        values = nil
        send(base)
    }

    /// What stays changed underneath (the page was read): rewrites the file
    /// with the screen's values over it.
    func rebase(_ draft: BookmarkDraft) {
        base = draft
        if let values { send(compose(values)) } else { send(draft) }
    }

    /// The draft for `values` over `base`.
    func compose(_ values: FilingValues) -> BookmarkDraft {
        var draft = base
        draft.categoryID = values.topicID
        draft.subcategory = values.topicID == nil ? nil : values.subtopic
        draft.filingSource = values.source ?? "automatic"
        draft.tags = values.tags
        draft.tagsRemoved = values.tagsRemoved.isEmpty ? nil : values.tagsRemoved
        if values.tagsEdited == true { draft.tagsEdited = true }
        if values.title != baseline.title || (values.titleEdited == true && baseline.titleEdited != true) {
            // A post whose words live only in its title keeps them.
            if let words = PostContent.wordsToKeep(replacingTitle: base.title, with: values.title, text: base.text) {
                draft.text = words
            }
            draft.title = values.title
            draft.titleEdited = true
        }
        draft.noteText = values.note.isEmpty ? nil : values.note
        draft.noteDate = values.note.isEmpty ? nil : values.noteDate
        return draft
    }

    @discardableResult
    private func send(_ draft: BookmarkDraft) -> Bool {
        guard !Self.same(written, draft) else { return false }
        try? enqueue(draft)
        written = draft
        return true
    }

    private static func same(_ a: BookmarkDraft, _ b: BookmarkDraft) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let left = try? encoder.encode(a), let right = try? encoder.encode(b) else { return false }
        return left == right
    }
}
