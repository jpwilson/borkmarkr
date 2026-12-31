import SwiftUI

// The filing screen's sections, under the wheel: Subtopics, Tags, the status
// line, the readout, Title, Note, the Done bar, and the dock that keeps
// whatever is being typed just above the keyboard.
//
// Views only. Each takes plain values, bindings and closures (never the
// screen's state object), so it can be built and photographed alone
// (DEBUG `-filingSections`). In Core: the share extension uses them too.

// MARK: - Typing above the keyboard

/// The four fields that take typing. Each is drawn in the dock while it has
/// focus; its section's copy in the page is a button that docks it.
enum FilingFocus: Hashable, Sendable {
    case tagField, subtopicSearch, title, note
}

/// Handed to the docked section: which field, the focus to bind it to, and
/// how to close the keyboard (focus goes, the dock goes, the page stays).
struct FilingTyping {
    let field: FilingFocus
    let focus: FocusState<FilingFocus?>.Binding
    let close: () -> Void

    /// Keep the keyboard after Return (a field may resign on submit).
    func keep() { focus.wrappedValue = field }
}

/// Handed to the page: which field is docked (nil: none, the keyboard is
/// down), and how the page's readout closes the keyboard and brings the
/// wheel back into view.
struct FilingPageTyping {
    let field: FilingFocus?
    let closeToWheel: () -> Void

    var isTyping: Bool { field != nil }
}

/// The page, with typing kept above the keyboard.
///
/// The 1.4 lesson (DECISIONS.md, "Typing a tag under the wheel"): keyboard
/// avoidance inside a ScrollView is not stable once text changes, and a
/// field there slid behind the keys. So no field that takes typing ever
/// lives in the ScrollView: the field being typed in is drawn in the bottom
/// safe-area inset, which rides on the keyboard.
///
/// The page never goes away (I2, the owner: "it locks you in"). While
/// `docked` names a field:
/// - the page stays in the scroll view, live. The host folds the wheel
///   away (the readout stands in for it; a tap on it closes the keyboard
///   and scrolls back to the wheel) and draws the docked section's label in
///   its place (`FilingDockedLabel`), its field and chips being in the
///   dock. Every other chip in the page still works without closing
///   anything, and a tap on another field's place moves the typing there
///   with the keyboard up;
/// - `dock` draws that field's section in the bottom inset, and the final
///   button (`bar`) is not drawn: over the keyboard there is only the field
///   and its chips. The bar comes back when the keyboard goes;
/// - the page scrolls so the section being worked on shows above the dock
///   under the section before it (`reveal`);
/// - focus lands in the field as it docks (and again on the next turns if
///   it didn't take); if it still has no focus after about a second the
///   dock closes, so the page is never left with a field and no keyboard;
/// - losing focus for any reason ("Close keyboard", Return where it ends
///   typing, a drag down, the app going away) closes the dock, scrolled the
///   least that shows the section again (sections mark themselves with
///   `.id(FilingFocus)`), or back to the wheel when the readout closed it.
///
/// The host owns `docked` (the sections' "open" buttons set it). The dock
/// and the bar share one paper background with a hairline on top.
struct FilingDock<Page: View, Docked: View, Bar: View>: View {
    @Binding var docked: FilingFocus?
    var gutter: CGFloat
    let page: (FilingPageTyping) -> Page
    let dock: (FilingTyping) -> Docked
    let bar: Bar

    @FocusState private var focus: FilingFocus?
    /// The field focus is being moved into (a dock just opened or changed
    /// field): a focus loss then is the hand-over, not the person closing.
    @State private var landing: FilingFocus?
    /// The readout closed the keyboard: scroll to the wheel, not the section.
    @State private var toWheel = false

    private static var top: String { "FilingDock.top" }
    /// About a keyboard and a dock.
    private static var typingRoom: CGFloat { 480 }

    init(docked: Binding<FilingFocus?>, gutter: CGFloat = 20,
         @ViewBuilder page: @escaping (FilingPageTyping) -> Page,
         @ViewBuilder dock: @escaping (FilingTyping) -> Docked,
         @ViewBuilder bar: () -> Bar) {
        self._docked = docked
        self.gutter = gutter
        self.page = page
        self.dock = dock
        self.bar = bar()
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 0).id(Self.top)
                    page(FilingPageTyping(field: docked, closeToWheel: closeToWheel))
                    if docked != nil {
                        // `scrollTo` doesn't count the room the keyboard and
                        // the dock take at the bottom, so without this a
                        // section low on a short page can't be brought up.
                        Color.clear
                            .frame(height: Self.typingRoom)
                            .accessibilityHidden(true)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    if let field = docked {
                        dock(FilingTyping(field: field, focus: $focus, close: close))
                            .padding(.horizontal, gutter)
                            .padding(.top, 10)
                            .padding(.bottom, 8)
                            .id(DockedID(field: field))
                            .transition(.opacity)
                    } else {
                        bar
                            .transition(.opacity)
                    }
                }
                .background {
                    QuickFileStyle.paper
                        .overlay(alignment: .top) { QuickFileStyle.hairline.frame(height: 1) }
                        .ignoresSafeArea(edges: .bottom)
                }
            }
            .onChange(of: focus) { _, now in
                guard now == nil, let field = docked else { return }
                // A field may drop focus for a moment on Return and take it
                // back (`FilingTyping.keep`), or while the typing moves to
                // another field; only a loss that lasts closes.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(150))
                    if focus == nil, docked == field, landing != field { close() }
                }
            }
            .onChange(of: docked) { old, new in
                if let new {
                    // Focus goes in at once (the field may not be drawn yet:
                    // `land` tries again), so a loss on the hand-over from
                    // another field is not taken for the person closing.
                    land(new)
                    // Docked, or the typing moved: the section and the ones
                    // around it above the dock (`lead`), once laid out and
                    // again once the keyboard is up.
                    Task { @MainActor in
                        await Task.yield()
                        reveal(new, proxy)
                        try? await Task.sleep(for: .milliseconds(450))
                        guard docked == new else { return }
                        withAnimation(.easeOut(duration: 0.2)) { reveal(new, proxy) }
                    }
                    return
                }
                focus = nil
                let wheel = toWheel
                toWheel = false
                guard let old else { return }
                // Once the wheel is back, and again once the keyboard has
                // gone (a no-op when the section is already in view).
                Task { @MainActor in
                    await Task.yield()
                    if wheel { proxy.scrollTo(Self.top, anchor: .top) } else { proxy.scrollTo(old) }
                    try? await Task.sleep(for: .milliseconds(400))
                    guard docked == nil else { return }
                    withAnimation(.easeOut(duration: 0.2)) {
                        if wheel { proxy.scrollTo(Self.top, anchor: .top) } else { proxy.scrollTo(old) }
                    }
                }
            }
        }
    }

    /// What tops the page while `field` is docked: the section before it,
    /// so the one being worked on sits under its neighbour, with the next
    /// one after it. Subtopics and Tags are near the top, so the page shows
    /// from the saved row and the readout.
    ///
    /// Anchored at the top: the bottom of what shows depends on the
    /// keyboard and the dock, and a `scrollTo` anchor counts the area
    /// behind them.
    private func reveal(_ field: FilingFocus, _ proxy: ScrollViewProxy) {
        switch field {
        case .subtopicSearch, .tagField: proxy.scrollTo(Self.top, anchor: .top)
        case .title: proxy.scrollTo(FilingFocus.tagField, anchor: .top)
        case .note: proxy.scrollTo(FilingFocus.title, anchor: .top)
        }
    }

    private func land(_ field: FilingFocus) {
        landing = field
        focus = field
        Task { @MainActor in
            await Task.yield()
            if docked == field, focus != field { focus = field }
            try? await Task.sleep(for: .milliseconds(250))
            if docked == field, focus != field { focus = field }
            try? await Task.sleep(for: .milliseconds(750))
            if landing == field { landing = nil }
            if docked == field, focus != field { close() }
        }
    }

    private func close() {
        focus = nil
        guard docked != nil else { return }
        withAnimation(.easeOut(duration: 0.2)) { docked = nil }
    }

    private func closeToWheel() {
        toWheel = true
        close()
    }
}

/// The docked copy's identity, apart from the page copy's anchor.
private struct DockedID: Hashable {
    let field: FilingFocus
}

extension View {
    /// The page copy of a section marks itself for `FilingDock` to scroll
    /// back to; the docked copy doesn't, so the two never share an id.
    @ViewBuilder
    func filingAnchor(_ field: FilingFocus, inPage: Bool) -> some View {
        if inPage { self.id(field) } else { self }
    }
}

// MARK: - Shared bits

/// The sections' small-caps label ("TITLE", "NOTE").
struct FilingLabel: View {
    let text: String
    var style: QuickFileStyle
    @ScaledMetric(relativeTo: .caption) private var size: CGFloat = 12.5

    var body: some View {
        Text(text)
            .font(style.ui(size, .semibold))
            .kerning(0.9)
            .foregroundStyle(QuickFileStyle.ink)
            .accessibilityAddTraits(.isHeader)
    }
}

/// "Close keyboard": at the right end of every docked field, the one way
/// to finish typing that is always on screen. What was typed stays where it
/// is. Never the final button (over a keyboard, "Done" means this).
struct CloseKeyboardButton: View {
    let action: () -> Void

    static let label = "Close keyboard"

    var body: some View {
        Button(action: action) {
            Image(systemName: "keyboard.chevron.compact.down")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(QuickFileStyle.ink)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(QuickFilePressStyle())
        .accessibilityLabel(Self.label)
        .accessibilityIdentifier(Self.label)
    }
}

/// The page's copy of the section whose field is in the dock: its label
/// only, so the chips (or the field) are drawn once, in the dock, and the
/// page keeps its order and its anchor for scrolling.
struct FilingDockedLabel: View {
    let text: String
    let field: FilingFocus
    var style: QuickFileStyle = .system

    @ScaledMetric(relativeTo: .caption) private var size: CGFloat = 12.5

    var body: some View {
        HStack(spacing: 8) {
            FilingLabel(text: text, style: style)
            Spacer(minLength: 8)
            Text("Typing below")
                .font(style.ui(size * 1.05, .medium))
                .foregroundStyle(QuickFileStyle.inkSecondary)
            Image(systemName: "arrow.down")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(QuickFileStyle.inkSecondary)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(text.capitalized), typing below")
        .accessibilityIdentifier("Docked label")
        .filingAnchor(field, inPage: true)
    }
}

/// A white field surface with the hairline, as the app's text fields.
private struct FieldSurface: ViewModifier {
    var focused = false
    var style: QuickFileStyle

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(focused ? style.accent.opacity(0.7) : QuickFileStyle.hairline,
                                  lineWidth: focused ? 1.5 : 1)
            )
    }
}

// MARK: - Subtopics

/// "SUBTOPICS · 18": the topic's subtopics in one sideways row (likely ones
/// first, then A–Z, as `chips` gives them; the order is the caller's, kept
/// with `RailOrder`). Off chips in the topic's tint and deep; the selected
/// one deep, white, with a check; ✨ on the ones about the post. Tapping the
/// selected chip again clears it. The row keeps the selection in view.
///
/// With `typing` (the docked copy) the label row is the search field "Find
/// a subtopic": the row filters as you type, and when nothing matches
/// exactly a trailing chip offers "+ Add “…” as a subtopic of Fitness".
/// Return picks the first match (or adds), then closes. Without `onAdd`
/// (the share sheet, which can't create a custom subtopic) there is no add
/// chip, and Return with no match does nothing.
struct SubtopicSection: View {
    let topicID: String
    let chips: [FilingOrder.SubChip]
    let selected: String?
    @Binding var query: String
    @Binding var expanded: Bool
    /// The nudge's key; the topic id unless given.
    var nudgeKey: String?
    var nudges: RailNudges?
    var typing: FilingTyping?
    var style: QuickFileStyle = .system
    let onToggle: (String) -> Void
    /// A new subtopic of this topic, as typed (trimmed). Nil: no adding.
    let onAdd: ((String) -> Void)?
    /// The magnifier: dock the search.
    let onOpen: () -> Void

    @ScaledMetric(relativeTo: .subheadline) private var chipFont: CGFloat = 14.5
    @ScaledMetric(relativeTo: .subheadline) private var chipHeight: CGFloat = 44

    private var topicName: String { QuickFileCopy.topicName(topicID) }
    private var palette: CategoryPalette { QuickFileStyle.palette(for: topicID) }
    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var visible: [FilingOrder.SubChip] {
        typing == nil ? chips : FilingOrder.filter(chips, query: query) { $0.name }
    }

    /// Nothing is called exactly what was typed.
    private var offersAdd: Bool {
        onAdd != nil && typing != nil && !trimmed.isEmpty
            && !chips.contains { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    var body: some View {
        let byName = Dictionary(chips.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        QuickFileChipRail(
            label: "SUBTOPICS", count: "\(chips.count)", noun: "subtopics",
            ids: visible.map(\.name),
            expandedIDs: chips.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending },
            expanded: $expanded,
            target: selected.map { RailTarget(id: $0) },
            nudgeKey: nudgeKey ?? topicID, nudges: nudges,
            search: typing.map { typing in
                RailSearch(prompt: "Find a subtopic", text: $query, typing: typing,
                           identifier: "Subtopic search", onSubmit: { submit(typing) })
            },
            style: style,
            onSearch: onOpen,
            leading: { EmptyView() },
            trailing: {
                if offersAdd {
                    addChip
                } else if chips.isEmpty, typing == nil {
                    Text(onAdd == nil ? "None yet." : "None yet. Search to add one.")
                        .font(style.ui(chipFont, .medium))
                        .foregroundStyle(QuickFileStyle.inkSecondary)
                        .frame(height: chipHeight)
                }
            },
            chip: { name in
                if let chip = byName[name] { subtopicChip(chip) }
            }
        )
        .filingAnchor(.subtopicSearch, inPage: typing == nil)
        .accessibilityLabel("Subtopics")
    }

    private func isSelected(_ name: String) -> Bool {
        selected?.caseInsensitiveCompare(name) == .orderedSame
    }

    private func subtopicChip(_ chip: FilingOrder.SubChip) -> some View {
        let on = isSelected(chip.name)
        return Button { onToggle(chip.name) } label: {
            HStack(spacing: 6) {
                if on {
                    Image(systemName: "checkmark")
                        .font(.system(size: chipFont * 0.82, weight: .semibold))
                } else if chip.fromPost {
                    Image(systemName: "sparkles")
                        .font(.system(size: chipFont * 0.8, weight: .semibold))
                }
                Text(Self.shortName(chip.name))
                    .font(style.ui(chipFont, .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(on ? Color.white : palette.deep)
            .padding(.horizontal, 15)
            .frame(height: chipHeight)
            .background(Capsule().fill(on ? palette.deep : palette.tint))
            .overlay(QuickFileTopEdge(base: Capsule(), depth: 1.5).fill(Color.white.opacity(on ? 0.28 : 0.7)))
            .shadow(color: on ? palette.deep.opacity(0.22) : QuickFileDepth.warm.opacity(0.10),
                    radius: on ? 6 : 4, y: on ? 6 : 3)
            .contentShape(Capsule())
        }
        .buttonStyle(QuickFilePressStyle())
        .fixedSize()
        .animation(.easeOut(duration: 0.15), value: on)
        .accessibilityLabel(chip.fromPost ? "\(chip.name), about this post" : chip.name)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityHint(on ? QuickFileCopy.clearSubtopic : QuickFileCopy.fileUnder(topicID, chip.name))
    }

    /// A chip's words, cut at 32 characters: a very long subtopic (an old
    /// or custom one) must not fill the row and push every other chip out
    /// of reach. VoiceOver still reads the whole name.
    static func shortName(_ name: String, limit: Int = 32) -> String {
        name.count <= limit ? name : String(name.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    private var addChip: some View {
        Button { add() } label: {
            HStack(spacing: 4) {
                Image(systemName: "plus")
                    .font(.system(size: chipFont * 0.9, weight: .semibold))
                Text("Add “\(trimmed)” as a subtopic of \(topicName)")
                    .font(style.ui(chipFont, .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(palette.deep)
            .padding(.horizontal, 14)
            .frame(height: chipHeight)
            .overlay(Capsule().strokeBorder(palette.deep.opacity(0.45),
                                            style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
            .contentShape(Capsule())
        }
        .buttonStyle(QuickFilePressStyle())
        .fixedSize()
        .accessibilityLabel("Add “\(trimmed)” as a subtopic of \(topicName)")
        .accessibilityIdentifier("Add subtopic")
    }

    private func add() {
        guard !trimmed.isEmpty, let onAdd else { return }
        onAdd(trimmed)
        query = ""
        typing?.close()
    }

    /// Return: the first match (unless it is already the selection), or add
    /// what was typed; an empty field just closes.
    private func submit(_ typing: FilingTyping) {
        guard !trimmed.isEmpty else { return typing.close() }
        if let first = visible.first {
            if !isSelected(first.name) { onToggle(first.name) }
            query = ""
            typing.close()
        } else if onAdd != nil {
            add()
        } else {
            // Nothing to pick and nothing to add: keep the field and the
            // keyboard (the field resigns on Return by itself).
            typing.keep()
        }
    }
}

// MARK: - Tags

/// The last thing the tag field did, for the line under it, the scroll and
/// the pulse. A new `token` each time, so the same outcome twice pulses twice.
struct TagEcho: Equatable, Sendable {
    let outcome: TagEntryOutcome
    let token: Int
}

/// "TAGS · 2 on": "+ Tag" (dashed) first, then the few tags `chips` gives
/// (`FilingOrder.shortTagRail`, kept in place with `RailOrder`). Black = on,
/// sand = off, ✨ on the automatic ones; a tap switches. Typing completes from
/// `all`, every tag in the library; the chevron sets `expanded`, and the host
/// shows `TagLibraryList`.
///
/// "+ Tag" and the magnifier both dock the same field, "Find or add a tag"
/// (`typing` set): typing filters the row; Return (or the field's +, or the
/// trailing "+ Add #…" chip) calls `onEnter` and keeps the field for the next
/// one; Return on an empty field closes it. Under the field, one line reports
/// `echo` ("Added #name", "#name is one of your tags. Switched on.", "#name is
/// already on this save."); its chip scrolls into view and pulses, and a new
/// tag (first in the row) also glows briefly.
struct TagSection: View {
    let chips: [FilingOrder.TagChip]
    /// Every tag. A closure, because it is long and only typing needs it.
    let all: () -> [FilingOrder.TagChip]
    @Binding var query: String
    @Binding var expanded: Bool
    var echo: TagEcho?
    var nudgeKey: String
    var nudges: RailNudges?
    var typing: FilingTyping?
    var style: QuickFileStyle = .system
    let onToggle: (String) -> Void
    /// Return with text: the host applies it (`TagLedger.enter`, then
    /// `RailOrder.insertFirst` for `.added`) and sets `echo`.
    let onEnter: (String) -> Void
    /// "+ Tag" or the magnifier: dock the field.
    let onOpen: () -> Void

    @ScaledMetric(relativeTo: .subheadline) private var chipFont: CGFloat = 14.5
    @ScaledMetric(relativeTo: .subheadline) private var chipHeight: CGFloat = 44
    /// The echo, a moment after it arrives: the row has refiltered and
    /// scrolled, so the chip exists to pulse.
    @State private var pulsed: TagEcho?

    private var cleaned: String? { QuickFileRefine.cleanTag(query) }

    /// More matches than anyone reads; "All tags" has the rest.
    private static let matchLimit = 40

    var body: some View {
        let searching = typing != nil && cleaned != nil
        let pool = searching ? all() : chips
        let visible = searching
            ? Array(FilingOrder.filter(pool, query: query) { $0.tag }.prefix(Self.matchLimit)) : chips
        let offersAdd = searching && !pool.contains { $0.tag == cleaned }
        let byTag = Dictionary(visible.map { ($0.tag, $0) }, uniquingKeysWith: { a, _ in a })
        VStack(alignment: .leading, spacing: 0) {
            QuickFileChipRail(
                label: "TAGS", count: "\(chips.count { $0.isOn }) on", noun: "tags",
                ids: visible.map(\.tag),
                expanded: $expanded, opensList: true,
                target: echo.flatMap { echo in echo.outcome.tag.map { RailTarget(id: $0, token: echo.token) } },
                nudgeKey: nudgeKey, nudges: nudges,
                search: typing.map { typing in
                    RailSearch(prompt: QuickFileCopy.findTag, text: $query, typing: typing,
                               identifier: QuickFileCopy.newTag, addLabel: QuickFileCopy.addTagButton,
                               message: echo.flatMap { echo in
                                   echo.outcome.message.map {
                                       RailSearch.Message(text: $0, identifier: "Tag message", token: echo.token)
                                   }
                               },
                               onSubmit: { submit(typing) })
                },
                style: style,
                onSearch: onOpen,
                leading: {
                    if typing == nil { newTagChip }
                },
                trailing: {
                    if offersAdd, let cleaned { addChip(cleaned) }
                },
                chip: { tag in
                    if let chip = byTag[tag] { tagChip(chip) }
                }
            )
        }
        .filingAnchor(.tagField, inPage: typing == nil)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(QuickFileCopy.tagsLabel)
        .task(id: echo?.token) {
            guard let echo else { return }
            try? await Task.sleep(for: .milliseconds(320))
            pulsed = echo
        }
        .onChange(of: echo) { _, echo in
            // VoiceOver hears the line too.
            if let message = echo?.outcome.message {
                AccessibilityNotification.Announcement(message).post()
            }
        }
    }

    private func submit(_ typing: FilingTyping) {
        guard cleaned != nil else { return typing.close() }
        onEnter(query)
        query = ""
        typing.keep()
    }

    /// "+ Tag"; "+ #runn" while a half-typed tag waits in the field (the
    /// keyboard was closed on it: it is entered with the bookmark, and a tap
    /// opens the field on it again).
    private var newTagChip: some View {
        Button(action: onOpen) {
            HStack(spacing: 3) {
                Image(systemName: "plus")
                    .font(.system(size: chipFont * 0.95, weight: .medium))
                Text(cleaned.map { "#\($0)" } ?? "Tag")
                    .font(style.ui(chipFont * 0.97, .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(QuickFileStyle.inkSecondary)
            .padding(.leading, 11)
            .padding(.trailing, 14)
            .frame(height: chipHeight)
            .overlay(Capsule().strokeBorder(Brand.dashed, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
            .contentShape(Capsule())
        }
        .buttonStyle(QuickFilePressStyle())
        .fixedSize()
        .accessibilityLabel(QuickFileCopy.newTag)
        .accessibilityValue(cleaned.map { "#\($0), not added yet" } ?? "")
    }

    private func addChip(_ tag: String) -> some View {
        Button { if let typing { submit(typing) } } label: {
            HStack(spacing: 3) {
                Image(systemName: "plus")
                    .font(.system(size: chipFont * 0.9, weight: .semibold))
                Text("Add #\(tag)")
                    .font(style.ui(chipFont * 0.97, .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(style.accentDeep)
            .padding(.horizontal, 13)
            .frame(height: chipHeight)
            .overlay(Capsule().strokeBorder(style.accent.opacity(0.55),
                                            style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
            .contentShape(Capsule())
        }
        .buttonStyle(QuickFilePressStyle())
        .fixedSize()
        .accessibilityLabel("Add #\(tag)")
        .accessibilityIdentifier("Add tag chip")
    }

    /// On: ink, white, a leading ✓ (as on a picked subtopic), a faded "#".
    /// Off: sand, ink, a secondary "#". ✨ before the "#" when the app put it
    /// there, on or off.
    private func tagChip(_ chip: FilingOrder.TagChip) -> some View {
        let pulse = pulsed?.outcome.tag == chip.tag ? pulsed?.token ?? 0 : 0
        let fresh: Int = {
            guard let pulsed, case .added(let tag) = pulsed.outcome, tag == chip.tag else { return 0 }
            return pulsed.token
        }()
        return Button { onToggle(chip.tag) } label: {
            HStack(spacing: 4) {
                if chip.isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: chipFont * 0.8, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.trailing, 1)
                }
                if chip.sparkle {
                    Image(systemName: "sparkles")
                        .font(.system(size: chipFont * 0.78, weight: .semibold))
                        .foregroundStyle(chip.isOn ? Color.white.opacity(0.8) : QuickFileStyle.inkSecondary)
                }
                (Text("#").foregroundColor(chip.isOn ? Color.white.opacity(0.6) : QuickFileStyle.inkSecondary)
                 + Text(chip.tag).foregroundColor(chip.isOn ? Color.white : QuickFileStyle.ink))
                    .font(style.ui(chipFont * 0.97, .semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 13)
            .frame(height: chipHeight)
            .background(Capsule().fill(chip.isOn ? QuickFileStyle.ink : Brand.sand))
            .overlay(QuickFileTopEdge(base: Capsule(), depth: 1.5)
                .fill(Color.white.opacity(chip.isOn ? 0.18 : 0.7)))
            .shadow(color: chip.isOn ? QuickFileStyle.ink.opacity(0.18) : QuickFileDepth.warm.opacity(0.10),
                    radius: chip.isOn ? 6 : 4, y: chip.isOn ? 6 : 3)
            .modifier(TagGlow(trigger: fresh, color: style.accent))
            .modifier(TagPulse(trigger: pulse))
            .contentShape(Capsule())
        }
        .buttonStyle(QuickFilePressStyle())
        .fixedSize()
        .animation(.easeOut(duration: 0.15), value: chip.isOn)
        .accessibilityLabel(QuickFileCopy.tagChip(chip.tag))
        .accessibilityValue(chip.sparkle ? "suggested" : "")
        .accessibilityAddTraits(chip.isOn ? .isSelected : [])
    }
}

/// A chip swells and settles once each time `trigger` changes. A colour
/// flash instead of the swell under Reduce Motion.
private struct TagPulse: ViewModifier {
    let trigger: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: CGFloat(1), trigger: trigger) { view, value in
            view
                .scaleEffect(reduceMotion ? 1 : value)
                .brightness(reduceMotion ? Double(value - 1) * 1.5 : 0)
        } keyframes: { _ in
            SpringKeyframe(1.14, duration: 0.18, spring: .snappy)
            SpringKeyframe(1, duration: 0.35, spring: .bouncy)
        }
    }
}

/// A new tag's brief highlight: an accent ring that fades.
private struct TagGlow: ViewModifier {
    let trigger: Int
    let color: Color

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: 0.0, trigger: trigger) { view, value in
            view.overlay(Capsule().strokeBorder(color, lineWidth: 2.5).padding(-3).opacity(value))
        } keyframes: { _ in
            LinearKeyframe(1, duration: 0.1)
            LinearKeyframe(1, duration: 0.9)
            LinearKeyframe(0, duration: 0.6)
        }
    }
}

// MARK: - Status line and readout

/// The one line above the wheel: "✨ Our guess for this post" with its
/// reason in secondary, "Filed by you", or "Not filed yet. Spin to pick a
/// topic." (`QuickFileCopy.Status`). Given `aiSuggestion`
/// (`QuickFileCopy.aiSuggests`), a chip beside it applies the late answer;
/// when both don't fit on one line, the chip goes under.
struct FilingStatusLine: View {
    let status: QuickFileCopy.Status
    var aiSuggestion: String?
    var style: QuickFileStyle = .system
    var onAI: () -> Void = {}

    @ScaledMetric(relativeTo: .subheadline) private var font: CGFloat = 15

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                line(reason: true)
                chip
            }
            HStack(spacing: 10) {
                line(reason: false)
                chip
            }
            VStack(spacing: 6) {
                line(reason: false)
                chip
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var tone: Color {
        status == .notFiled ? QuickFileStyle.inkSecondary : style.accentDeep
    }

    /// One line; the reason is left out when it doesn't fit (VoiceOver
    /// still hears it).
    private func line(reason: Bool) -> some View {
        var text = Text(status.line).foregroundColor(tone)
        if let symbol = status.symbol {
            text = Text(Image(systemName: symbol)).foregroundColor(tone) + Text(" ") + text
        }
        if reason, let because = status.reason {
            text = text + Text(" · \(because)").foregroundColor(QuickFileStyle.inkSecondary)
        }
        return text
            .font(style.ui(font, .semibold))
            .lineLimit(reason ? 1 : 2)
            .fixedSize(horizontal: reason, vertical: false)
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(status.spoken)
            .accessibilityIdentifier("Status line")
    }

    @ViewBuilder
    private var chip: some View {
        if let aiSuggestion {
            Button(action: onAI) {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                    Text(aiSuggestion).lineLimit(1)
                }
                .font(style.ui(font * 0.9, .semibold))
                .foregroundStyle(style.accentDeep)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .background(Color.white, in: Capsule())
                .overlay(Capsule().strokeBorder(QuickFileStyle.hairline, lineWidth: 1))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(QuickFilePressStyle())
            .fixedSize()
            .accessibilityHint("Files it there")
        }
    }
}

/// "Fitness › Mobility", big, in Bricolage, under the wheel; it follows the
/// wheel as it turns. Just "Fitness" without a subtopic, "Not filed yet"
/// without a topic. `compact` is the one line that stands in for the wheel
/// while a field is docked; given `onTap`, a tap on it closes the keyboard
/// and brings the wheel back.
struct FilingReadout: View {
    let topicID: String?
    let subtopic: String?
    var compact = false
    var style: QuickFileStyle = .system
    var onTap: (() -> Void)?

    @ScaledMetric(relativeTo: .title2) private var big: CGFloat = 26
    @ScaledMetric(relativeTo: .headline) private var small: CGFloat = 17

    var body: some View {
        if let onTap {
            Button(action: onTap) {
                HStack(spacing: 8) {
                    line
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.up.circle")
                        .font(.system(size: small, weight: .medium))
                        .foregroundStyle(QuickFileStyle.inkSecondary)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(QuickFilePressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityHint("Closes the keyboard and shows the wheel")
            .accessibilityIdentifier("Readout")
        } else {
            line
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("Readout")
        }
    }

    @ViewBuilder
    private var line: some View {
        let size = compact ? small : big
        Group {
            if let topicID {
                let name = Text(QuickFileCopy.topicName(topicID)).foregroundColor(QuickFileStyle.ink)
                if let subtopic {
                    name + Text(" › ").foregroundColor(QuickFileStyle.inkSecondary)
                        + Text(subtopic).foregroundColor(QuickFileStyle.ink)
                } else {
                    name
                }
            } else {
                Text(QuickFileCopy.notFiled).foregroundColor(QuickFileStyle.inkSecondary)
            }
        }
        .font(style.display(size))
        .lineLimit(compact ? 1 : 2)
        .minimumScaleFactor(0.75)
        .multilineTextAlignment(.center)
        .frame(maxWidth: onTap == nil ? .infinity : nil)
        .animation(.easeOut(duration: 0.15), value: subtopic)
    }
}

// MARK: - Title and note

/// "TITLE" and the save's title. In the page, a field-shaped button showing
/// it (up to two lines); a tap docks the real field with the cursor in it.
/// Docked (`typing` set), up to three lines; Return (no line breaks in a
/// title) or "Close keyboard" closes.
struct FilingTitleField: View {
    @Binding var title: String
    var typing: FilingTyping?
    var style: QuickFileStyle = .system
    let onOpen: () -> Void

    /// An empty title: the save has none of its own yet (a title the app
    /// made from the post is not offered as one, `FilingState`).
    static let placeholder = "Add your own title"

    @ScaledMetric(relativeTo: .body) private var font: CGFloat = 16.5

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            FilingLabel(text: "TITLE", style: style)
            if let typing {
                HStack(spacing: 4) {
                    TextField(Self.placeholder, text: lineless(typing), axis: .vertical)
                        .font(style.ui(font, .medium))
                        .foregroundStyle(QuickFileStyle.ink)
                        .lineLimit(1...3)
                        .submitLabel(.done)
                        .focused(typing.focus, equals: .title)
                        .modifier(FieldSurface(focused: true, style: style))
                        .accessibilityIdentifier("Title field")
                    CloseKeyboardButton(action: typing.close)
                        .padding(.trailing, -8)
                }
            } else {
                Button(action: onOpen) {
                    Text(title.isEmpty ? Self.placeholder : title)
                        .font(style.ui(font, .medium))
                        .foregroundStyle(title.isEmpty ? QuickFileStyle.inkSecondary : QuickFileStyle.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .modifier(FieldSurface(style: style))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Title")
                .accessibilityValue(title.isEmpty ? Self.placeholder : title)
                .accessibilityHint("Double-tap to edit")
                .accessibilityIdentifier("Title")
            }
        }
        .filingAnchor(.title, inPage: typing == nil)
    }

    /// Return closes instead of breaking the line (`FilingTitleInput`).
    private func lineless(_ typing: FilingTyping) -> Binding<String> {
        Binding {
            title
        } set: { new in
            let change = FilingTitleInput.apply(old: title, new: new)
            if change.text != title { title = change.text }
            if change.returned { typing.close() }
        }
    }
}

/// What a change in the title field means.
///
/// Return is a new line break, not any line break: a stored title can hold
/// some (X's `Name on X: "…\n\n…"`), and the field writes its value back as
/// it takes focus. 1.5 (27) took that write-back for Return: the field
/// closed the moment it opened and the title lost its line breaks.
enum FilingTitleInput {
    /// `returned`: a line break was typed (the field closes); the text is
    /// then the old one, without it.
    static func apply(old: String, new: String) -> (text: String, returned: Bool) {
        let breaks = { (s: String) in s.reduce(0) { $1 == "\n" ? $0 + 1 : $0 } }
        if breaks(new) > breaks(old) { return (old, true) }
        return (new, false)
    }
}

/// "NOTE": a text box, "Why did you keep this?", no switch. Text in the box
/// is the note; an empty box is no note. In the page it shows the note (up
/// to five lines) and, only when there is text, the date control. Docked it
/// grows to five lines and scrolls past that; "Close keyboard" closes (Return
/// is a new line).
struct FilingNoteField: View {
    @Binding var note: String
    @Binding var date: Date
    var typing: FilingTyping?
    var style: QuickFileStyle = .system
    let onOpen: () -> Void

    static let placeholder = "Why did you keep this?"

    @ScaledMetric(relativeTo: .body) private var font: CGFloat = 16.5
    @ScaledMetric(relativeTo: .footnote) private var metaFont: CGFloat = 14

    private var hasText: Bool { !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            FilingLabel(text: "NOTE", style: style)
            if let typing {
                HStack(spacing: 4) {
                    TextField(Self.placeholder, text: $note, axis: .vertical)
                        .font(style.ui(font, .regular))
                        .foregroundStyle(QuickFileStyle.ink)
                        .lineLimit(2...5)
                        .focused(typing.focus, equals: .note)
                        .modifier(FieldSurface(focused: true, style: style))
                        .accessibilityIdentifier("Note field")
                    CloseKeyboardButton(action: typing.close)
                        .padding(.trailing, -8)
                }
            } else {
                Button(action: onOpen) {
                    Text(hasText ? note : Self.placeholder)
                        .font(style.ui(font, .regular))
                        .foregroundStyle(hasText ? QuickFileStyle.ink : QuickFileStyle.inkSecondary)
                        .lineLimit(5)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: font * 2.6, alignment: .topLeading)
                        .modifier(FieldSurface(style: style))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Note")
                .accessibilityValue(hasText ? note : "Empty")
                .accessibilityHint("Double-tap to write why you kept this")
                .accessibilityIdentifier("Note")
                if hasText {
                    DatePicker(selection: $date, displayedComponents: .date) {
                        Text("Note date")
                            .font(style.ui(metaFont, .medium))
                            .foregroundStyle(QuickFileStyle.inkSecondary)
                    }
                    .tint(style.accent)
                    .padding(.top, 2)
                    .transition(.opacity)
                }
            }
        }
        .filingAnchor(.note, inPage: typing == nil)
        .animation(.easeOut(duration: 0.15), value: hasText)
    }
}

// MARK: - Done

/// The one final button: a plain coral pill, full width, pinned at the
/// bottom, not drawn while the keyboard is up. No band, no timer; nothing
/// closes by itself. `FilingDock` draws the paper and hairline behind it.
/// It says "Bookmark" for a new bookmark (the Add sheet, the share sheet)
/// and "Done" in "Edit save", always with the identifier
/// `QuickFileCopy.finishID` ("filing-finish").
///
/// The topic lists' "Use Sports › Cycling" is the same pill with its own
/// `title` (one line, truncated in the middle), `identifier` and `hint`;
/// `isEnabled` false draws it faded and inert ("Pick a topic").
struct FilingDoneBar: View {
    var style: QuickFileStyle = .system
    var gutter: CGFloat = 20
    var title: String = QuickFileCopy.done
    var isEnabled = true
    var identifier: String? = nil
    var hint: String = QuickFileCopy.doneHint
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var font: CGFloat = 17

    /// B's coral shadow, rgba(200,80,40,.28).
    private static let glow = Color(.sRGB, red: 200 / 255, green: 80 / 255, blue: 40 / 255, opacity: 0.28)

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(style.ui(min(font, 30), .semibold))
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity)
                .frame(height: max(54, min(font, 30) + 26))
                .background(Capsule().fill(style.accent))
                .overlay(QuickFileTopEdge(base: Capsule(), depth: 1.5).fill(Color.white.opacity(0.4)))
                .shadow(color: isEnabled ? Self.glow : .clear, radius: 10, y: 8)
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(Capsule())
        }
        .buttonStyle(QuickFilePressStyle())
        .disabled(!isEnabled)
        .accessibilityHint(hint)
        .accessibilityIdentifier(identifier ?? "")
        .padding(.horizontal, gutter)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }
}
