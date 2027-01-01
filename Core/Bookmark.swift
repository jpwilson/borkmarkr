import Foundation
import SwiftData

/// One saved item.
///
/// This deviates from the handoff's `SavedItem` in several places. Each change
/// is deliberate — the prototype models 26 fixed sample items, and some of its
/// choices don't survive contact with real data or a future sync layer:
///
/// | Spec | Here | Why |
/// |---|---|---|
/// | `date: 'YYYY-MM-DD'` | `savedAt: Date` | String dates sort wrong across timezones and can't be range-queried. |
/// | `dur: 'M:SS' \| ''` | `durationSeconds: Int?` | The spec encodes "is a video" in whether a *string is empty*. Duration is a quantity; formatting is a view concern. |
/// | `id: 'n' + seq` | content-derived `stableID` | A sequential counter can't dedupe, and collides the moment two devices sync. |
/// | — | `updatedAt`, `deletedAt` | Required for the Supabase sync fast-follow. Adding them later means a migration; adding them now is free. |
/// | — | `searchBlob` | Precomputed lowercase haystack so search is one `contains` instead of six per item per keystroke. |
@Model
final class Bookmark {
    /// Content-derived from the normalised URL, so the same post saved twice —
    /// once from the share sheet, once pasted — is one bookmark.
    @Attribute(.unique) var id: String

    var urlString: String
    var title: String

    /// Handle (`@physio.jane`) for social posts, hostname for web articles.
    var author: String?

    var platformRaw: String
    var kindRaw: String

    var categoryID: String?
    var subcategory: String?
    var tags: [String]

    /// Post body — only populated for X/Threads text posts, and what makes an
    /// item render as a text card rather than a media cover.
    var text: String?

    /// Video length in seconds. `nil` means not a video.
    var durationSeconds: Int?

    var noteText: String?
    var noteDate: Date?

    /// Real thumbnail from oEmbed/Open Graph. Nil until fetched, or forever if
    /// the platform doesn't publish one — the gradient cover is the fallback.
    var imageURLString: String?
    /// When we last tried, so a failed fetch isn't retried on every scroll.
    var previewFetchedAt: Date?
    var filingSource: String?
    var tagsEdited: Bool?
    var titleEdited: Bool?
    var enrichmentVersion: Int?
    var enrichmentAttempts: Int?

    /// Usage signal. Platform bookmarks are write-only graveyards precisely
    /// because nothing records whether you ever went back to a thing — these
    /// three fields are what make "surface what I actually revisit", "never
    /// opened", and time-of-day insights possible later.
    var openCount: Int = 0
    var lastOpenedAt: Date?
    var openSignalsMigrated: Bool = false

    var savedAt: Date
    /// When the original post went up, if the page publishes it. Instagram and
    /// TikTok usually do not. Distinct from `savedAt` — that is when *you*
    /// liked or borked it (e.g. 10 Aug 2026).
    var postedAt: Date?
    /// So we only ask once. Existing rows default to false and get one backfill.
    var publishedDateChecked: Bool = false
    var updatedAt: Date

    /// Soft-delete tombstone. Sync needs to know a thing was deleted, not just
    /// find it absent — otherwise the other device re-adds it.
    var deletedAt: Date?

    /// True while the Share Extension has saved this but the app hasn't been
    /// opened since.
    var isUnread: Bool

    /// Set when this arrived over the save limit, cleared when it is admitted.
    /// See `SaveLimit`.
    ///
    /// A waiting bork is a **real, saved bookmark** — the share sheet never
    /// refuses, and nothing is parked in a queue the user cannot see. It is
    /// simply held out of Browse, search and topic counts, drawn greyed in the
    /// Library with a "Waiting" pill. A delete admits the oldest.
    ///
    /// This phone's copy of an answer, never synced: signed in, the server
    /// decides which saves are live (`Plan.liveIDs`, applied by `PlanSync`)
    /// and a waiting one is backed up like any other. So setting or clearing
    /// it must not `touch()` the bork.
    ///
    /// Additive and optional, so SwiftData migrates existing stores in place —
    /// `stableID` and every property that was already here are untouched, and
    /// a library from 1.0 opens with every bork live, which is exactly right.
    var waitingSince: Date?

    /// Lowercased concatenation of every searchable field, maintained on write.
    /// Search then does one substring test per item instead of six.
    private(set) var searchBlob: String

    init(
        url: URL,
        title: String,
        author: String? = nil,
        platform: Platform? = nil,
        kind: ItemKind? = nil,
        categoryID: String? = nil,
        subcategory: String? = nil,
        tags: [String] = [],
        text: String? = nil,
        durationSeconds: Int? = nil,
        noteText: String? = nil,
        noteDate: Date? = nil,
        savedAt: Date = .now,
        postedAt: Date? = nil,
        isUnread: Bool = false
    ) {
        let resolvedPlatform = platform ?? Platform.detect(from: url)
        self.id = Bookmark.stableID(for: url)
        self.urlString = url.absoluteString
        self.title = title
        self.author = author
        self.platformRaw = resolvedPlatform.rawValue
        self.kindRaw = (kind ?? resolvedPlatform.defaultKind).rawValue
        self.categoryID = categoryID
        self.subcategory = subcategory
        self.tags = tags
        self.filingSource = "automatic"
        self.tagsEdited = false
        self.titleEdited = false
        self.text = text
        self.durationSeconds = durationSeconds
        self.noteText = noteText
        self.noteDate = noteDate
        self.savedAt = savedAt
        self.postedAt = postedAt
        self.updatedAt = savedAt
        self.deletedAt = nil
        self.isUnread = isUnread
        self.searchBlob = ""
        rebuildSearchBlob()
    }

    // MARK: - Derived

    var url: URL? { URL(string: urlString) }
    /// The post's own picture. Never the author's avatar, which X gives as
    /// the picture of a text-only post and which is kept in the same field
    /// (the web does the same, so the two agree on what syncs).
    var imageURL: URL? {
        guard let url = imageURLString.flatMap(URL.init(string:)), !PostContent.isAvatar(url) else { return nil }
        return url
    }
    /// The author's picture, when that is what the stored picture is.
    var avatarURL: URL? {
        guard let url = imageURLString.flatMap(URL.init(string:)), PostContent.isAvatar(url) else { return nil }
        return url
    }
    /// When the post went up: read from the page, else from the post's ID
    /// (X, TikTok). `nil` when neither says.
    var postedDate: Date? { postedAt ?? PostContent.postedAt(from: url) }
    var platform: Platform { Platform(rawValue: platformRaw) ?? .web }

    /// True when we've never tried, or tried long enough ago that a retry is
    /// reasonable (pages gain OG tags; CDN thumbnails expire).
    var needsPreview: Bool {
        deletedAt == nil && !isWaiting && EnrichmentPolicy.due(version: enrichmentVersion,
            attempts: enrichmentAttempts, lastAttempt: previewFetchedAt,
            target: EnrichmentPolicy.version(for: platform))
    }

    /// YouTube, Shorts, the open web and Pinterest sometimes publish a date.
    /// Instagram / TikTok / X usually do not — no point hammering them.
    var canHavePostedDate: Bool {
        switch platform {
        case .youtube, .shorts, .web, .pinterest: true
        default: false
        }
    }

    var needsPostedDate: Bool {
        postedAt == nil && canHavePostedDate && !publishedDateChecked
    }

    @MainActor func markOpened() {
        // Record before incrementing the aggregate so legacy backfill cannot
        // count the same new open twice.
        try? OpenSignal.record(self)
        openCount += 1
        lastOpenedAt = .now
    }
    var kind: ItemKind { ItemKind(rawValue: kindRaw) ?? .article }

    /// Saved, kept, visible — and waiting for an account before it counts.
    var isWaiting: Bool { waitingSince != nil }
    var category: Topic? { Taxonomy.category(id: categoryID) }
    var hasNote: Bool { !(noteText ?? "").isEmpty }

    /// What search matches against. `searchBlob` alone is the unscoped
    /// haystack; the three named fields are what a scoped search narrows to.
    /// Built here rather than in the view so there is exactly one definition of
    /// "this bork's topic, for search purposes".
    var searchSubject: SearchSubject {
        SearchSubject(blob: searchBlob, topicName: category?.name, subtopic: subcategory, tags: tags,
                      title: title, note: noteText ?? "",
                      dates: [savedAt] + (hasNote ? [noteDate].compactMap { $0 } : []))
    }

    /// A person or handle — never "Instagram", "X (formerly Twitter)" or
    /// "instagram.com".
    ///
    /// The share extension and the Add sheet record the site's host as the
    /// author until the page is read, and for Instagram it usually never is.
    /// So for a social post a host is treated as no author at all, and the
    /// handle in the URL (`/@name/video/…`) stands in. A web article keeps its
    /// host: "nytimes.com" is exactly who wrote it, as far as a card goes.
    var displayAuthor: String? {
        if let author, !Self.isPlaceholderAuthor(author, url: url, platform: platform) { return author }
        guard platform != .web, let url else { return nil }
        return Platform.handle(in: url)
    }

    /// True for an author that names the site rather than a person: empty,
    /// a platform name, or — on a social platform — the link's own host.
    ///
    /// Enrichment and re-shares use this to decide whether a real creator may
    /// replace what is stored. Only a placeholder is ever replaced, so a
    /// creator that has been learned is never overwritten by "instagram.com".
    static func isPlaceholderAuthor(_ author: String?, url: URL?, platform: Platform) -> Bool {
        guard let raw = author?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return true }
        if Platform.isSiteName(raw) { return true }
        guard platform != .web else { return false }
        func bare(_ host: String) -> String {
            let lower = host.lowercased()
            return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
        }
        if let host = url?.host, bare(raw) == bare(host) { return true }
        // "instagram.com" on a link from "m.instagram.com", "tiktok.com" on
        // one from "vm.tiktok.com": any social platform's host is a site.
        guard raw.contains("."), !raw.contains(" "), !raw.hasPrefix("@"),
              let asURL = URL(string: "https://\(bare(raw))/") else { return false }
        return Platform.detect(from: asURL) != .web
    }

    /// X and Threads are always text cards. A pasted x.com link often has no
    /// post body — only a title — and treating that as media produced a
    /// 0-height cover with the title overflowing onto the card below.
    var isTextPost: Bool { platform.carriesTextPosts }

    var isArticle: Bool { kind == .article && !isTextPost }
    /// Media covers have a real height. `.thread` and `.article` report 0, so
    /// they must not take the media path or the card collapses.
    var isMedia: Bool { !isTextPost && !isArticle && kind.coverHeight > 0 }
    var isVideo: Bool { durationSeconds != nil }
    /// A post that plays: a reel, a TikTok, a Short, a YouTube video — known
    /// from where it lives, not only from a duration, which TikTok,
    /// Instagram and Shorts never publish. An Instagram `/p/` post may be a
    /// photo, so only its reels count.
    var isPlayable: Bool {
        guard platform != .web, [.clip, .reel, .short, .video].contains(kind) else { return isVideo }
        if platform == .instagram { return url?.path.lowercased().contains("/reel") ?? false }
        return true
    }

    /// Title shown on cards. Instagram's og:title is
    /// `"Name on Instagram: \"caption\""` — using that raw makes every IG card
    /// a three-line crush. Prefer the caption; fall back to the name.
    ///
    /// A social post still wearing the title we made from its URL — its page
    /// never read, no caption shared with it — is called what it is
    /// ("Instagram reel") rather than by that URL title, which is usually an
    /// ID dressed as a handle. The creator, where the link names one, is on
    /// the card beside it. Display only: the stored title is untouched, so
    /// enrichment still recognises it as ours to replace.
    var displayTitle: String {
        let shown = SavedContent.title(title, body: text, platform: platformRaw)
        guard platform != .web, title.isEmpty || shown == title.trimmingCharacters(in: .whitespacesAndNewlines),
              let url, Categorizer.isDerivedTitle(title, for: url) else { return shown }
        return platform.untitledLabel(for: url)
    }

    // MARK: - What the post says (PostContent)

    /// The post's own words, line breaks kept; `nil` when it has too few.
    var postWords: String? { PostContent.words(text: text, title: title) }

    /// What fills this save's cover: its picture, its words, or its topic.
    var face: PostContent.Face {
        PostContent.face(hasPicture: imageURL != nil, playable: isPlayable || PostContent.isVideoPoster(imageURL),
                         words: postWords)
    }

    /// Who wrote it: a name, and a handle when the save knows one.
    var postAuthor: PostContent.Author {
        PostContent.author(title: title, author: displayAuthor)
    }

    /// One line of the post's own words for under a title, when they say
    /// something the title does not.
    var postLead: String? {
        guard let lead = PostContent.lead(postWords), !PostContent.sameOpening(displayTitle, lead) else { return nil }
        return lead
    }

    /// A words card's title: the person's own, else the page's when it is
    /// not just the words again, else "Name on X".
    var wordsCardTitle: String {
        let shown = displayTitle
        if titleEdited == true { return shown }
        let generic = url.map { platform.untitledLabel(for: $0) }
        if shown != generic, let words = postWords, !PostContent.sameOpening(shown, words) { return shown }
        if let name = postAuthor.name { return "\(name) on \(platform.name)" }
        return generic ?? shown
    }

    /// True when the words card's title is only its byline ("Name on X"),
    /// which the card's author row already says. A title the person gave
    /// it is never a byline.
    var wordsCardTitleIsByline: Bool {
        titleEdited != true
            && PostContent.isByline(wordsCardTitle, author: postAuthor.name, platform: platform.name)
    }

    var filingPath: String {
        let path = SavedContent.breadcrumb(topic: category?.name, subtopic: subcategory)
        return path.isEmpty ? "Unfiled" : path
    }

    /// "M:SS" for display. Formatting lives here, not in storage.
    var durationLabel: String? {
        guard let durationSeconds else { return nil }
        let m = durationSeconds / 60, s = durationSeconds % 60
        return String(format: "%d:%02d", m, s)
    }

    var coverHeight: CGFloat { isMedia ? kind.coverHeight : 0 }

    // MARK: - Mutation

    /// Every mutation must go through here (or set `updatedAt` itself) or the
    /// search index and sync clock drift out of date.
    func touch() {
        updatedAt = .now
        rebuildSearchBlob()
    }

    func rebuildSearchBlob() {
        var parts = [title, author ?? "", text ?? "", noteText ?? "", subcategory ?? ""]
        parts.append(contentsOf: tags)
        if let category { parts.append(category.name) }
        parts.append(platform.name)
        parts.append(urlString)
        let blob = parts
            .joined(separator: " ")
            .lowercased()
            .folding(options: .diacriticInsensitive, locale: .current)
        // Assigning an unchanged value still dirties the row. Sync rebuilds
        // every bork's blob on every pass, and a dirty row is a row saved
        // and a Library re-rendered — every thirty seconds, signed in.
        if blob != searchBlob { searchBlob = blob }
    }

    // MARK: - Identity

    /// Normalises a URL so trivially-different links to the same post collide.
    ///
    /// Share sheets are the main source of accidental duplicates: Instagram
    /// appends `igshid`, X appends `s` and `t`, everything appends `utm_*`.
    static func stableID(for url: URL) -> String {
        var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var host = comps?.host?.lowercased() ?? ""
        for prefix in ["www.", "m.", "mobile."] where host.hasPrefix(prefix) {
            host.removeFirst(prefix.count)
            break
        }
        comps?.host = host
        comps?.scheme = "https"
        comps?.fragment = nil
        comps?.port = nil

        let junk: Set<String> = [
            "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content",
            "igshid", "igsh", "si", "s", "t", "fbclid", "gclid", "ref", "ref_src",
            "ref_url", "feature", "app", "is_from_webapp", "sender_device", "_r", "_t",
        ]
        if let items = comps?.queryItems {
            let kept = items
                .filter { !junk.contains($0.name.lowercased()) }
                .sorted { $0.name < $1.name }   // order shouldn't change identity
            comps?.queryItems = kept.isEmpty ? nil : kept
        }

        var path = comps?.path ?? ""
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        comps?.path = path

        return comps?.url?.absoluteString ?? url.absoluteString
    }
}

/// A curated set of saves. Scaffolding for the friend-feed fast-follow — the
/// model exists and the You screen lists collections, but sharing to other
/// people is deliberately not wired up yet.
@Model
final class BookmarkCollection {
    @Attribute(.unique) var id: String
    var name: String
    var categoryID: String?
    var bookmarkIDs: [String]
    var visibilityRaw: String
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    init(name: String, categoryID: String? = nil, bookmarkIDs: [String] = [], visibility: CollectionVisibility = .privateOnly) {
        self.id = UUID().uuidString
        self.name = name
        self.categoryID = categoryID
        self.bookmarkIDs = bookmarkIDs
        self.visibilityRaw = visibility.rawValue
        self.createdAt = .now
        self.updatedAt = .now
    }

    var visibility: CollectionVisibility {
        CollectionVisibility(rawValue: visibilityRaw) ?? .privateOnly
    }

    var category: Topic? { Taxonomy.category(id: categoryID) }
    var count: Int { bookmarkIDs.count }
}

enum CollectionVisibility: String, Codable, CaseIterable, Sendable {
    case privateOnly = "private"
    case people
    case publicLink = "public"

    var label: String {
        switch self {
        case .privateOnly: "Private"
        case .people: "Shared"
        case .publicLink: "Public link"
        }
    }

    var symbol: String {
        switch self {
        case .privateOnly: "lock.fill"
        case .people: "person.2.fill"
        case .publicLink: "link"
        }
    }
}
