import Foundation

/// Every line Quick File says, in one place, so the share sheet, the Add
/// sheet, "Edit save", triage and VoiceOver all say the same thing.
///
/// The status line above the wheel is `status` / `because`. The web's dial
/// still uses `FilingSuggest.reasonLine` word for word (the parity check
/// pins it); the app no longer shows that line.
enum QuickFileCopy {
    static let saved = "Saved to bookmarker"
    static let done = "Done"
    /// The final button for a new bookmark (the Add sheet, the share
    /// sheet). "Edit save" keeps `done`.
    static let bookmark = "Bookmark"
    /// The final button's accessibility identifier, whatever it says.
    static let finishID = "filing-finish"
    static let dialLabel = "Topic"
    static let allTopics = "All topics"
    static let searchPrompt = "Search topics and subtopics"
    static let newTag = "New tag"
    /// The round button inside the tag field: the same as return.
    static let addTagButton = "Add tag"
    static let tagsLabel = "Tags"
    static let findTag = "Find or add a tag"
    static let allTags = "All tags"
    static let doneWithTags = "Done with tags"
    static let doneHint = "Closes. It stays filed here."
    static let clearSubtopic = "Double-tap to clear"

    static func topicName(_ topicID: String) -> String {
        Taxonomy.category(id: topicID)?.name ?? topicID
    }

    /// The letter on a topic's colour disc when it has no picture.
    static func initial(_ topicID: String) -> String {
        String(topicName(topicID).prefix(1)).uppercased()
    }

    /// "#run, tag": a tag chip as VoiceOver reads it; on or off is its trait.
    static func tagChip(_ tag: String) -> String { "#\(tag), tag" }

    static func just(_ topicID: String) -> String { "Just \(topicName(topicID))" }

    static func fileUnder(_ topicID: String, _ subcategory: String?) -> String {
        let name = topicName(topicID)
        return subcategory.map { "File under \(name), \($0)" } ?? "File under \(name)"
    }

    // MARK: The filing screen's status line

    /// The one line above the wheel. `.guess` reads "✨ Our guess for this
    /// post" with its reason after it in secondary text; the others are one
    /// plain line each. `.picked` is the person's choice on this screen
    /// before Done ("Your pick"); `.yours` is a filing they made earlier
    /// and haven't changed here ("Filed by you"). Nothing says "Filed"
    /// for a choice Done hasn't confirmed.
    enum Status: Equatable, Sendable {
        case guess(reason: String?)
        case picked
        case yours
        case notFiled

        /// The words, without the ✨ (that is `symbol`).
        var line: String {
            switch self {
            case .guess: return "Our guess for this post"
            case .picked: return "Your pick"
            case .yours: return "Filed by you"
            case .notFiled: return "Not filed yet. Spin to pick a topic."
            }
        }

        var reason: String? {
            if case .guess(let reason) = self { return reason }
            return nil
        }

        /// SF Symbol drawn before `line`.
        var symbol: String? {
            switch self {
            case .guess: return "sparkles"
            case .picked: return "hand.tap"
            case .yours: return "checkmark.circle"
            case .notFiled: return nil
            }
        }

        /// "Our guess for this post, the title mentions “gpt”".
        var spoken: String { reason.map { "\(line), \($0)" } ?? line }
    }

    /// Which status line shows. No topic is "Not filed yet"; a topic the
    /// person chose on this screen, before Done, is "Your pick" (`picked`);
    /// one they filed earlier is "Filed by you" (`yours`); anything else is
    /// the app's guess, with `because` as its reason when `guess` is the
    /// guess for the selected topic.
    static func status(topicID: String?, yours: Bool, picked: Bool = false,
                       guess: FilingCandidate?, input: FilingInput) -> Status {
        guard let topicID, !topicID.isEmpty else { return .notFiled }
        if picked { return .picked }
        if yours { return .yours }
        guard let guess, guess.categoryID == topicID else { return .guess(reason: nil) }
        return .guess(reason: because(guess, input: input))
    }

    /// The status line's reason, in plainer words than the dial's
    /// `FilingSuggest.reasonLine` (which the web says word for word and the
    /// parity check pins, so it stays): "the title mentions “gpt”", "you
    /// filed @kaylawalks here 3 times". Walks the reasons with the same skips
    /// as `reasonLine`; a habit is not about this post, so it says nothing.
    static func because(_ candidate: FilingCandidate, input: FilingInput) -> String? {
        for reason in candidate.reasons {
            switch reason {
            case .yours, .guess, .habit:
                continue
            case .creator:
                guard let name = candidate.creator, candidate.creatorPicks > 0 else { continue }
                return candidate.creatorPicks >= 2
                    ? "you filed \(name) here \(candidate.creatorPicks) times"
                    : "you filed \(name) here before"
            case .hashtag:
                guard let word = candidate.matched else { continue }
                return "the caption has #\(word)"
            case .keyword:
                guard let word = candidate.matched else { continue }
                return "the title mentions “\(word)”"
            case .ocr:
                guard let word = candidate.matched else { continue }
                return "the video’s text mentions “\(word)”"
            case .ai:
                return "AI read the post"
            case .domain:
                guard let domain = FilingKeys.domain(url: input.url) else { continue }
                return "you file \(domain) here"
            case .starter:
                return nil
            }
        }
        return nil
    }

    /// The late answer's chip beside the status line, after the person has
    /// changed something: "✨ AI suggests Health › Sleep" (the ✨ is a symbol).
    static func aiSuggests(_ topicID: String, _ subcategory: String?) -> String {
        let name = topicName(topicID)
        return "AI suggests " + (subcategory.map { "\(name) › \($0)" } ?? name)
    }

    /// The wheel's first entry when there is no guess, and the hub's words.
    static let notFiled = "Not filed yet"
}
