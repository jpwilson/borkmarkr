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
    /// web included. The test is whether it ends: "your child is teething" is
    /// a side quest because it will be over; Parenting is a topic because it
    /// will not (JP, 2026-12-31).
    static let sideQuestOneLiner = "A side quest is for something with an end: a teething baby, a house move, a 10k. What you'll always care about is a topic."
    static let sideQuestCoachLine = "Name it, pull in the bookmarks that help, tick things off, move on."
    static let howSideQuestsWork = "How side quests work"
    static let sideQuestExplainerHeading = "A side quest is\nfor now, not forever."
    static let sideQuestExplainerBody = "Will it be over one day? Make a side quest. Your baby is teething: that is a side quest, and it can pull bookmarks from any topic. Parenting is a topic, because you will always want it."
    static let sideQuestGuideSteps: [(title: String, detail: String)] = [
        ("Name what's going on", "Get through teething. Move house. Choose a van. Run a 10k."),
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
            return "You've saved \(n) on \(topic.lowercased()). Trying to get something done there? Give it a name."
        }
        return "You've saved \(n). Trying to get something done? Give it a name."
    }
}
