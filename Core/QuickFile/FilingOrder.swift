import Foundation

/// What the tag field did with what was typed, and the line it shows under
/// the field. Nothing is ever added twice.
enum TagEntryOutcome: Equatable, Sendable {
    /// A tag new to your library: it appears first in the row, switched on.
    case added(String)
    /// One of your tags, not on this save: switched on and pulsed.
    case switchedOn(String)
    /// Already on this save: only pulsed.
    case alreadyOn(String)
    /// Nothing typed: Return closes the field.
    case empty

    /// The cleaned tag, nil for `.empty`.
    var tag: String? {
        switch self {
        case .added(let tag), .switchedOn(let tag), .alreadyOn(let tag): return tag
        case .empty: return nil
        }
    }

    /// The line under the field; nil for `.empty`.
    var message: String? {
        switch self {
        case .added(let tag): return "Added #\(tag)"
        case .switchedOn(let tag): return "#\(tag) is one of your tags. Switched on."
        case .alreadyOn(let tag): return "#\(tag) is already on this save."
        case .empty: return nil
        }
    }
}

/// The order of the filing screen's Subtopics and Tags rails, their search,
/// what the tag field does, and which subtopics are about this post.
///
/// Pure Foundation (plus `FilingSuggest`, `FilingMemory`, `Platform` and
/// `QuickFileRefine.cleanTag`). `QuickFileRefine` and its shared fixture are
/// untouched: these rules are iOS-only.
enum FilingOrder {

    // MARK: Subtopics

    /// A subtopic chip. `likely` chips lead the rail; `fromPost` ones are
    /// about this post and wear ✨.
    struct SubChip: Hashable, Sendable {
        let name: String
        let likely: Bool
        let fromPost: Bool
    }

    /// At most this many likely chips lead the rail.
    static let likelyLimit = 3

    /// The Subtopics rail: first the likely ones (at most three: `evidence`,
    /// the subtopics about this post, marked ✨; then `used`, the ones you use
    /// most in this topic), then all the others A–Z. Only names in `all`
    /// (the topic's subtopics, built-in and yours), matched ignoring case and
    /// shown in `all`'s spelling, each once.
    static func subtopicRail(all: [String], evidence: [String], used: [String]) -> [SubChip] {
        var canonical: [String: String] = [:]
        for name in all where canonical[key(name)] == nil { canonical[key(name)] = name }
        var out: [SubChip] = []
        var seen = Set<String>()
        for (names, fromPost) in [(evidence, true), (used, false)] {
            for name in names where out.count < likelyLimit {
                let k = key(name)
                guard let spelled = canonical[k], seen.insert(k).inserted else { continue }
                out.append(SubChip(name: spelled, likely: true, fromPost: fromPost))
            }
        }
        let rest = canonical.filter { !seen.contains($0.key) }.values.sorted(by: azLess)
        out += rest.map { SubChip(name: $0, likely: false, fromPost: false) }
        return out
    }

    /// The subtopic to preselect: the first chip about this post, or none
    /// (the readout then says just "Health"). Spinning to a recent topic
    /// never picks last time's subtopic by itself.
    static func preselectedSubtopic(_ rail: [SubChip]) -> String? {
        rail.first { $0.fromPost }?.name
    }

    /// Every topic's subtopics that are about this post, best first: the
    /// unchanged `FilingSuggest.rank` over `memory.aboutThePost` (keywords,
    /// hashtags, on-screen text, the AI, this creator's history; never
    /// websites or habits), each candidate's subtopic then its `altSubs`.
    /// Feed `[topicID]` to `subtopicRail(evidence:)`.
    static func postSubtopics(
        input: FilingInput,
        memory: FilingMemory,
        ai: Categorizer.Suggestion? = nil,
        taxonomyOrder: [String] = Taxonomy.all.map(\.id),
        now: Date = .now
    ) -> [String: [String]] {
        let ranking = FilingSuggest.rank(input, memory: memory.aboutThePost, ai: ai,
                                         taxonomyOrder: taxonomyOrder, now: now, limit: taxonomyOrder.count)
        var out: [String: [String]] = [:]
        for candidate in ranking.candidates {
            let subs = [candidate.subcategory].compactMap { $0 } + candidate.altSubs
            if !subs.isEmpty { out[candidate.categoryID] = subs }
        }
        return out
    }

    // MARK: Tags

    /// A tag chip. `sparkle` marks an automatic suggestion for this post (✨).
    struct TagChip: Hashable, Sendable {
        enum Group: Int, Hashable, Sendable { case on, suggested, recent, library }
        let tag: String
        let isOn: Bool
        let sparkle: Bool
        let group: Group
    }

    /// The Tags rail (after the "+ Tag" chip): the tags that are on, then the
    /// suggestions for this post (✨), then tags you used recently in this
    /// topic, then every tag in your library A–Z. Lowercased and trimmed,
    /// each once. A site name is never offered, but one that is on stays.
    /// A tag that is on and also suggested wears the ✨ too.
    static func tagRail(on: [String], suggested: [String], recent: [String], library: [String]) -> [TagChip] {
        let sparkly = Set(suggested.map(key))
        var out: [TagChip] = []
        var seen = Set<String>()
        func add(_ tags: [String], _ group: TagChip.Group, offered: Bool) {
            for raw in tags {
                let tag = key(raw)
                guard !tag.isEmpty, !(offered && Platform.isSiteName(tag)), seen.insert(tag).inserted else { continue }
                out.append(TagChip(tag: tag, isOn: group == .on, sparkle: sparkly.contains(tag), group: group))
            }
        }
        add(on, .on, offered: false)
        add(suggested, .suggested, offered: true)
        add(recent, .recent, offered: true)
        add(library.sorted(by: azLess), .library, offered: true)
        return out
    }

    /// How many tags the Tags row offers besides those already on.
    static let tagLimit = 10

    /// The row a person sees, cut from `tagRail`: every tag that is on,
    /// everything in `keep` (already shown on this screen, so a chip never
    /// goes from under a finger), every suggestion for this post, then tags
    /// used recently in this topic, until `limit` are offered. The library is
    /// never listed here: typing searches it and "All tags" shows it.
    static func shortTagRail(_ rail: [TagChip], keep: Set<String> = [], limit: Int = tagLimit) -> [TagChip] {
        var offered = rail.count { !$0.isOn && keep.contains($0.tag) }
        return rail.filter { chip in
            if chip.isOn || keep.contains(chip.tag) { return true }
            guard chip.group != .library, offered < limit else { return false }
            offered += 1
            return true
        }
    }

    /// One letter of the A–Z list.
    struct TagGroup: Identifiable, Equatable, Sendable {
        let letter: String
        var tags: [String]
        var id: String { letter }
    }

    /// `tags` A–Z under their first letter (é under E); digits and anything
    /// else together under "#", first.
    static func tagGroups(_ tags: [String]) -> [TagGroup] {
        var byLetter: [String: [String]] = [:]
        for tag in tags.sorted(by: azLess) {
            let first = fold(String(tag.prefix(1))).uppercased()
            let isLetter = first.count == 1 && first.unicodeScalars.allSatisfy { ("A"..."Z").contains($0) }
            byLetter[isLetter ? first : "#", default: []].append(tag)
        }
        return byLetter.keys.sorted().map { TagGroup(letter: $0, tags: byLetter[$0] ?? []) }
    }

    /// The tag field's outcome for `raw`, without changing anything: cleaned
    /// like the web (`QuickFileRefine.cleanTag`); `.alreadyOn` when `isOn`,
    /// `.switchedOn` when it is one of `yours` (your library, or a tag this
    /// save had or you typed), `.added` otherwise. `TagLedger.enter` applies it.
    static func tagEntry(raw: String, isOn: (String) -> Bool, yours: (String) -> Bool) -> TagEntryOutcome {
        guard let tag = QuickFileRefine.cleanTag(raw) else { return .empty }
        if isOn(tag) { return .alreadyOn(tag) }
        return yours(tag) ? .switchedOn(tag) : .added(tag)
    }

    /// Every tag in a library, cleaned and once each: the `cap` most used
    /// (ties A–Z), returned A–Z. For `FilingSnapshot.allTags` and the app's
    /// own Tags rail.
    static func tagLibrary(_ tagLists: [[String]], cap: Int? = nil) -> [String] {
        var counts: [String: Int] = [:]
        for tags in tagLists {
            for tag in Set(tags.map(key)) where !tag.isEmpty { counts[tag, default: 0] += 1 }
        }
        var kept = Array(counts.keys)
        if let cap, kept.count > cap {
            kept = Array(counts.sorted { a, b in
                a.value != b.value ? a.value > b.value : FilingParity.less(a.key, b.key)
            }.prefix(max(0, cap)).map(\.key))
        }
        return kept.sorted(by: azLess)
    }

    // MARK: Search

    /// The rail's search: items whose name starts with `query` first, then
    /// those that contain it, each group in the order given. Ignores case,
    /// accents, surrounding spaces and a leading "#". An empty query keeps
    /// everything.
    static func filter<T>(_ items: [T], query: String, name: (T) -> String) -> [T] {
        let needle = fold(query.replacingOccurrences(of: "#", with: ""))
        guard !needle.isEmpty else { return items }
        var starts: [T] = []
        var contains: [T] = []
        for item in items {
            let hay = fold(name(item))
            if hay.hasPrefix(needle) { starts.append(item) }
            else if hay.contains(needle) { contains.append(item) }
        }
        return starts + contains
    }

    /// `filter` over plain strings.
    static func filter(_ items: [String], query: String) -> [String] {
        filter(items, query: query) { $0 }
    }

    // MARK: Private

    private static func key(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A–Z as people read it ("Item 2" before "Item 10"), then code points.
    private static func azLess(_ a: String, _ b: String) -> Bool {
        let order = a.localizedStandardCompare(b)
        return order == .orderedSame ? FilingParity.less(a, b) : order == .orderedAscending
    }
}

/// Keeps a rail's order fixed while the screen is up, so a chip never moves
/// under a finger. The first order shown for a key (a topic id) is kept;
/// later calls keep those chips where they were, drop the ones that went,
/// and add new ones at the end, except tags typed new (`insertFirst`), which
/// lead. Returning to a topic finds its order as it was left.
struct RailOrder: Sendable {
    private var shown: [String: [String]] = [:]
    private var pinnedFirst: [String: [String]] = [:]

    init() {}

    /// `fresh` (ids in today's preferred order) arranged as first shown.
    mutating func order(_ fresh: [String], for key: String) -> [String] {
        let firsts = (pinnedFirst[key] ?? []).filter(fresh.contains)
        let before = shown[key] ?? []
        let kept = before.filter { fresh.contains($0) && !firsts.contains($0) }
        let added = fresh.filter { !before.contains($0) && !firsts.contains($0) }
        let row = firsts + kept + added
        shown[key] = row
        return row
    }

    /// `order` for chips identified by `id`.
    mutating func arrange<T>(_ chips: [T], for key: String, id: (T) -> String) -> [T] {
        var byID: [String: T] = [:]
        for chip in chips where byID[id(chip)] == nil { byID[id(chip)] = chip }
        return order(chips.map(id), for: key).compactMap { byID[$0] }
    }

    /// A tag typed new: it leads this rail from now on, newest first.
    mutating func insertFirst(_ id: String, for key: String) {
        pinnedFirst[key, default: []].removeAll { $0 == id }
        pinnedFirst[key, default: []].insert(id, at: 0)
    }
}
