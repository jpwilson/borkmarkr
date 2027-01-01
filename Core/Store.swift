import CryptoKit
import Foundation
import SwiftData

/// Persistence.
///
/// **Engineering deviation from the handoff.** The obvious design — and what v1
/// did — is to let the Share Extension open the same SwiftData container as the
/// app and write straight into it. That works right up until both processes are
/// alive at once (the app in the background, the extension launched from
/// Instagram), where two independent writers on one SQLite store risks
/// corruption and lost writes. Core Data's multi-process story has always been
/// fragile and SwiftData inherits it.
///
/// So the extension never touches the database. It appends a small JSON file to
/// an **inbox** directory in the App Group, then exits. The app drains that
/// inbox on launch and on foreground. Single writer, atomic file writes, no
/// coordination needed, and a crash mid-save loses at most one pending item —
/// which is still sitting in the inbox to be picked up next launch.
enum Store {
    static let appGroupID = "group.com.jpwilson.borkmarkr"

    @MainActor
    static let shared: ModelContainer = make()

    static func make() -> ModelContainer {
        let schema = Schema([Bookmark.self, BookmarkCollection.self, Mission.self, CustomSubtopic.self, CustomTopic.self, OpenSignal.self])

        if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) != nil {
            let config = ModelConfiguration(schema: schema, groupContainer: .identifier(appGroupID))
            if let container = try? ModelContainer(for: schema, configurations: config) {
                return container
            }
        }

        // No App Group yet (fresh clone, signing not set up) — still run, so the
        // app is usable in the Simulator. Shared saves just won't arrive.
        let local = ModelConfiguration(schema: schema)
        do {
            return try ModelContainer(for: schema, configurations: local)
        } catch {
            fatalError("Could not open the bookmarker store: \(error)")
        }
    }

    // MARK: - Writing

    /// Insert-or-update. Re-saving a link you already have enriches it in place
    /// rather than creating a second copy.
    @discardableResult
    static func save(_ draft: BookmarkDraft, in context: ModelContext) throws -> Bookmark {
        let id = Bookmark.stableID(for: draft.url)
        var descriptor = FetchDescriptor<Bookmark>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1

        if let existing = try context.fetch(descriptor).first {
            if !draft.title.isEmpty && (draft.titleEdited == true ||
                (existing.titleEdited != true && (existing.title.isEmpty || existing.title == Categorizer.fallbackTitle(for: draft.url)))) { existing.title = draft.title }
            // Sharing the same reel again must not swap a creator we learned
            // for the host the share sheet stands in with.
            if let author = draft.author,
               !Bookmark.isPlaceholderAuthor(author, url: draft.url, platform: existing.platform)
                || Bookmark.isPlaceholderAuthor(existing.author, url: draft.url, platform: existing.platform) {
                existing.author = author
            }
            if draft.filingSource == "user" || (existing.filingSource == "automatic" && draft.categoryID != nil) {
                existing.categoryID = draft.categoryID; existing.subcategory = draft.subcategory
                existing.filingSource = draft.filingSource ?? "automatic"
            }
            // From the share sheet's filing screen, which can't see the bork's
            // own tags: yours stay, less the ones turned off there.
            if draft.tagsEdited == true, let removed = draft.tagsRemoved {
                existing.tags = Array(Set(existing.tags + draft.tags).subtracting(removed)).sorted()
                existing.tagsEdited = true
            } else if draft.tagsEdited == true { existing.tags = draft.tags; existing.tagsEdited = true }
            else {
                var tags = existing.tags
                if existing.tagsEdited == false && !draft.tags.isEmpty {
                    tags = Array(Set(tags + draft.tags)).sorted()
                }
                // Tags the filing screen switched off by itself (an automatic
                // tag of a topic no longer selected) come off even though the
                // person never touched a tag (`TagLedger.removed`).
                if let removed = draft.tagsRemoved, !removed.isEmpty {
                    let off = Set(removed)
                    tags = tags.filter { !off.contains($0) }
                }
                if tags != existing.tags { existing.tags = tags }
            }
            if let text = draft.text { existing.text = text }
            if draft.titleEdited == true { existing.titleEdited = true }
            if let duration = draft.durationSeconds { existing.durationSeconds = duration }
            if let note = draft.noteText { existing.noteText = note; existing.noteDate = draft.noteDate }
            existing.imageURLString = PostContent.keptImage(current: existing.imageURLString,
                                                            incoming: draft.imageURLString)
            if let posted = draft.postedAt { existing.postedAt = posted }
            if draft.previewFetched {
                existing.previewFetchedAt = .now
                existing.publishedDateChecked = true
            }
            existing.deletedAt = nil
            if draft.isUnread { existing.isUnread = true }
            existing.touch()
            try context.save()
            return existing
        }

        let bookmark = Bookmark(
            url: draft.url, title: draft.title, author: draft.author,
            platform: draft.platform, kind: draft.kind,
            categoryID: draft.categoryID, subcategory: draft.subcategory,
            tags: draft.tags.filter { !(draft.tagsRemoved ?? []).contains($0) },
            text: draft.text, durationSeconds: draft.durationSeconds,
            noteText: draft.noteText, noteDate: draft.noteDate,
            isUnread: draft.isUnread
        )
        bookmark.imageURLString = draft.imageURLString
        bookmark.filingSource = draft.filingSource ?? "automatic"
        bookmark.tagsEdited = draft.tagsEdited ?? false
        bookmark.titleEdited = draft.titleEdited ?? false
        bookmark.postedAt = draft.postedAt
        if draft.previewFetched {
            bookmark.previewFetchedAt = .now
            bookmark.publishedDateChecked = true
        }
        bookmark.rebuildSearchBlob()
        context.insert(bookmark)
        try context.save()
        return bookmark
    }

    // MARK: - Share Extension inbox

    private static var inboxURL: URL? {
        guard let container = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupID) else { return nil }
        return container.appendingPathComponent("inbox", isDirectory: true)
    }

    /// Called by the Share Extension. Writes atomically and returns quickly —
    /// extensions are memory-capped (~120MB) and killed without ceremony, so
    /// this does the least work possible.
    static func enqueue(_ draft: BookmarkDraft) throws {
        guard let inboxURL else { throw StoreError.noAppGroup }
        try FileManager.default.createDirectory(at: inboxURL, withIntermediateDirectories: true)

        // Name by a digest of the stable ID so the same link shared twice
        // before a drain overwrites rather than queuing twice. A digest, not
        // `hashValue`: Swift seeds its hasher per process and every share is a
        // new process, so the old name was different every time and the
        // overwrite it promised never happened — the app then counted one
        // link as "2 new saves".
        let stableID = Bookmark.stableID(for: draft.url)
        let digest = SHA256.hash(data: Data(stableID.utf8)).prefix(8)
        let name = digest.map { String(format: "%02x", $0) }.joined() + ".json"
        let data = try JSONEncoder().encode(draft)
        try data.write(to: inboxURL.appendingPathComponent(name), options: .atomic)
    }

    /// What one drain did. `saved` counts new borks; `waiting` is the subset
    /// of them that arrived over the signed-out limit and is being held
    /// (`SaveLimit`). `alreadyHad` counts shares of links already in the
    /// library — updated in place, not new, and announced as such: "1 new
    /// save" with nothing new at the top of the Library read as a bug.
    struct Drain {
        var saved = 0
        var waiting = 0
        var alreadyHad = 0
        /// What `Usage` counts about each, at the time it was shared.
        var events: [(event: UsageEvent, at: Date)] = []
    }

    /// Called by the app on launch and foreground. Drains every queued draft
    /// into the store, deleting each file only after its save commits.
    ///
    /// **A drain never refuses a draft.** The extension has already accepted
    /// the share — over the top of Instagram, in a process that is gone by the
    /// time the user looks up — so there is nobody left to tell. Everything is
    /// saved; what changes over the limit is only that the new ones are
    /// flagged *waiting* until there is an account or there is room.
    @discardableResult
    @MainActor
    static func drainInbox(into context: ModelContext, signedIn: Bool) -> Drain {
        guard let inboxURL,
              let files = try? FileManager.default.contentsOfDirectory(
                at: inboxURL, includingPropertiesForKeys: [.creationDateKey]
              )
        else { return Drain() }

        var result = Drain()
        var liveCount = self.liveCount(in: context)
        var isEmpty = self.isEmpty(context)

        // Oldest share first, so a batch that crosses the limit fills the last
        // free slots in the order they were sent rather than in whatever order
        // the filesystem happened to list them.
        let queued = files
            .filter { $0.pathExtension == "json" }
            .sorted { created($0) < created($1) }

        for file in queued {
            guard
                let data = try? Data(contentsOf: file),
                let draft = try? JSONDecoder().decode(BookmarkDraft.self, from: data)
            else {
                // Unreadable payload will never become readable — drop it
                // rather than retrying forever on every launch.
                try? FileManager.default.removeItem(at: file)
                continue
            }

            // Re-sharing a link that is already live is an edit, not a new
            // save: it must not be demoted to waiting, and it does not consume
            // a slot it is already occupying.
            let wasLive = isLive(Bookmark.stableID(for: draft.url), in: context)

            let sharedAt = created(file)
            guard let bookmark = try? save(draft, in: context) else { continue }
            try? FileManager.default.removeItem(at: file)

            let isFirst = isEmpty
            isEmpty = false
            defer {
                result.events.append((.bookmarkAdded(
                    platform: bookmark.platform, via: draft.fromShortcut == true ? .shortcut : .share,
                    isFirst: isFirst, duplicate: wasLive, waiting: bookmark.isWaiting), sharedAt))
            }

            guard !wasLive else {
                result.alreadyHad += 1
                continue
            }
            result.saved += 1

            if bookmark.isWaiting {
                result.waiting += 1
            } else if SaveLimit.mustWait(liveCount: liveCount, signedIn: signedIn) {
                bookmark.waitingSince = .now
                bookmark.touch()
                result.waiting += 1
            } else {
                liveCount += 1
            }
        }
        try? context.save()
        return result
    }

    /// Let waiting borks in — all of them once there is an account, otherwise
    /// oldest-first into whatever room deletes have made. Returns how many.
    ///
    /// Idempotent and cheap when there is nothing waiting, which is the normal
    /// case, so callers can run it on every foreground and every count change
    /// rather than trying to work out when it might matter.
    @discardableResult
    @MainActor
    static func admitWaiting(in context: ModelContext, signedIn: Bool) -> Int {
        let descriptor = FetchDescriptor<Bookmark>(
            predicate: #Predicate { $0.deletedAt == nil && $0.waitingSince != nil }
        )
        let waiting: [Bookmark] = (try? context.fetch(descriptor)) ?? []
        // Sorted the same way the policy sorts, so "the first N of these" and
        // "what `admit` returned" are the same borks. Matching on the dates
        // themselves would be wrong: two shares drained in the same loop can
        // carry an identical `waitingSince`, and a Set of dates would let one
        // free slot admit both.
        let queue: [(bork: Bookmark, since: Date)] = waiting
            .compactMap { bork in bork.waitingSince.map { (bork, $0) } }
            .sorted { $0.since < $1.since }
        guard !queue.isEmpty else { return 0 }

        let room = SaveLimit.admit(
            liveCount: liveCount(in: context),
            waiting: queue.map(\.since),
            signedIn: signedIn
        ).count
        guard room > 0 else { return 0 }

        for entry in queue.prefix(room) {
            entry.bork.waitingSince = nil
            // `touch()` restamps `updatedAt`, which is what puts a newly
            // admitted bork into the next push. A waiting bork is deliberately
            // never uploaded.
            entry.bork.touch()
        }
        try? context.save()
        return room
    }

    /// Borks that count against the limit: not deleted, not waiting.
    @MainActor
    static func liveCount(in context: ModelContext) -> Int {
        let descriptor = FetchDescriptor<Bookmark>(
            predicate: #Predicate { $0.deletedAt == nil && $0.waitingSince == nil }
        )
        return (try? context.fetchCount(descriptor)) ?? 0
    }

    /// Nothing saved at all, waiting or not.
    @MainActor
    static func isEmpty(_ context: ModelContext) -> Bool {
        let descriptor = FetchDescriptor<Bookmark>(predicate: #Predicate { $0.deletedAt == nil })
        return (try? context.fetchCount(descriptor)) == 0
    }

    @MainActor
    private static func isLive(_ id: String, in context: ModelContext) -> Bool {
        let descriptor = FetchDescriptor<Bookmark>(
            predicate: #Predicate { $0.id == id && $0.deletedAt == nil && $0.waitingSince == nil }
        )
        return ((try? context.fetchCount(descriptor)) ?? 0) > 0
    }

    private static func created(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
    }

    enum StoreError: Error { case noAppGroup }

    // MARK: - Taxonomy edits

    /// Rename a custom topic. The id stays put so every bork filed under it
    /// stays filed; only the label changes. Search blobs refresh because the
    /// category name lives in them.
    static func renameTopic(_ topic: CustomTopic, to raw: String, in context: ModelContext) {
        let name = TaxonomyName.formatted(raw)
        guard !name.isEmpty, name != topic.name else { return }
        topic.name = name
        topic.updatedAt = .now
        retouchBookmarks(categoryID: topic.id, in: context)
        try? context.save()
    }

    /// Soft-delete a custom topic and unfile its borks — they go to
    /// "Not filed yet" rather than pointing at a name that no longer exists.
    static func deleteTopic(_ topic: CustomTopic, in context: ModelContext) {
        topic.deletedAt = .now
        topic.updatedAt = .now
        let id = topic.id
        for bookmark in bookmarks(categoryID: id, in: context) {
            bookmark.categoryID = nil
            bookmark.subcategory = nil
            bookmark.filingSource = "user"
            bookmark.touch()
        }
        try? context.save()
    }

    static func renameSubtopic(_ entry: CustomSubtopic, to raw: String, in context: ModelContext) {
        let name = TaxonomyName.formatted(raw)
        guard !name.isEmpty, name.caseInsensitiveCompare(entry.name) != .orderedSame else { return }
        let old = entry.name
        let topicID = entry.categoryID
        entry.name = name
        entry.updatedAt = .now
        for bookmark in bookmarks(categoryID: topicID, in: context) where bookmark.subcategory == old {
            bookmark.subcategory = name
            bookmark.filingSource = "user"
            bookmark.touch()
        }
        try? context.save()
    }

    static func deleteSubtopic(_ entry: CustomSubtopic, in context: ModelContext) {
        entry.deletedAt = .now
        entry.updatedAt = .now
        let old = entry.name
        let topicID = entry.categoryID
        for bookmark in bookmarks(categoryID: topicID, in: context) where bookmark.subcategory == old {
            bookmark.subcategory = nil
            bookmark.filingSource = "user"
            bookmark.touch()
        }
        try? context.save()
    }

    private static func bookmarks(categoryID: String, in context: ModelContext) -> [Bookmark] {
        let descriptor = FetchDescriptor<Bookmark>(predicate: #Predicate { $0.deletedAt == nil })
        return ((try? context.fetch(descriptor)) ?? []).filter { $0.categoryID == categoryID }
    }

    private static func retouchBookmarks(categoryID: String, in context: ModelContext) {
        for bookmark in bookmarks(categoryID: categoryID, in: context) {
            bookmark.touch()
        }
    }

    // MARK: - Preview retry

    /// Gives TikTok and X borks another go at a preview, once per install.
    ///
    /// v2 (December 2026): TikTok's oEmbed stopped giving captions, and
    /// `LinkPreview` learned to read them from TikTok's page.
    ///
    /// Both platforms gained a real preview source (their public oEmbed) after
    /// many borks had already spent their three attempts on login walls and
    /// been left as gradients with titles made from the URL. Only borks still
    /// missing what oEmbed provides are reopened — a TikTok without a cover,
    /// an X post without its text — and nothing about them changes but the
    /// attempt count: the fetch itself still decides what to fill in, and
    /// never replaces a title or filing someone chose.
    @discardableResult
    static func retryOEmbedPreviews(in context: ModelContext, defaults: UserDefaults = .standard) -> Int {
        let key = "enrichment.oembed.tiktok-x.v2"
        guard !defaults.bool(forKey: key) else { return 0 }
        let tiktok = Platform.tiktok.rawValue, x = Platform.x.rawValue
        let descriptor = FetchDescriptor<Bookmark>(predicate: #Predicate {
            $0.deletedAt == nil && ($0.platformRaw == tiktok || $0.platformRaw == x)
        })
        var reopened = 0
        for bookmark in (try? context.fetch(descriptor)) ?? [] {
            let missing = bookmark.platform == .tiktok
                ? bookmark.imageURLString == nil
                : SavedContent.excerpt(bookmark.text) == nil
            guard missing else { continue }
            bookmark.enrichmentVersion = nil
            bookmark.enrichmentAttempts = 0
            bookmark.previewFetchedAt = nil
            reopened += 1
        }
        if context.hasChanges { try? context.save() }
        defaults.set(true, forKey: key)
        return reopened
    }

    // MARK: - Custom topic id fold (build 13)

    /// Re-key any custom topic whose id predates the ASCII fold.
    ///
    /// Up to 1.1, `CustomTopic.makeID` kept any Unicode letter, so "Café
    /// culture" was stored as `custom.café-culture`. `TopicArt.isCustomID` and
    /// the `topic-art` function's `TOPIC_ID` both require ASCII, so that topic
    /// could never be asked for art; and the web derives its topics from
    /// `bookmarks.category_id`, so the two platforms disagreed about which
    /// topic a bork was even in. `TopicArt.customID` folds now — this brings
    /// stores that were written before it did.
    ///
    /// Runs on **every launch**, not once behind a flag. It is idempotent by
    /// construction (an already-folded id folds to itself, so the loop finds
    /// nothing and writes nothing), and a one-shot flag would miss the case
    /// that keeps happening: a bork pulled down from an account whose other
    /// device is still on 1.1 arrives carrying an unfolded `category_id` long
    /// after any flag was set. The cost is two fetches of rows the app was
    /// about to read anyway.
    ///
    /// Returns how many rows it changed, for the caller to log.
    @discardableResult
    static func foldCustomTopicIDs(in context: ModelContext) -> Int {
        var changed = 0
        var rekeyed: [String: String] = [:]   // old id -> new id

        // 1. Topics. The name is the source of truth, so the new id comes from
        //    it rather than from the old slug.
        let topics = (try? context.fetch(FetchDescriptor<CustomTopic>())) ?? []
        var claimed = Set(topics.map(\.id))
        for topic in topics {
            // A valid ID is permanent, even after its label is renamed.
            guard !TopicArt.isCustomID(topic.id) else { continue }
            let folded = CustomTopic.makeID(from: topic.name)
            guard folded != topic.id else { continue }
            rekeyed[topic.id] = folded
            if claimed.contains(folded) {
                // Two topics folding onto one id — "Café" and "Cafe" typed on
                // different days. The one that already holds the folded id
                // keeps it; this row becomes a tombstone and its borks move
                // across in step 3.
                topic.deletedAt = topic.deletedAt ?? .now
            } else {
                claimed.remove(topic.id)
                claimed.insert(folded)
                topic.id = folded
            }
            topic.updatedAt = .now
            changed += 1
        }

        // 2. Subtopics hang off the topic id, and their own id embeds it — so
        //    two topics folding into one can land two subtopics on one id.
        let subtopics = (try? context.fetch(FetchDescriptor<CustomSubtopic>())) ?? []
        var subtopicIDs = Set(subtopics.map(\.id))
        for entry in subtopics {
            guard let folded = rekeyed[entry.categoryID] else { continue }
            entry.categoryID = folded
            entry.updatedAt = .now
            let newID = "\(folded)|\(entry.name.lowercased())"
            if newID != entry.id {
                if subtopicIDs.contains(newID) {
                    entry.deletedAt = entry.deletedAt ?? .now
                } else {
                    subtopicIDs.remove(entry.id)
                    subtopicIDs.insert(newID)
                    entry.id = newID
                }
            }
            changed += 1
        }

        // 3. Borks. Anything filed under a re-keyed topic follows it. A bork
        //    can also carry a custom id with no `CustomTopic` row behind it —
        //    the web never sends one, because there is no topics table on the
        //    server — so an id that simply isn't foldable is repaired from its
        //    own slug. Best effort: for a name that lost letters *and* had
        //    punctuation, the slug's hash won't match the name's. It is still
        //    a valid, stable, drawable id, which is the point.
        let all = (try? context.fetch(FetchDescriptor<Bookmark>())) ?? []
        for bookmark in all {
            guard let id = bookmark.categoryID else { continue }
            let folded: String
            if let mapped = rekeyed[id] {
                folded = mapped
            } else if id.hasPrefix("custom."), !TopicArt.isCustomID(id) {
                folded = TopicArt.customID(from: String(id.dropFirst("custom.".count)))
            } else {
                continue
            }
            guard folded != id else { continue }
            bookmark.categoryID = folded
            bookmark.touch()
            changed += 1
        }

        if changed > 0 { try? context.save() }
        return changed
    }
}

/// What the extension queues and the Add flow submits. Codable so it can cross
/// the process boundary as JSON.
struct BookmarkDraft: Codable, Sendable {
    var url: URL
    var title: String
    var author: String?
    var platform: Platform?
    var kind: ItemKind?
    var categoryID: String?
    var subcategory: String?
    var tags: [String] = []
    var text: String?
    var durationSeconds: Int?
    var noteText: String?
    var noteDate: Date?
    var isUnread: Bool = false
    var imageURLString: String?
    var postedAt: Date?
    /// Set when the Add flow already fetched metadata, so the background
    /// fetcher doesn't immediately go and do it again.
    var previewFetched: Bool = false
    var filingSource: String? = nil
    var tagsEdited: Bool? = nil
    /// Tags turned off on the share sheet, taken off the bork's own when it
    /// is drained, whether or not `tagsEdited` is set (an automatic tag
    /// switched off with its topic is no edit of the person's). Nil from
    /// everywhere else, and in older inbox files.
    var tagsRemoved: [String]? = nil
    var titleEdited: Bool? = nil
    /// From the "Save a link" shortcut rather than the share sheet.
    var fromShortcut: Bool? = nil
}

extension BookmarkDraft {
    /// A link handed to bookmarker from outside — the share sheet, or the
    /// "Save a link" shortcut — with whatever text came with it. Filed
    /// offline, instantly; enrichment reads the page later. One definition,
    /// so a link saved from Shortcuts is exactly the bork a share makes.
    static func handedOver(url: URL, caption: String?) -> BookmarkDraft {
        let platform = Platform.detect(from: url)
        let title = ShareInput.title(from: caption, url: url)

        // X and Threads carry real post bodies; elsewhere the caption is just a
        // caption and shouldn't turn the card into a text post.
        let body: String? = platform.carriesTextPosts ? ShareInput.cleanBody(caption) : nil
        let suggestion = Categorizer.suggest(url: url, title: title, text: body)

        return BookmarkDraft(
            url: url,
            title: title,
            author: Categorizer.fallbackAuthor(for: url),
            platform: platform,
            kind: platform.defaultKind,
            categoryID: suggestion.categoryID,
            subcategory: suggestion.subcategory,
            tags: suggestion.tags,
            text: body,
            isUnread: true
        )
    }
}
