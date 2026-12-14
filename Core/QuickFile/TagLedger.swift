import Foundation

/// Honest tags: every tag on the filing screen, where it came from, whether
/// it is on, and whether the person has touched it.
///
/// **Origins.**
/// - `.existing`: the save had it when the screen opened.
/// - `.post`: from the post itself, whatever topic it goes under: its own
///   hashtags (`Categorizer.postHashtags`) and the AI's tags.
/// - `.guesser(topicID)`: the on-device guesser's tags for one topic
///   (`Categorizer.tagsByTopic`).
/// - `.person`: typed in the tag field.
///
/// A tag offered by more than one source keeps the strongest origin:
/// existing, then person, then post, then guesser.
///
/// **Rules.**
/// - Only `.post` tags and `.guesser` tags of the selected topic are
///   switched on by themselves, and only when they arrive before the person
///   has changed anything (`anyChange`). Tags that arrive after a change are
///   offered (✨) but left off (`held`), and stay off until the person
///   switches them on.
/// - When the selection changes, every untouched `.guesser` tag that isn't
///   held is on exactly when its topic is the one selected: spinning away
///   switches a topic's tags off, spinning back switches them on again.
/// - `.existing` and `.person` tags, and any tag the person switched or
///   typed (`touched`), are never changed by the app.
///
/// Lives as long as the screen. A value type: the host keeps it in its
/// state and writes `on` (the app) or `removed` (the Share Extension, which
/// can't see the save's own tags: `BookmarkDraft.tagsRemoved`).
struct TagLedger: Equatable, Sendable {

    enum Origin: Hashable, Sendable {
        case existing
        case post
        case guesser(String)
        case person

        /// Higher wins when two sources offer the same tag.
        fileprivate var strength: Int {
            switch self {
            case .existing: return 3
            case .person: return 2
            case .post: return 1
            case .guesser: return 0
            }
        }
    }

    struct Entry: Equatable, Sendable {
        let tag: String
        var origin: Origin
        var on: Bool
        /// The person switched or typed it: theirs from now on.
        var touched: Bool
        /// Arrived after the person changed something: offered, never
        /// switched on by the app.
        var held: Bool
        /// It was on at some point while the screen was up.
        fileprivate(set) var wasOn: Bool
    }

    /// Every tag, in the order it first arrived.
    private(set) var entries: [Entry] = []
    /// The topic selected on the wheel; nil for "Not filed yet".
    private(set) var selected: String?
    /// The person has changed something on the screen (a topic, a subtopic,
    /// a tag, the title or the note). Late tags are held off after this.
    private(set) var anyChange = false

    /// The save's own tags, on, and the topic the screen opens on.
    init(existing: [String] = [], selected: String?) {
        self.selected = selected
        for raw in existing {
            guard let tag = Self.clean(raw), index(of: tag) == nil else { continue }
            entries.append(Entry(tag: tag, origin: .existing, on: true, touched: false, held: false, wasOn: true))
        }
    }

    // MARK: Reading

    /// The tags that are on, in arrival order: what gets written.
    var on: [String] { entries.filter(\.on).map(\.tag) }

    /// Tags that were on during this screen and are off now: what the share
    /// sheet sends as `tagsRemoved`. A tag only ever offered is not in it,
    /// so a tag of yours the extension can't see is never taken off.
    var removed: [String] { entries.filter { $0.wasOn && !$0.on }.map(\.tag) }

    /// The suggestions for this post, for the rail's ✨ group: `.post` tags
    /// and the selected topic's `.guesser` tags, on or off. Another topic's
    /// guesser tags are not offered.
    var suggested: [String] {
        entries.filter { entry in
            switch entry.origin {
            case .post: return true
            case .guesser(let topic): return topic == selected
            case .existing, .person: return false
            }
        }.map(\.tag)
    }

    /// Every tag a person would call theirs: the save's, and typed ones.
    var yours: [String] {
        entries.filter { $0.origin == .existing || $0.origin == .person }.map(\.tag)
    }

    func entry(_ tag: String) -> Entry? {
        guard let tag = Self.clean(tag), let index = index(of: tag) else { return nil }
        return entries[index]
    }

    func isOn(_ tag: String) -> Bool { entry(tag)?.on ?? false }

    /// Put there by the app, not the person: wears the ✨.
    func isAutomatic(_ tag: String) -> Bool {
        guard let entry = entry(tag), !entry.touched else { return false }
        switch entry.origin {
        case .post, .guesser: return true
        case .existing, .person: return false
        }
    }

    // MARK: The app's offers

    /// Tags from a source. `.post` tags switch on, and `.guesser(t)` ones
    /// when `t` is selected, but only before any change and when `switchOn`
    /// (pass false to offer without switching on, e.g. editing a save);
    /// otherwise they are held off. Site names and empty tags are dropped.
    /// True when `on` changed, so the host writes.
    @discardableResult
    mutating func offer(_ tags: [String], origin: Origin, switchOn: Bool = true) -> Bool {
        let before = on
        let allowed = switchOn && !anyChange
        for raw in tags {
            guard let tag = Self.clean(raw), !Platform.isSiteName(tag) else { continue }
            let wanted = allowed && wantsOn(origin)
            if let index = index(of: tag) {
                var entry = entries[index]
                guard !entry.touched, origin.strength > entry.origin.strength else { continue }
                entry.origin = origin
                if wanted, !entry.held, !entry.on { entry.on = true; entry.wasOn = true }
                entries[index] = entry
            } else {
                entries.append(Entry(tag: tag, origin: origin, on: wanted, touched: false,
                                     held: !allowed, wasOn: wanted))
            }
        }
        return on != before
    }

    /// The guesser's tags for every topic at once (`Categorizer.tagsByTopic`),
    /// topics A–Z by id so arrival order is stable.
    @discardableResult
    mutating func offer(byTopic: [String: [String]], switchOn: Bool = true) -> Bool {
        var changed = false
        for topic in byTopic.keys.sorted(by: FilingParity.less) {
            if offer(byTopic[topic] ?? [], origin: .guesser(topic), switchOn: switchOn) { changed = true }
        }
        return changed
    }

    // MARK: The person's actions

    /// The wheel settled on another topic (`nil`: "Not filed yet"). Applies
    /// the guesser rule; counts as a change when `byPerson`. True when `on`
    /// changed.
    @discardableResult
    mutating func selectionChanged(to topic: String?, byPerson: Bool = true) -> Bool {
        if byPerson { anyChange = true }
        selected = topic
        let before = on
        for index in entries.indices {
            guard case .guesser(let owner) = entries[index].origin,
                  !entries[index].touched, !entries[index].held else { continue }
            let want = owner == topic
            if entries[index].on != want {
                entries[index].on = want
                if want { entries[index].wasOn = true }
            }
        }
        return on != before
    }

    /// Something other than a tag changed (the subtopic, the title, the
    /// note): late tags are held off from now on.
    mutating func noteChange() {
        anyChange = true
    }

    /// A chip tapped: on ↔ off, and the tag is the person's from now on. A
    /// tag the ledger doesn't hold (a library chip) joins as `.person`, on.
    mutating func toggle(_ raw: String) {
        guard let tag = Self.clean(raw) else { return }
        anyChange = true
        if let index = index(of: tag) {
            entries[index].on.toggle()
            entries[index].touched = true
            if entries[index].on { entries[index].wasOn = true }
        } else {
            entries.append(Entry(tag: tag, origin: .person, on: true, touched: true, held: false, wasOn: true))
        }
    }

    /// Return in the tag field: classifies what was typed
    /// (`FilingOrder.tagEntry`) and applies it. `library` is every tag you
    /// have. A tag only ever offered here (✨, off) and not in your library
    /// is `.added`; it switches on in place.
    mutating func enter(_ raw: String, library: Set<String>) -> TagEntryOutcome {
        let outcome = FilingOrder.tagEntry(raw: raw, isOn: { isOn($0) },
                                           yours: { library.contains($0) || yours.contains($0) })
        switch outcome {
        case .added(let tag), .switchedOn(let tag):
            anyChange = true
            if let index = index(of: tag) {
                entries[index].on = true
                entries[index].touched = true
                entries[index].wasOn = true
            } else {
                entries.append(Entry(tag: tag, origin: .person, on: true, touched: true, held: false, wasOn: true))
            }
        case .alreadyOn, .empty:
            break
        }
        return outcome
    }

    // MARK: Private

    private func wantsOn(_ origin: Origin) -> Bool {
        switch origin {
        case .post: return true
        case .guesser(let topic): return topic == selected
        case .existing, .person: return false
        }
    }

    private func index(of tag: String) -> Int? {
        entries.firstIndex { $0.tag == tag }
    }

    /// Trimmed and lowercased, as `QuickFileTags` keys tags; nil when empty.
    private static func clean(_ raw: String) -> String? {
        let tag = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return tag.isEmpty ? nil : tag
    }
}
