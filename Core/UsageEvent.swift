import Foundation

/// One thing that happened in the app, in a form that cannot carry content.
///
/// **The type is the promise.** The privacy page says no title, link, note,
/// caption, search, tag, topic name, email or account id is ever sent. So no
/// event here takes free text: every value is a yes/no, a range ("2-5"), or a
/// case of a closed list (`RawRepresentable<String> & CaseIterable`), the
/// initialisers are private to this file, and the one place a stored string
/// comes in, a topic id, goes through `UsageTopic`, which passes only the
/// built-in ids. A new event is a new factory below; one that needs a
/// `String` parameter is the wrong event.
///
/// Names are the website's (`track(…)` in docs/index.html) wherever the action
/// is the same, so the two can be read side by side. That is why some still
/// say "bork": event names keep theirs (DECISIONS.md). Where the site sends a
/// number under a property name, this uses another name (`…_range`), because
/// PostHog gives a property one type across the whole project.
///
/// Foundation only, and in both targets: the Share Extension records too.
struct UsageEvent: Equatable, Sendable {
    let name: String
    let properties: [String: Value]

    enum Value: Equatable, Sendable {
        case flag(Bool)
        case word(String)
    }

    /// A value from a closed list.
    typealias Word = RawRepresentable<String> & CaseIterable

    private init(_ name: String, _ properties: [String: Value] = [:]) {
        self.name = name
        self.properties = properties
    }

    private static func word(_ value: some Word) -> Value { .word(value.rawValue) }
    private static func range(_ count: Int) -> Value { .word(UsageRange.of(count)) }

    // MARK: The closed lists

    enum Start: String, CaseIterable, Sendable { case cold, back }
    /// How the first-run tour was left.
    enum TourEnd: String, CaseIterable, Sendable { case first_save, later, skip, sign_in }
    /// How a bookmark got in.
    enum Via: String, CaseIterable, Sendable { case share, shortcut, paste, typed }
    /// Where a bookmark was filed.
    enum FiledIn: String, CaseIterable, Sendable { case add, share, edit, sort }
    enum Finish: String, CaseIterable, Sendable { case done, swipe }
    /// What the person made of our topic.
    enum Verdict: String, CaseIterable, Sendable {
        case kept, changed, cleared
        /// We had no guess to correct.
        case no_guess
        /// They were changing a topic they had chosen themselves.
        case own
    }
    enum OpenedFrom: String, CaseIterable, Sendable {
        case library, search, topic, source, revisit, quest, creator, duplicate
    }
    enum AuthMode: String, CaseIterable, Sendable { case signup, signin }
    enum AuthWhere: String, CaseIterable, Sendable { case you, wall, tour, library, revisit, collection }
    enum AuthFailure: String, CaseIterable, Sendable {
        case offline, timeout, server, rejected, cancelled, unknown_account
    }
    enum WallReason: String, CaseIterable, Sendable { case add, add_sheet, waiting }
    enum WallChoice: String, CaseIterable, Sendable { case sign_up, sign_in, make_room, closed }
    enum QuestStart: String, CaseIterable, Sendable { case suggestion, form }
    enum ImportFailure: String, CaseIterable, Sendable { case unreadable, no_links }

    // MARK: Opening the app, and the first run

    static func appOpened(daysSinceInstall: Int, start: Start, signedIn: Bool, library: Int) -> UsageEvent {
        .init("app_opened", ["age": .word(UsageRange.days(daysSinceInstall)), "start": word(start),
                             "signed_in": .flag(signedIn), "library_range": range(library)])
    }

    static func tourStarted(replay: Bool) -> UsageEvent {
        .init("tour_started", ["replay": .flag(replay)])
    }

    /// `page` is the page it was left on, counting from 1.
    static func tourFinished(how: TourEnd, page: Int, replay: Bool) -> UsageEvent {
        .init("tour_finished", ["how": word(how), "page": .word(String(min(max(page, 1), 9))),
                                "replay": .flag(replay)])
    }

    static func tabSwitched(_ tab: some Word) -> UsageEvent {
        .init("tab_switched", ["tab": word(tab)])
    }

    // MARK: Saving and filing

    static func addOpened(afterTour: Bool) -> UsageEvent {
        .init("add_opened", ["after_tour": .flag(afterTour)])
    }

    static func bookmarkAdded(platform: Platform, via: Via, isFirst: Bool,
                              duplicate: Bool = false, waiting: Bool = false) -> UsageEvent {
        .init("bork_added", ["platform": word(platform), "via": word(via), "is_first": .flag(isFirst),
                             "duplicate": .flag(duplicate), "waiting": .flag(waiting)])
    }

    /// The Share Extension's run ended, one way or another.
    static func shareFinished(_ outcome: ShareOutcome) -> UsageEvent {
        .init("share_finished", ["outcome": word(outcome)])
    }

    static func bookmarkFiled(in place: FiledIn, how: Finish, platform: Platform, verdict: Verdict,
                              topic: UsageTopic, guessed: UsageTopic, tagsEdited: Bool, note: Bool) -> UsageEvent {
        .init("bork_filed", ["where": word(place), "how": word(how), "platform": word(platform),
                             "guess": word(verdict), "topic": .word(topic.id), "guessed_topic": .word(guessed.id),
                             "tags_edited": .flag(tagsEdited), "has_note": .flag(note)])
    }

    /// Taken straight back after saving (Undo, or "Remove this save").
    static func bookmarkRemoved(platform: Platform) -> UsageEvent {
        .init("bork_removed", ["platform": word(platform), "after_save": .flag(true)])
    }

    static func bookmarkDeleted(platform: Platform) -> UsageEvent {
        .init("bork_deleted", ["platform": word(platform)])
    }

    static let topicCreated = UsageEvent("topic_created")
    static let subtopicAdded = UsageEvent("subtopic_added")
    static let sortOpened = UsageEvent("sort_opened")

    static let importOpened = UsageEvent("import_opened")

    static func importParsed(format: (some Word)?, count: Int) -> UsageEvent {
        .init("import_parsed", ["format": format.map { word($0) } ?? .word("unknown"), "count_range": range(count)])
    }

    static func importFailed(_ reason: ImportFailure) -> UsageEvent {
        .init("import_failed", ["reason": word(reason)])
    }

    static func importDone(format: (some Word)?, count: Int, isFirst: Bool) -> UsageEvent {
        .init("import_done", ["format": format.map { word($0) } ?? .word("unknown"),
                              "count_range": range(count), "is_first": .flag(isFirst)])
    }

    // MARK: Finding things again

    /// Never what was typed, nor how long it was.
    static func searchPerformed(results: Int, related: Bool, scoped: Bool) -> UsageEvent {
        .init("search_performed", ["found": .flag(results > 0), "results_range": range(results),
                                   "related": .flag(related), "scoped": .flag(scoped)])
    }

    static func bookmarkOpened(platform: Platform, from: OpenedFrom) -> UsageEvent {
        .init("bork_opened", ["platform": word(platform), "from": word(from)])
    }

    /// Handed on to Instagram, TikTok, Safari…
    static func originalOpened(platform: Platform) -> UsageEvent {
        .init("bork_original_opened", ["platform": word(platform)])
    }

    static func browseAxis(_ axis: some Word) -> UsageEvent {
        .init("browse_axis", ["axis": word(axis)])
    }

    static func topicOpened(_ topic: UsageTopic) -> UsageEvent {
        .init("topic_opened", ["topic": .word(topic.id)])
    }

    static func sourceOpened(_ platform: Platform) -> UsageEvent {
        .init("source_opened", ["platform": word(platform)])
    }

    /// "Go through them, one at a time", in Revisit.
    static func revisitQueueOpened(count: Int) -> UsageEvent {
        .init("revisit_queue_opened", ["count_range": range(count)])
    }

    static let insightsOpened = UsageEvent("insights_opened")

    // MARK: Side quests and collections

    static func questCreated(from: QuestStart, bookmarks: Int) -> UsageEvent {
        .init("quest_created", ["from": word(from), "count_range": range(bookmarks)])
    }

    static func questOpened(bookmarks: Int) -> UsageEvent {
        .init("quest_opened", ["count_range": range(bookmarks)])
    }

    static let questDeleted = UsageEvent("quest_deleted")

    static func collectOpened(count: Int) -> UsageEvent {
        .init("collect_opened", ["count_range": range(count)])
    }

    static func collectionCreated(count: Int) -> UsageEvent {
        .init("collection_created", ["count_range": range(count)])
    }

    static let collectionLinkCopied = UsageEvent("collection_link_copied")
    static let collectionsListOpened = UsageEvent("collections_list_opened")

    /// Somebody else's collection, saved into this library.
    static func collectionSaved(added: Int) -> UsageEvent {
        .init("collection_saved", ["count_range": range(added)])
    }

    // MARK: The limit, accounts and Pro

    static func wallShown(_ reason: WallReason) -> UsageEvent {
        .init("limit_wall_shown", ["reason": word(reason)])
    }

    static func wallAnswered(_ choice: WallChoice) -> UsageEvent {
        .init("limit_wall_answered", ["choice": word(choice)])
    }

    static func authOpened(mode: AuthMode, from: AuthWhere) -> UsageEvent {
        .init("auth_form_opened", ["mode": word(mode), "where": word(from)])
    }

    static func codeRequested(mode: AuthMode, resend: Bool) -> UsageEvent {
        .init("otp_requested", ["mode": word(mode), "resend": .flag(resend)])
    }

    static func codeRequestFailed(mode: AuthMode, resend: Bool, reason: AuthFailure) -> UsageEvent {
        .init("otp_failed", ["mode": word(mode), "resend": .flag(resend), "reason": word(reason)])
    }

    static func codeRefused(mode: AuthMode, reason: AuthFailure) -> UsageEvent {
        .init("code_failed", ["mode": word(mode), "reason": word(reason)])
    }

    /// Named after the form used. Someone who already had an account and used
    /// Sign up counts as `signed_up`: the app isn't told which it was.
    static func authFinished(mode: AuthMode, from: AuthWhere) -> UsageEvent {
        .init(mode == .signup ? "signed_up" : "signed_in", ["where": word(from)])
    }

    static let signedOut = UsageEvent("signed_out")
    static let accountDeleted = UsageEvent("account_deleted")

    static func proOpened(from: some Word) -> UsageEvent {
        .init("pro_opened", ["from": word(from)])
    }

    /// Not `pro_plan_chosen`: the tap opens bookmarker.lol/pro, which sends
    /// that itself, and one tap must not count twice.
    static func proPlanTapped(_ plan: some Word, from: some Word) -> UsageEvent {
        .init("pro_plan_tapped", ["plan": word(plan), "from": word(from)])
    }
}

/// A topic, as an event may name it.
///
/// Only the built-in ids pass. One somebody made is "custom", whatever it is
/// called. The built-in topics that say something private about the person who
/// uses them (health, beliefs, a pregnancy) are "private": that is the kind of
/// fact the App Store's label calls Sensitive Info, and no question we ask of
/// these numbers needs it.
struct UsageTopic: Equatable, Sendable {
    let id: String

    static let withheld: Set<String> = [
        "health", "mentalhealth", "babyprep", "beliefs", "relationships", "news", "money",
    ]

    init(_ categoryID: String?) {
        guard let categoryID else { id = "none"; return }
        // `Taxonomy.all`, never `category(id:)`: that one also resolves the
        // topics people made.
        guard Taxonomy.all.contains(where: { $0.id == categoryID }) else { id = "custom"; return }
        id = Self.withheld.contains(categoryID) ? "private" : categoryID
    }
}

/// Counts as ranges. An exact library size is close to a fingerprint and no
/// more useful.
enum UsageRange {
    static func of(_ count: Int) -> String {
        switch count {
        case ..<1: "0"
        case 1: "1"
        case 2...5: "2-5"
        case 6...10: "6-10"
        case 11...20: "11-20"
        case 21...50: "21-50"
        case 51...100: "51-100"
        case 101...500: "101-500"
        default: "500+"
        }
    }

    static func days(_ days: Int) -> String {
        switch days {
        case ..<1: "0"
        case 1: "1"
        case 2...6: "2-6"
        case 7...13: "7-13"
        case 14...29: "14-29"
        case 30...89: "30-89"
        default: "90+"
        }
    }
}

// MARK: - From the filing screen

extension UsageEvent.Verdict {
    init(guessed: String?, chosen: String?) {
        switch (guessed, chosen) {
        case (nil, _): self = .no_guess
        case (_, nil): self = .cleared
        case let (guess, topic): self = guess == topic ? .kept : .changed
        }
    }
}

extension FilingState {
    /// What closing this screen says about our guess. Nil when nothing was
    /// done (Edit save, opened and swiped away).
    func filedEvent(in place: UsageEvent.FiledIn) -> UsageEvent? {
        let now = values
        if mode == .editing, !confirmed, now == baseline { return nil }

        // A save that was already in the library is judged by the filing it
        // had: our guess if it was still ours, otherwise their own.
        let revisited = mode == .editing || (mode == .adding && !createdHere)
        let guessed: String?
        let verdict: UsageEvent.Verdict
        if revisited, baseline.source == "user" {
            guessed = nil
            verdict = .own
        } else {
            guessed = revisited ? baseline.topicID : guess?.categoryID
            verdict = .init(guessed: guessed, chosen: now.topicID)
        }
        return .bookmarkFiled(in: place, how: confirmed ? .done : .swipe,
                              platform: Platform.detect(from: input.url), verdict: verdict,
                              topic: UsageTopic(now.topicID), guessed: UsageTopic(guessed),
                              tagsEdited: now.tagsEdited == true && baseline.tagsEdited != true,
                              note: !now.note.isEmpty)
    }
}
