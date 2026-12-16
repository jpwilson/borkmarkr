import Foundation

/// User-facing wording, in one place.
///
/// A saved link is a **bookmark**: the owner's own word for it (16 Dec 2026,
/// "It should say 'bookmark a link'"), and the one people already use. This
/// reverses the earlier decision to call it a "bork"; that word is gone from
/// everything a person reads. It survives only where nobody sees it — type
/// and function names (`Copy.borks`, `BorkActions`), accessibility
/// identifiers the UI tests use (`bork-card`), stored keys, the bundle ID and
/// the App Group — and in the `TopicShare` message, which is pinned to
/// `docs/browse.js` and changes together with the web's.
///
/// The submit button is "Save". You bookmark something, you've got 400
/// bookmarks, you share a bookmark.
///
/// Centralised because renaming a core noun across a dozen screens by hand is
/// how you end up with three of them in the shipped build.
enum Copy {
    /// "bookmark" / "bookmarks"
    static func borks(_ count: Int) -> String {
        count == 1 ? "bookmark" : "bookmarks"
    }

    /// "1 bookmark" / "26 bookmarks"
    static func countedBorks(_ count: Int) -> String {
        "\(count) \(borks(count))"
    }

    static let saveVerb = "Save"
    static let searchPlaceholder = "Search your bookmarks"

    /// The human noun for a Mission. Code stays `Mission` (schema).
    static func sideQuests(_ count: Int) -> String {
        count == 1 ? "side quest" : "side quests"
    }

    static func countedSideQuests(_ count: Int) -> String {
        "\(count) \(sideQuests(count))"
    }

    static let sideQuestWord = "side quest"
    static let newSideQuest = "New side quest"
    static let startSideQuest = "Start a side quest"
    static let startThisQuest = "Start this quest"
    static let whatWorkingOn = "What are you working on?"
    static let sideQuestsHeading = "Your side quests"
    static let fromYourLibrary = "From your library"

    /// Library insights card — a question, not a label.
    static let insightsQuestion = "What are you finding interesting?"
    static let insightsFallback = "Your week of bookmarks, read back to you"

    /// The side-quest guide. People did not know what a side quest was, so
    /// every surface that offers one says the same thing in plain words, the
    /// web included: a goal you are collecting for, with an example.
    static let sideQuestOneLiner = "A side quest is a goal you're collecting bookmarks for, like “Run a faster 10k”."
    static let sideQuestCoachLine = "Name a goal, pull in the bookmarks that help, tick things off."
    static let howSideQuestsWork = "How side quests work"
    static let sideQuestExplainerHeading = "A side quest is\nwhy you kept it."
    static let sideQuestExplainerBody = "Topics file what a bookmark is — Fitness, Recipes, Money. A side quest is the goal behind the pile, and it can pull bookmarks from any topic."
    static let sideQuestGuideSteps: [(title: String, detail: String)] = [
        ("Name a goal", "Become a faster runner. Decide on a van. Sleep properly. A quest is a reason, not another folder."),
        ("Pull in the bookmarks that help", "From any topic — a reel, a thread and an article can sit on one quest."),
        ("Tick things off", "Add steps and tick them. Give it a daily habit only if the goal needs one."),
    ]
    static let tryOneOfThese = "TRY ONE OF THESE"
    static let sampleQuestCaption = "Tap to set it up"
    static let notNow = "Not now"

    /// THE THREAD, when the model has written it.
    static let suggestedSteps = "NEXT STEPS"
    static let suggestedStepsHint = "Tap + to put one on your to-do list."

    /// Persuasion under a suggested side quest. The title names the quest;
    /// this line is why you should start it.
    static func suggestedQuestBlurb(count: Int, topic: String?, samples: [String]) -> String {
        let n = countedBorks(count)
        let blob = (samples + [topic].compactMap { $0 }).joined(separator: " ").lowercased()
        if blob.contains("rabbit") || blob.contains("conspirac") || blob.contains("unsolved") {
            return "You're already \(n) deep. Keep the thread in one place."
        }
        if blob.contains("market") || blob.contains("social") || blob.contains("hook") || blob.contains("audience") {
            return "You've already saved the playbook — \(n) on hooks and timing. Don't leave them in a pile."
        }
        if blob.contains("startup") || blob.contains("business") || blob.contains("founder") {
            return "\(n) on starting up. Pick a thread before they go cold."
        }
        if blob.contains("run") || blob.contains("mobility") || blob.contains("stretch") {
            return "\(n) waiting to become a routine, not another saved stretch."
        }
        if let topic, !topic.isEmpty {
            return "You've already saved \(n) on \(topic.lowercased()). A side quest is how they stop being a pile."
        }
        return "You've already saved \(n). A side quest is how they stop being a pile."
    }
}
