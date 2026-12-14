import Foundation

/// The Share Extension's filing screen as plain logic, so the extension's
/// controller and the app's DEBUG harness run exactly the same thing.
///
/// Tap 1 has already happened by the time this exists: `saved` is the draft
/// the extension enqueued, at once and without waiting on anything. From
/// there it is a thin host around `FilingState.sharing` with an
/// `InboxFilingWriter`:
///
/// - The ranking comes from the snapshot the app leaves in the App Group
///   (`FilingSnapshot`), never from SwiftData or OCR. The state writes its
///   opening values (the wheel's guess) as it is built.
/// - Every change on the screen rewrites the same inbox file (`Store.enqueue`
///   names it after the link's identity), so the inbox only ever holds what
///   the screen shows.
/// - Signed in, `enrich` reads the page and asks the model while the screen
///   is up. The page goes under the screen's values (`writer.rebase`) and
///   re-ranks (`state.applyLate`); the model's answer re-ranks again. While
///   the person has changed nothing a late answer re-deals the wheel; after
///   a change it only becomes the "✨ AI suggests" chip.
/// - Nothing closes by itself. Done (`done()`) makes the filing the
///   person's; a swipe (`close()`) keeps what is shown and leaves an
///   untouched guess the app's.
@MainActor
final class QuickFileShareSession {
    let saved: BookmarkDraft
    let writer: InboxFilingWriter
    let state: FilingState
    /// What was ranked: the share's own words, then the page's.
    private(set) var input: FilingInput
    /// A tag half-typed in the tag field, kept up to date by the view, so a
    /// sheet swiped away mid-word still keeps it.
    var draftTag = ""
    private let memory: FilingMemory
    private let order: [String]
    private let customSubs: [String: [String]]
    /// Every ranking on this sheet is made as of this moment, so a re-deal
    /// only ever reflects what arrived.
    private let rankedAt: Date
    private var enriching: Task<Void, Never>?

    init(saved: BookmarkDraft, snapshot: FilingSnapshot?, now: Date = .now,
         enqueue: @escaping (BookmarkDraft) throws -> Void) {
        let writer = InboxFilingWriter(saved: saved, enqueue: enqueue)
        // Installs your topics into `Taxonomy` before anything reads it.
        let state = FilingState.sharing(saved: saved, snapshot: snapshot, writer: writer, now: now)
        self.saved = saved
        self.writer = writer
        self.state = state
        self.input = state.input
        self.memory = snapshot?.memory ?? .empty
        // The order `FilingState.sharing` ranks in: built-ins, then yours.
        self.order = Taxonomy.all.map(\.id)
            + (snapshot?.customTopics ?? []).map(\.id).sorted { FilingParity.less($0, $1) }
        self.customSubs = snapshot?.customSubs ?? [:]
        self.rankedAt = now
    }

    /// The sheet has gone (Done or a swipe). Nothing more is written.
    var closed: Bool { state.isClosed }

    /// "TikTok · @kaylawalks", or the site for a web page.
    var platformName: String {
        let platform = saved.platform ?? Platform.detect(from: saved.url)
        if platform == .web { return FilingKeys.domain(url: saved.url) ?? platform.name }
        guard let creator = FilingKeys.creatorLabel(author: saved.author, url: saved.url) else { return platform.name }
        return "\(platform.name) · \(creator)"
    }

    /// A topic's subtopics as the app's picker lists them (built-in and
    /// yours, A–Z), for "All topics".
    func subs(for topic: Topic) -> [String] {
        FilingState.subs(of: topic.id, custom: customSubs)
    }

    // MARK: Closing

    /// Done: a tag still in the field is entered, then the filing is the
    /// person's. Returns the closing line.
    @discardableResult
    func done() -> String {
        enterDraftTag()
        let line = state.done()
        stopEnriching()
        return line
    }

    /// Swiped away (or the host took the screen back): a tag still in the
    /// field is kept, what is shown is written, and an untouched guess stays
    /// the app's. Then nothing more is asked or written.
    func close() {
        guard !closed else { return stopEnriching() }
        enterDraftTag()
        state.dismissed()
        stopEnriching()
    }

    private func enterDraftTag() {
        guard !closed, !draftTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        state.enterTag(draftTag)
        draftTag = ""
    }

    private func stopEnriching() {
        enriching?.cancel()
    }

    // MARK: Late answers

    /// Starts `enrich` behind the screen, once, when there is someone to ask
    /// as (`SessionKeychain.caller`). Closing stops it.
    func startEnriching(with caller: Supabase.Caller?) {
        guard let caller, enriching == nil, !closed else { return }
        enriching = Task { await enrich(caller: caller) }
    }

    /// Behind the screen, signed in: the page (`read`, at most 2.5 seconds),
    /// then, whenever the post has words of its own, the model (`judge`, at
    /// most 6.5 seconds), however sure the ranking already is.
    ///
    /// The page's findings go under the screen's values at once
    /// (`writer.rebase`), unsettled, and re-rank (`state.applyLate`, with the
    /// new words' tags by topic); its title shows in the Title field unless
    /// the person typed one. The model's answer re-ranks again, offers its
    /// tags, and settles the save (`previewFetched`), even when the page ran
    /// out of time, so `PreviewFetcher` doesn't ask again as soon as the app
    /// opens. A page that leaves the ranking sure with nothing for the model
    /// to read settles it alone. A question the sheet closes on leaves the
    /// save unsettled, for `PreviewFetcher`. No network with no server
    /// configured; signed out, there is no one to call this as.
    func enrich(
        caller: Supabase.Caller,
        read: @Sendable (URL) async -> LinkPreview.Result? = {
            await LinkPreview.fetch(for: $0, within: .milliseconds(2500))
        },
        judge: @Sendable (SmartCategorizer.Context, Supabase.Caller) async -> Categorizer.Suggestion? = {
            await SmartCategorizer.suggest($0, caller: $1, within: .milliseconds(6500))
        }
    ) async {
        guard Supabase.isConfigured, !closed else { return }

        let page = await read(saved.url)
        guard !closed else { return }
        if let page {
            var next = Self.reading(page, into: writer.base)
            input = FilingInput(url: saved.url, title: next.title, text: saved.text,
                                description: page.description, author: next.author, ocrText: nil)
            let ranking = rank()
            // Nothing for the model to read, and sure without it: settled.
            let settled = !Self.hasWords(input) && ranking.evidence == .strong
            next.previewFetched = settled
            writer.rebase(next)
            state.applyLate(ranking: ranking, byTopic: tagsByTopic(), input: input)
            if next.title != saved.title { state.setFetchedTitle(next.title) }
            if settled { return }
        }

        guard !closed, Self.hasWords(input) else { return }
        let request = SmartCategorizer.Context(url: input.url, title: input.title, author: input.author,
                                               text: input.text, description: input.description)
        let answer = await judge(request, caller)
        guard let answer, !closed else { return }
        state.applyLate(ranking: rank(ai: answer), ai: answer, tags: answer.tags)
        var next = writer.base
        next.previewFetched = true
        writer.rebase(next)
    }

    private func rank(ai: Categorizer.Suggestion? = nil) -> FilingRanking {
        FilingSuggest.rank(input, memory: memory, ai: ai, taxonomyOrder: order, now: rankedAt)
    }

    private func tagsByTopic() -> [String: [String]] {
        Categorizer.tagsByTopic(url: input.url, title: input.title, text: input.text,
                                description: input.description, author: input.author)
    }

    // MARK: Rules

    /// Words someone wrote about the post (a caption, a post, the page's own
    /// title or description), not just a title made from the link. Instagram
    /// usually has none: a bare link, and a login wall where the page is.
    private static func hasWords(_ input: FilingInput) -> Bool {
        (!Categorizer.isDerivedTitle(input.title, for: input.url) && !Platform.isSiteName(input.title))
            || SavedContent.excerpt(input.text) != nil
            || SavedContent.excerpt(input.description) != nil
    }

    /// The page's findings on `draft`, by the rules the Add sheet's
    /// `writePreview` saves them under (`Store.save`'s merge): a fetched
    /// title replaces only one made from the link, a real creator only a
    /// placeholder. Marked as read; `enrich` decides whether it is settled.
    private static func reading(_ page: LinkPreview.Result, into draft: BookmarkDraft) -> BookmarkDraft {
        var draft = draft
        let platform = draft.platform ?? Platform.detect(from: draft.url)
        if let title = page.title, !title.isEmpty, draft.titleEdited != true,
           Categorizer.isDerivedTitle(draft.title, for: draft.url) {
            draft.title = title
        }
        if let author = page.author,
           !Bookmark.isPlaceholderAuthor(author, url: draft.url, platform: platform),
           Bookmark.isPlaceholderAuthor(draft.author, url: draft.url, platform: platform) {
            draft.author = author
        }
        if let text = SavedContent.excerpt(page.description) { draft.text = text }
        if let seconds = page.durationSeconds { draft.durationSeconds = seconds }
        if let image = page.imageURL { draft.imageURLString = image.absoluteString }
        if let posted = page.publishedAt { draft.postedAt = posted }
        draft.previewFetched = true
        return draft
    }
}
