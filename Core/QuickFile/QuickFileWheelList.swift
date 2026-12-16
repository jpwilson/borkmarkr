import Foundation

/// The list the wheel turns through (`QuickFileWheel.entries`):
///
/// 1. **the lead**: the guess for this post (✨), the filing a save already
///    has (✓), or "Not filed yet" when there is no guess;
/// 2. **your recent topics**: the topics you filed into most recently,
///    newest first, each once, at most `recentLimit`;
/// 3. **every other topic A–Z** by name, built-in and yours.
///
/// The guess is read from the unchanged `FilingSuggest.rank`: its first
/// candidate when it preselects (a pin, or evidence about the link scoring 6
/// or more). Recents come from `FilingMemory.habits`, so the app (its own
/// memory) and the Share Extension (the snapshot's) build the same list.
/// Pure Foundation.
enum QuickFileWheelList {

    /// What leads the list.
    enum Lead: Equatable, Sendable {
        /// The app's guess for this post (✨).
        case guess(String)
        /// The filing the save already has, chosen by you (✓).
        case yours(String)
        /// No guess: "Not filed yet".
        case unfiled

        var topicID: String? {
            switch self {
            case .guess(let id), .yours(let id): return id
            case .unfiled: return nil
            }
        }
    }

    static let recentLimit = 6

    /// The lead a ranking gives: its preselected candidate, ✓ when that is a
    /// filing you made (`.yours` pin), ✨ otherwise; `.unfiled` when the
    /// ranking doesn't preselect.
    static func lead(for ranking: FilingRanking) -> Lead {
        guard let index = ranking.preselect, ranking.candidates.indices.contains(index) else { return .unfiled }
        let candidate = ranking.candidates[index]
        return candidate.reasons.first == .yours ? .yours(candidate.categoryID) : .guess(candidate.categoryID)
    }

    /// The guess candidate itself (for the status line's reason), or nil.
    static func guess(in ranking: FilingRanking) -> FilingCandidate? {
        guard let index = ranking.preselect, ranking.candidates.indices.contains(index) else { return nil }
        return ranking.candidates[index]
    }

    /// The topics you filed into, most recent filing first, each once.
    /// Ties (same second) go A–Z by id so the order is total.
    static func recentTopics(memory: FilingMemory, limit: Int = recentLimit) -> [String] {
        let habits = memory.habits.filter { !$0.recent.isEmpty }.sorted { a, b in
            if a.recent[0] != b.recent[0] { return a.recent[0] > b.recent[0] }
            return FilingParity.less(a.categoryID, b.categoryID)
        }
        var out: [String] = []
        for habit in habits where !out.contains(habit.categoryID) {
            out.append(habit.categoryID)
            if out.count == limit { break }
        }
        return out
    }

    /// The list. `topics` is every topic that may appear (built-ins plus
    /// yours, e.g. `Taxonomy.all + snapshot.customTopics.map(\.asTopic)`);
    /// recents not in it (a topic since deleted) are dropped. `alsoGuess`
    /// (editing a save, when today's guess differs from its filing) goes
    /// second, marked ✨. Each topic appears once.
    static func make(
        lead: Lead,
        alsoGuess: String? = nil,
        recents: [String],
        topics: [Topic],
        recentLimit: Int = recentLimit
    ) -> [WheelEntry] {
        var out: [WheelEntry] = []
        var seen = Set<String>()
        switch lead {
        case .guess(let id): out.append(WheelEntry(.topic(id), mark: .guess)); seen.insert(id)
        case .yours(let id): out.append(WheelEntry(.topic(id), mark: .yours)); seen.insert(id)
        case .unfiled: out.append(WheelEntry(.unfiled))
        }
        if let id = alsoGuess, seen.insert(id).inserted {
            out.append(WheelEntry(.topic(id), mark: .guess))
        }
        let known = Set(topics.map(\.id))
        var added = 0
        for id in recents where added < recentLimit && known.contains(id) && seen.insert(id).inserted {
            out.append(WheelEntry(.topic(id)))
            added += 1
        }
        let rest = topics.filter { !seen.contains($0.id) }.sorted { a, b in
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? FilingParity.less(a.id, b.id) : order == .orderedAscending
        }
        for topic in rest where seen.insert(topic.id).inserted {
            out.append(WheelEntry(.topic(topic.id)))
        }
        return out
    }

    /// `make` straight from a ranking and a memory: the usual call.
    static func make(ranking: FilingRanking, memory: FilingMemory, topics: [Topic]) -> [WheelEntry] {
        // Two spare, for the lead and an `alsoGuess` that `make` drops.
        make(lead: lead(for: ranking), recents: recentTopics(memory: memory, limit: recentLimit + 2), topics: topics)
    }
}
