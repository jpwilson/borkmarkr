import SwiftUI

/// The filing screen: one page that shows, and writes as it changes, where a
/// save goes and what is on it. DESIGN.md's sketch, top to bottom: the host's
/// header, the saved row, the status line (with "✨ AI suggests …" when the
/// state has one), the wheel, the readout, Subtopics, Tags, Title, Note,
/// Side quest, and the one Done pinned at the bottom.
///
/// Everything is read from and written through `state` (`FilingState`); the
/// view keeps only what is on screen for a moment (search texts, which rail
/// is expanded, which field is docked, the tag field's last message). Nothing
/// closes by itself: the host decides what Done does.
///
/// **Typing** never happens in the scroll view: `FilingDock` draws the field
/// being typed in (tag field, subtopic search, title, note) just above the
/// keyboard, with "Close keyboard" at its right end and no final button.
/// The page stays above it, live, with the wheel folded into a one-line
/// readout. Moving or closing the typing writes the title and note at once
/// (`commitText`).
///
/// **The wheel** is sized from the screen's resting size (no keyboard):
/// 286 pt on a 440 × 956 phone, where the wheel, both rails and the Title
/// field sit above Done and the Note has started; 232 (the floor, where the
/// page scrolls instead) on 402- and 390-wide phones (`wheelDiameter`).
/// Typing, the keyboard and the text in the fields never resize it. At
/// accessibility text sizes the wheel draws its ranked list instead.
///
/// Used by the Add sheet; "Edit save" is meant to use it as it is, with its
/// own header and closures.
struct FilingScreen<Header: View>: View {
    let state: FilingState
    /// The save the screen is filing: its cover, creator and platform.
    let bookmark: Bookmark
    /// A short line after the creator in the saved row ("couldn't read the
    /// page"), or nil.
    var rowNote: String?
    /// Side quests to offer (live, not archived), newest first.
    let quests: [Mission]
    /// The wheel's "All topics" seat. The host presents `TopicPickerSheet`
    /// and hands its pick to `state.pick(topicID:subtopic:)`.
    let onAllTopics: () -> Void
    /// "+ New side quest". The host creates it, then `state.toggleQuest`s it.
    let onNewQuest: () -> Void
    /// The final button. Anything half-typed has been entered and written
    /// by then.
    let onDone: () -> Void
    /// What the final button says: "Bookmark" for a new one (the Add
    /// sheet), "Done" in "Edit save".
    let finishTitle: String
    let header: Header

    @Environment(\.accent) private var accent

    @State private var docked: FilingFocus?
    @State private var subQuery = ""
    @State private var tagQuery = ""
    @State private var subExpanded = false
    @State private var tagExpanded = false
    @State private var echo: TagEcho?
    @State private var echoes = 0
    @State private var nudges = RailNudges()
    /// The screen's size with no keyboard, and the wheel sized from it once.
    @State private var resting = CGSize.zero
    @State private var diameter: CGFloat?

    /// Room the page needs, at rest, besides the wheel: the saved row and
    /// status line above it, then the readout, Subtopics, Tags and the Title
    /// field and the top of the Note under it, and the pinned Done.
    /// Measured from the walk on 440, 402 and 390 wide phones (FilingScreen
    /// UI test) and scaled with the text, so larger text gets a smaller
    /// wheel rather than pushing the rails under Done.
    @ScaledMetric(relativeTo: .subheadline) private var besideWheel: CGFloat = 520

    static var gutter: CGFloat { Tokens.gutter }

    init(state: FilingState, bookmark: Bookmark, rowNote: String? = nil, quests: [Mission],
         onAllTopics: @escaping () -> Void, onNewQuest: @escaping () -> Void,
         finishTitle: String = QuickFileCopy.bookmark,
         onDone: @escaping () -> Void, @ViewBuilder header: () -> Header) {
        self.state = state
        self.bookmark = bookmark
        self.rowNote = rowNote
        self.quests = quests
        self.onAllTopics = onAllTopics
        self.onNewQuest = onNewQuest
        self.finishTitle = finishTitle
        self.onDone = onDone
        self.header = header()
    }

    private var style: QuickFileStyle { .app(accent) }
    /// The topic at the top of the wheel, live while it spins.
    private var liveTopic: String? { state.wheel.selection.item.topicID }
    private var nudgeKey: String { state.topicID ?? "unfiled" }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, Self.gutter)
            FilingDock(docked: $docked, gutter: Self.gutter) { typing in
                page(typing)
            } dock: { typing in
                docked(typing)
            } bar: {
                if !tagExpanded {
                    FilingDoneBar(style: style, gutter: Self.gutter, title: finishTitle,
                                  identifier: QuickFileCopy.finishID, action: done)
                }
            }
            .background {
                // The resting size: the keyboard doesn't change it.
                GeometryReader { geometry in
                    Color.clear
                        .onAppear { measure(geometry.size) }
                        .onChange(of: geometry.size) { _, size in measure(size) }
                }
                .ignoresSafeArea(.keyboard)
            }
        }
        // Gone to the eye and to VoiceOver while "All tags" is over it.
        .opacity(tagExpanded ? 0 : 1)
        .background(QuickFileStyle.paper)
        .overlay {
            if tagExpanded {
                TagLibraryList(chips: state.allTagChips, style: style,
                               onToggle: { state.toggleTag($0) }, onEnter: { _ = state.enterTag($0) },
                               onDone: { withAnimation(.easeOut(duration: 0.2)) { tagExpanded = false } })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onChange(of: docked) { _, now in
            // The typing moved or the keyboard closed: the title and note
            // are written; a search is over; a half-typed tag stays (it is
            // entered with the bookmark, and shows on "+ Tag").
            if now != .subtopicSearch { subQuery = "" }
            if now != .tagField { echo = nil }
            state.commitText()
        }
        .onChange(of: state.wheel.unwrapped, initial: true) { _, _ in preloadArt() }
        .task {
            // `-filingAllTags` (DEBUG): "All tags" open, for the captures.
            if ScreenshotDefaults.filingAllTags {
                try? await Task.sleep(for: .seconds(1.5))
                tagExpanded = true
            }
            // `-filingTag <text>` (DEBUG): a tag being typed, for the captures.
            guard let typed = ScreenshotDefaults.filingTag else { return }
            try? await Task.sleep(for: .seconds(1.5))
            docked = .tagField
            tagQuery = typed
        }
    }

    // MARK: The page

    /// The whole page, always. While a field is docked the wheel (and the
    /// status line over it) folds away and the readout stands in for it,
    /// and the docked section shows only its label; everything else stays
    /// live (`FilingDock`).
    private func page(_ typing: FilingPageTyping) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            savedRow
            if typing.isTyping {
                FilingReadout(topicID: liveTopic, subtopic: liveSubtopic, compact: true, style: style,
                              onTap: typing.closeToWheel)
                    .padding(.top, 6)
            } else {
                FilingStatusLine(status: state.status, aiSuggestion: state.aiSuggestion?.line, style: style,
                                 onAI: { state.applySuggestion() })
                    // One fixed height, so the "AI suggests" chip arriving
                    // (its 44 pt target is taller than the line) never pushes
                    // the wheel down; the target overhangs a little, on top.
                    .frame(height: 30)
                    .zIndex(1)
                    .padding(.top, 4)
                QuickFileWheelView(wheel: state.wheel, style: style, diameter: wheelDiameter,
                                   actions: [QuickFileWheelAction(finishTitle, perform: done)])
                    .id(ObjectIdentifier(state.wheel))
                    #if DEBUG
                    .overlay(alignment: .topLeading) {
                        Color.clear.frame(width: 1, height: 1)
                            .accessibilityElement()
                            .accessibilityIdentifier("Resting height")
                            .accessibilityLabel("\(Int(resting.height))")
                    }
                    #endif
                    .frame(maxWidth: .infinity)
                FilingReadout(topicID: liveTopic, subtopic: liveSubtopic, style: style)
            }
            Group {
                if typing.field == .subtopicSearch {
                    FilingDockedLabel(text: "SUBTOPICS", field: .subtopicSearch, style: style)
                } else {
                    subtopics(typing: nil)
                }
            }
            .accessibilityIdentifier("Subtopics section")
            .padding(.top, 2)
            Group {
                if typing.field == .tagField {
                    FilingDockedLabel(text: "TAGS", field: .tagField, style: style)
                } else {
                    tags(typing: nil)
                }
            }
            .accessibilityIdentifier("Tags section")
            .padding(.top, 2)
            Group {
                if typing.field == .title {
                    FilingDockedLabel(text: "TITLE", field: .title, style: style)
                } else {
                    FilingTitleField(title: titleBinding, style: style) { docked = .title }
                }
            }
            .padding(.top, 6)
            Group {
                if typing.field == .note {
                    FilingDockedLabel(text: "NOTE", field: .note, style: style)
                } else {
                    FilingNoteField(note: noteBinding, date: noteDateBinding, style: style) { docked = .note }
                }
            }
            .padding(.top, 12)
            SideQuestRow(quests: quests, selected: state.questIDs, style: style, edge: Self.gutter,
                         onToggle: { state.toggleQuest($0) }, onNew: onNewQuest)
                .padding(.top, 18)
        }
        .padding(.horizontal, Self.gutter)
        .padding(.top, 6)
        .padding(.bottom, 28)
    }

    /// The thing itself, compact: cover, title, who made it. The title is
    /// the screen's own, so it follows the Title field.
    private var savedRow: some View {
        let shown = state.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let platform = bookmark.platform
        let creator = bookmark.displayAuthor ?? bookmark.url?.host ?? platform.name
        let meta = creator == platform.name ? creator : "\(creator) · \(platform.name)"
        return HStack(spacing: 12) {
            CoverImage(url: bookmark.imageURL, topicID: state.topicID)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: Tokens.thumbRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 0) {
                // No title of the person's own: the one the card shows, not
                // the raw stored one ("Name on X: \"…\"").
                Text(shown.isEmpty ? cardTitle : shown)
                    .textRole(.cardTitle, color: Tokens.ink)
                    .lineLimit(1)
                (Text(meta) + Text(rowNote.map { " · \($0)" } ?? ""))
                    .textRole(.meta)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .frame(minHeight: 62)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(radius: Tokens.cardRadius)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("Saved row")
        .animation(.easeOut(duration: 0.2), value: shown)
    }

    private var cardTitle: String {
        bookmark.face == .words ? bookmark.wordsCardTitle : bookmark.displayTitle
    }

    // MARK: Sections

    @ViewBuilder
    private func docked(_ typing: FilingTyping) -> some View {
        switch typing.field {
        case .subtopicSearch: subtopics(typing: typing)
        case .tagField: tags(typing: typing)
        case .title: FilingTitleField(title: titleBinding, typing: typing, style: style) {}
        case .note: FilingNoteField(note: noteBinding, date: noteDateBinding, typing: typing, style: style) {}
        }
    }

    @ViewBuilder
    private func subtopics(typing: FilingTyping?) -> some View {
        if let topicID = state.topicID {
            SubtopicSection(
                topicID: topicID, chips: state.subtopicChips, selected: state.subtopic,
                query: $subQuery, expanded: $subExpanded,
                nudgeKey: nudgeKey, nudges: nudges, typing: typing, style: style,
                onToggle: { state.tapSubtopic($0) },
                onAdd: { state.addSubtopic($0) },
                onOpen: { docked = .subtopicSearch })
        } else {
            // Not filed: the section is there, and says what it waits for.
            VStack(alignment: .leading, spacing: 8) {
                FilingLabel(text: "SUBTOPICS", style: style)
                    .frame(minHeight: 44)
                Text("Spin to a topic to see its subtopics.")
                    .font(style.ui(14.5, .medium))
                    .foregroundStyle(QuickFileStyle.inkSecondary)
                    .frame(minHeight: 44, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Subtopics")
        }
    }

    private func tags(typing: FilingTyping?) -> some View {
        TagSection(
            chips: sparkled(state.tagChips), all: { sparkled(state.allTagChips) },
            query: $tagQuery, expanded: $tagExpanded, echo: echo,
            nudgeKey: nudgeKey, nudges: nudges, typing: typing, style: style,
            onToggle: { state.toggleTag($0) },
            onEnter: enterTag,
            onOpen: { docked = .tagField })
    }

    /// The state's chips, with ✨ also on a tag the app switched on.
    private func sparkled(_ chips: [FilingOrder.TagChip]) -> [FilingOrder.TagChip] {
        let ledger = state.ledger
        return chips.map { chip in
            let sparkle = chip.sparkle || (chip.isOn && ledger.isAutomatic(chip.tag))
            guard sparkle != chip.sparkle else { return chip }
            return FilingOrder.TagChip(tag: chip.tag, isOn: chip.isOn, sparkle: sparkle, group: chip.group)
        }
    }

    private func enterTag(_ raw: String) {
        let outcome = state.enterTag(raw)
        guard outcome != .empty else { return }
        echoes += 1
        echo = TagEcho(outcome: outcome, token: echoes)
    }

    /// The readout's subtopic: the selected one, once the wheel is at rest
    /// on its topic.
    private var liveSubtopic: String? {
        liveTopic == state.topicID ? state.subtopic : nil
    }

    private var titleBinding: Binding<String> {
        Binding { state.title } set: { state.setTitle($0) }
    }

    private var noteBinding: Binding<String> {
        Binding { state.note } set: { state.setNote($0) }
    }

    private var noteDateBinding: Binding<Date> {
        Binding { state.noteDate } set: { state.setNoteDate($0) }
    }

    // MARK: Done

    /// A tag half-typed in the field is entered (it is on screen, on
    /// "+ Tag", so it is what the person meant), the title and note are
    /// written, then the host closes.
    private func done() {
        if !tagQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            _ = state.enterTag(tagQuery)
            tagQuery = ""
        }
        state.commitText()
        onDone()
    }

    // MARK: Size

    private var wheelDiameter: CGFloat {
        diameter ?? Self.wheelDiameter(resting, besideWheel: besideWheel)
    }

    /// From the resting size, which the keyboard and the text never change
    /// (the sheet settling into place can, once, as it first lays out).
    private func measure(_ size: CGSize) {
        guard size.width > 0, size.height > 0,
              abs(size.width - resting.width) > 1 || abs(size.height - resting.height) > 1 else { return }
        resting = size
        diameter = Self.wheelDiameter(size, besideWheel: besideWheel)
    }

    /// At most 300 pt; less when the phone is narrower (its width less 140)
    /// or shorter (its resting height less what the page needs beside the
    /// wheel); never under 232, where the page scrolls instead.
    static func wheelDiameter(_ size: CGSize, besideWheel: CGFloat) -> CGFloat {
        guard size.width > 0 else { return 260 }
        let byWidth = size.width - 140
        let byHeight = size.height > 0 ? size.height - besideWheel : byWidth
        return max(232, min(300, byWidth, byHeight))
    }

    /// The art near the window: the seven on the ring and two either side.
    private func preloadArt() {
        let wheel = state.wheel
        QuickFileAppArt.preload((-2...8).compactMap { wheel.entry(atSeat: $0).item.topicID })
    }
}
