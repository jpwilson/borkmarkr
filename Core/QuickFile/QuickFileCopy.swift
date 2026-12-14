import Foundation

/// Every line Quick File says, in one place, so the share sheet, the Add
/// sheet, triage and VoiceOver all say the same thing.
///
/// The header keeps the four states both platforms already use (DECISIONS,
/// "Sorted for you"), with the guess now asking to be *turned*. The reason
/// line is `FilingSuggest.reasonLine`, which the web port says word for word.
enum QuickFileCopy {
    static let saved = "Saved to bookmarker"
    static let notNow = "Not now"
    static let notNowHint = "Keeps our guess. You can sort it later in bookmarker."
    static let undo = "Undo"
    static let done = "Done"
    static let dialLabel = "Topic"
    static let turnToChoose = "Turn to choose"
    static let tapToFile = "Tap to file"
    static let moreTopics = "More topics"
    static let moreSubtitle = "Every topic"
    static let moreReason = "Search every topic"
    static let nothingChosen = "Nothing chosen yet. Swipe up or down to choose"
    static let chooseHint = "Turn the dial, or tap a topic"
    static let allTopics = "All topics"
    static let searchPrompt = "Search topics and subtopics"
    static let addTag = "+ Tag"
    static let newTag = "New tag"
    /// The round button inside the tag field: the same as return.
    static let addTagButton = "Add tag"
    static let subtopicsLabel = "Subtopic"
    static let tagsLabel = "Tags"
    static let doneHint = "Closes. It stays filed here."
    static let fileHereInstead = "double-tap to file here instead"
    static let clearSubtopic = "Double-tap to clear"

    static func topicName(_ topicID: String) -> String {
        Taxonomy.category(id: topicID)?.name ?? topicID
    }

    /// The letter on a topic's colour disc when it has no picture.
    static func initial(_ topicID: String) -> String {
        String(topicName(topicID).prefix(1)).uppercased()
    }

    /// "Fitness › Running", or "Fitness".
    static func label(_ candidate: FilingCandidate) -> String {
        let name = topicName(candidate.categoryID)
        return candidate.subcategory.map { "\(name) › \($0)" } ?? name
    }

    /// "Fitness, Running": the label as VoiceOver should read it.
    static func spoken(_ candidate: FilingCandidate) -> String {
        let name = topicName(candidate.categoryID)
        return candidate.subcategory.map { "\(name), \($0)" } ?? name
    }

    static func header(_ ranking: FilingRanking, yours: Bool) -> String {
        if yours { return "Filed by you" }
        switch ranking.evidence {
        case .strong: return "Sorted for you"
        case .thin: return "Our best guess — turn to change"
        case .none: return "Where does this go?"
        }
    }

    static func headerSymbol(_ ranking: FilingRanking, yours: Bool) -> String {
        if yours { return "checkmark.circle" }
        switch ranking.evidence {
        case .strong: return "sparkles"
        case .thin: return "sparkle"
        case .none: return "questionmark.circle"
        }
    }

    /// The one line under the dial: "You filed @kaylawalks here 3 times".
    static func reason(_ candidate: FilingCandidate, input: FilingInput) -> String? {
        FilingSuggest.reasonLine(candidate, input: input)
    }

    /// The glyph for whichever reason `reason` speaks to. It walks the reasons
    /// with the same skips as `FilingSuggest.reasonLine`, so the two agree.
    static func reasonSymbol(_ candidate: FilingCandidate, input: FilingInput) -> String? {
        for reason in candidate.reasons {
            switch reason {
            case .yours, .guess: continue
            case .creator:
                guard candidate.creator != nil, candidate.creatorPicks > 0 else { continue }
                return "person.crop.circle"
            case .hashtag:
                guard candidate.matched != nil else { continue }
                return "number"
            case .keyword:
                guard candidate.matched != nil else { continue }
                return "text.quote"
            case .ocr:
                guard candidate.matched != nil else { continue }
                return "text.viewfinder"
            case .ai: return "sparkles"
            case .domain:
                guard FilingKeys.domain(url: input.url) != nil else { continue }
                return "globe"
            case .habit: return "clock.arrow.circlepath"
            case .starter: return nil
            }
        }
        return nil
    }

    static func filed(_ candidate: FilingCandidate) -> String { "Filed to \(label(candidate))" }

    /// What VoiceOver says as a choice lands on the Add or share sheet.
    static func chosen(_ candidate: FilingCandidate) -> String {
        "\(filed(candidate)). Subtopics and tags below."
    }

    /// "#run, tag": a tag chip as VoiceOver reads it; on or off is its trait.
    static func tagChip(_ tag: String) -> String { "#\(tag), tag" }

    static func alsoLikely(_ candidate: FilingCandidate) -> String { "Also likely: \(label(candidate))" }

    static func just(_ topicID: String) -> String { "Just \(topicName(topicID))" }

    static func fileUnder(_ topicID: String, _ subcategory: String?) -> String {
        let name = topicName(topicID)
        return subcategory.map { "File under \(name), \($0)" } ?? "File under \(name)"
    }

    static func updated(_ candidate: FilingCandidate) -> String { "Suggestion updated: \(spoken(candidate))" }

    // MARK: The filing screen's status line

    /// The one line above the wheel. `.guess` reads "✨ Our guess for this
    /// post" with its reason after it in secondary text; the other two are
    /// one plain line each.
    enum Status: Equatable, Sendable {
        case guess(reason: String?)
        case yours
        case notFiled

        /// The words, without the ✨ (that is `symbol`).
        var line: String {
            switch self {
            case .guess: return "Our guess for this post"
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
            case .yours: return "checkmark.circle"
            case .notFiled: return nil
            }
        }

        /// "Our guess for this post, the title mentions “gpt”".
        var spoken: String { reason.map { "\(line), \($0)" } ?? line }
    }

    /// Which status line shows. No topic is "Not filed yet"; a topic the
    /// person picked (or confirmed) is "Filed by you"; anything else is the
    /// app's guess, with `because` as its reason when `guess` is the guess
    /// for the selected topic.
    static func status(topicID: String?, yours: Bool, guess: FilingCandidate?, input: FilingInput) -> Status {
        guard let topicID, !topicID.isEmpty else { return .notFiled }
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
