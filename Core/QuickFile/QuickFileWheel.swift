import Foundation
import Observation

/// One thing the wheel can hold: a topic, or "Not filed yet" (the empty slab
/// that leads when there is no guess about the post).
enum WheelItem: Hashable, Sendable {
    case unfiled
    case topic(String)

    /// The topic id, nil for "Not filed yet".
    var topicID: String? {
        if case .topic(let id) = self { return id }
        return nil
    }
}

/// One entry of the wheel's list, with its mark: ✨ the app's guess for this
/// post, ✓ yours (the filing a save already had), or nothing.
struct WheelEntry: Hashable, Sendable {
    enum Mark: Hashable, Sendable { case guess, yours, none }

    let item: WheelItem
    var mark: Mark

    init(_ item: WheelItem, mark: Mark = .none) {
        self.item = item
        self.mark = mark
    }
}

/// The spinning wheel's state, without any drawing.
///
/// **A window onto a list.** `entries` is an ordered list that wraps around
/// (`QuickFileWheelList` builds it: the guess, your recent topics, then
/// every other topic A–Z). Seven slabs, seats 0–6 clockwise from 12 o'clock,
/// show `entries[position]` through `entries[position + 6]`; seat 7 (10:30)
/// is "All topics", fixed and not in the list. Whatever is at seat 0 is the
/// selection: there is no separate "chosen" step.
///
/// **Turning.** `turn(_:)` moves `position` live, one 45° detent at a time,
/// while a finger drags; positive is clockwise, which brings the entry
/// *before* the top one to the top (`position -= detents`). `settle()` is
/// called once the ring comes to rest and fires `onSettle` once, with the
/// selection, if it differs from the last settle. `spin(toSeat:)`, `step(_:)`
/// and `jump(to:)` turn and settle in one go. The host writes the topic on
/// `onSettle`, never on every detent.
///
/// **Nothing moves under a thumb.** Any touch or turn sets `touched`, and
/// after that `redeal` (a late answer replacing the list) does nothing.
///
/// **Two modes.** `.refine` (the filing screen, the share sheet) stays live
/// for good. `.once` (triage) files once: a tap-spin files on landing,
/// `confirm()` (a hub tap) files the selection, and then the wheel folds
/// and ignores everything until `unfold()` (Undo).
///
/// `position` is `unwrapped` modulo the list's length. A view draws slab
/// `k` (any integer) at `(k - unwrapped) * 45°` and identifies it by `k`, so
/// a slab keeps its identity across the wrap.
@MainActor @Observable
final class QuickFileWheel {

    enum Mode: Sendable {
        /// Triage: one filing and the wheel folds.
        case once
        /// The filing screen and the share sheet: the top seat is the filing.
        case refine
    }

    /// Seats 0–6 hold slabs.
    static let slabSeats = 7
    /// Seat 7, at 10:30: "All topics". Fixed; not in the list.
    static let allTopicsSeat = 7
    /// Degrees between seats.
    static let detent: Double = 45

    let mode: Mode
    /// The ordered list. Never empty.
    private(set) var entries: [WheelEntry]
    /// Turns since the list was dealt, unwrapped: never wraps.
    private(set) var unwrapped = 0
    /// A finger came down, or anything changed. Blocks `redeal`.
    private(set) var touched = false
    /// `.once`: what was filed. The wheel is folded while it is set.
    private(set) var filed: WheelItem?
    /// Bumps on every `redeal` that changed the list, so a view can crossfade.
    private(set) var revision = 0

    /// Fires once per settle that lands somewhere new: the topic to write.
    @ObservationIgnored var onSettle: (WheelItem) -> Void = { _ in }
    /// `.once` only: the selection was filed (tap-spin landing or `confirm`).
    @ObservationIgnored var onConfirm: (WheelItem) -> Void = { _ in }
    /// "All topics" was asked for.
    @ObservationIgnored var onMore: () -> Void = {}

    /// What the last settle landed on (the dealt top entry to begin with).
    @ObservationIgnored private var settledOn: WheelItem

    init(entries: [WheelEntry], mode: Mode = .refine) {
        let list = entries.isEmpty ? [WheelEntry(.unfiled)] : entries
        self.entries = list
        self.mode = mode
        self.settledOn = list[0].item
    }

    // MARK: Reading

    /// The index at the top seat.
    var position: Int { Self.wrap(unwrapped, entries.count) }

    /// The entry at the top seat: the filing.
    var selection: WheelEntry { entries[position] }

    /// `.once` with a filing: nothing more is taken.
    var isFolded: Bool { mode == .once && filed != nil }

    /// The list index at seat `seat` (0–6; any integer works, wrapping).
    func seatIndex(_ seat: Int) -> Int { Self.wrap(unwrapped + seat, entries.count) }

    /// The entry at seat `seat`.
    func entry(atSeat seat: Int) -> WheelEntry { entries[seatIndex(seat)] }

    /// The entry slab `k` shows, for an unwrapped slab number (see the type).
    func entry(unwrapped k: Int) -> WheelEntry { entries[Self.wrap(k, entries.count)] }

    /// The first index holding `item`, if the list has it.
    func index(of item: WheelItem) -> Int? { entries.firstIndex { $0.item == item } }

    // MARK: Acting

    /// A finger is down. Freezes the list before anything moves.
    func touch() {
        guard !isFolded, !touched else { return }
        touched = true
    }

    /// Moves `detents` seats live, without settling. Positive is clockwise:
    /// the entry before the top one comes to the top.
    func turn(_ detents: Int) {
        guard !isFolded, detents != 0 else { return }
        touch()
        unwrapped -= detents
    }

    /// The ring has come to rest. Fires `onSettle` once if the selection
    /// differs from the last settle; true when it did.
    @discardableResult
    func settle() -> Bool {
        guard !isFolded else { return false }
        let item = selection.item
        guard item != settledOn else { return false }
        settledOn = item
        onSettle(item)
        return true
    }

    /// A tap on the slab at seat `seat` (1–6): spins it to the top and
    /// settles. In `.once` it then files what landed. Seat 7 is "All topics".
    func spin(toSeat seat: Int) {
        guard !isFolded else { return }
        if seat == Self.allTopicsSeat { return more() }
        guard (0..<Self.slabSeats).contains(seat) else { return }
        touch()
        if seat != 0 { turn(-seat) }
        settle()
        if mode == .once { file() }
    }

    /// One entry on, for VoiceOver's adjust (positive = increment, the next
    /// entry in the list) or a hardware key. Settles at once.
    func step(_ by: Int) {
        guard !isFolded, by != 0 else { return }
        turn(-by)
        settle()
    }

    /// Brings `item` to the top by the shortest way round and settles: a
    /// pick in "All topics", or the AI chip. A topic the list doesn't hold
    /// is inserted just after the current top. Never files in `.once`.
    func jump(to item: WheelItem) {
        guard !isFolded else { return }
        touch()
        if let target = index(of: item) {
            let count = entries.count
            var delta = Self.wrap(target - position, count)
            if delta > count / 2 { delta -= count }
            unwrapped += delta
        } else {
            // The list grows by one, so slab numbers restart from here.
            let top = position
            entries.insert(WheelEntry(item), at: top + 1)
            unwrapped = top + 1
        }
        settle()
    }

    /// The hub: in `.once` files the selection. In `.refine` it only opens
    /// "All topics" when the selection is "Not filed yet"; true when it did
    /// something (a view gives a press bump otherwise).
    @discardableResult
    func confirm() -> Bool {
        guard !isFolded else { return false }
        touch()
        if mode == .once {
            file()
            return true
        }
        guard selection.item == .unfiled else { return false }
        more()
        return true
    }

    /// Opens "All topics".
    func more() {
        guard !isFolded else { return }
        touch()
        onMore()
    }

    /// `.once`: Undo. The wheel takes input again, on the same entry.
    func unfold() {
        guard filed != nil else { return }
        filed = nil
    }

    /// A new list from a late answer, only while nothing has been touched:
    /// the top resets to the new first entry. Does not fire `onSettle` (the
    /// host that redeals writes the new guess itself). True when applied.
    @discardableResult
    func redeal(_ entries: [WheelEntry]) -> Bool {
        guard !touched, !isFolded, !entries.isEmpty else { return false }
        guard entries != self.entries || unwrapped != 0 else { return false }
        self.entries = entries
        unwrapped = 0
        settledOn = entries[0].item
        revision &+= 1
        return true
    }

    /// Changes the mark on every entry holding `item` (the AI chip marks its
    /// topic ✨; an edit marks the current filing ✓).
    func mark(_ item: WheelItem, as mark: WheelEntry.Mark) {
        for index in entries.indices where entries[index].item == item && entries[index].mark != mark {
            entries[index].mark = mark
        }
    }

    // MARK: VoiceOver

    /// "Fitness, our guess, 1 of 52".
    var spokenValue: String {
        var parts: [String] = []
        switch selection.item {
        case .unfiled: parts.append(QuickFileCopy.notFiled)
        case .topic(let id): parts.append(QuickFileCopy.topicName(id))
        }
        switch selection.mark {
        case .guess: parts.append("our guess")
        case .yours: parts.append("filed by you")
        case .none: break
        }
        parts.append("\(position + 1) of \(entries.count)")
        return parts.joined(separator: ", ")
    }

    // MARK: Private

    private func file() {
        guard mode == .once, filed == nil else { return }
        let item = selection.item
        filed = item
        onConfirm(item)
    }

    private static func wrap(_ value: Int, _ count: Int) -> Int {
        guard count > 0 else { return 0 }
        return ((value % count) + count) % count
    }
}
