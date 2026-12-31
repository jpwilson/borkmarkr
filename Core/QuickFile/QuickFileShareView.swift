import SwiftUI

/// The Share Extension's filing screen: the app's filing screen
/// (`App/Screens/FilingScreen.swift`) rebuilt from the same Core parts,
/// because the extension can't use anything in `App/`.
///
/// Top to bottom, as in the app: "Saved to bookmarker", the saved row (the
/// post's title, its platform and creator), the status line (with "✨ AI
/// suggests …" when there is one), the wheel, the readout, Subtopics, Tags,
/// Title, Note, and one Done pinned at the bottom. No side quests here.
///
/// The save happened before this appeared (tap 1), so nothing here can lose
/// it; every change is written as it happens (`FilingState` through
/// `InboxFilingWriter`). **Nothing is timed and nothing closes by itself:**
/// the sheet stays until Done or a swipe.
///
/// **Typing** happens in `FilingDock`, just above the keyboard (no final
/// button while it is up), with the page still above it and live, the wheel
/// folded into a one-line readout.
///
/// **"All topics"** (the wheel's magnifier) swaps the screen for
/// `QuickFileMoreList` in place (no second sheet in an extension); a pick
/// comes back with that topic at the top of the wheel.
///
/// **Memory** (the extension is killed near 120 MB): no cover image is
/// fetched (the saved row shows the topic's art), and only the art for the
/// slabs near the ring's window is decoded (`QuickFileArt`, at most 24 kept).
struct QuickFileShareView: View {
    let session: QuickFileShareSession
    var style: QuickFileStyle
    /// Done. Anything half-typed has been entered and written by then; the
    /// host closes the sheet.
    let onDone: (String) -> Void

    @State private var docked: FilingFocus?
    @State private var subQuery = ""
    @State private var tagQuery = ""
    @State private var subExpanded = false
    @State private var tagExpanded = false
    @State private var echo: TagEcho?
    @State private var echoes = 0
    @State private var nudges = RailNudges()
    @State private var showingMore = false
    /// The screen's size with no keyboard, and the wheel sized from it once.
    @State private var resting = CGSize.zero
    @State private var diameter: CGFloat?

    /// Room the page needs at rest besides the wheel, as `FilingScreen`'s
    /// (the header here is about as tall as the app's), scaled with the text.
    @ScaledMetric(relativeTo: .subheadline) private var besideWheel: CGFloat = 520

    static let gutter: CGFloat = 20

    init(session: QuickFileShareSession, style: QuickFileStyle = .system,
         onDone: @escaping (String) -> Void) {
        self.session = session
        self.style = style
        self.onDone = onDone
    }

    private var state: FilingState { session.state }
    /// The topic at the top of the wheel, live while it spins.
    private var liveTopic: String? { state.wheel.selection.item.topicID }
    private var nudgeKey: String { state.topicID ?? "unfiled" }

    var body: some View {
        ZStack {
            QuickFileStyle.paper.ignoresSafeArea()
            if showingMore {
                QuickFileMoreList(topics: state.topics, subs: { session.subs(for: $0) }, style: style,
                                  current: state.topicID, currentSubtopic: state.subtopic,
                                  onPick: { pick($0, $1) }, onCancel: { hideMore() })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                screen
                    .opacity(tagExpanded ? 0 : 1)
                    .transition(.opacity)
            }
            if tagExpanded {
                TagLibraryList(chips: state.allTagChips, style: style,
                               onToggle: { state.toggleTag($0) }, onEnter: { _ = state.enterTag($0) },
                               onDone: { withAnimation(.easeOut(duration: 0.2)) { tagExpanded = false } })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .environment(\.colorScheme, .light)
        .onAppear {
            state.wheel.onMore = { showMore() }
        }
        .onChange(of: docked) { _, now in
            // The typing moved or the keyboard closed: the title and note
            // are written; a search is over; a half-typed tag stays (it is
            // entered with the bookmark, and shows on "+ Tag").
            if now != .subtopicSearch { subQuery = "" }
            if now != .tagField { echo = nil }
            state.commitText()
        }
        .onChange(of: tagQuery) { _, now in
            session.draftTag = now
        }
        .onChange(of: state.wheel.unwrapped, initial: true) { _, _ in preloadArt() }
    }

    private var screen: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, Self.gutter)
            FilingDock(docked: $docked, gutter: Self.gutter) { typing in
                page(typing)
            } dock: { typing in
                docked(typing)
            } bar: {
                if !tagExpanded {
                    FilingDoneBar(style: style, gutter: Self.gutter, title: QuickFileCopy.bookmark,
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
    }

    // MARK: The page

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Brand.toastCheck)
            Text(QuickFileCopy.saved)
                .font(style.ui(19, .semibold))
                .foregroundStyle(QuickFileStyle.ink)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 52)
        .padding(.top, 6)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// The whole page, always; while a field is docked the wheel folds into
    /// the one-line readout and the docked section shows only its label
    /// (`FilingDock`).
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
                    // One fixed height, so an arriving "AI suggests" chip never
                    // pushes the wheel down.
                    .frame(height: 30)
                    .zIndex(1)
                    .padding(.top, 4)
                QuickFileWheelView(wheel: state.wheel, style: style, diameter: wheelDiameter,
                                   actions: [QuickFileWheelAction(QuickFileCopy.bookmark, perform: done)])
                    .id(ObjectIdentifier(state.wheel))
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
        }
        .padding(.horizontal, Self.gutter)
        .padding(.top, 2)
        .padding(.bottom, 28)
    }

    /// The post, compact: the topic's art (no cover is fetched here), the
    /// title (following the Title field), and where it came from.
    private var savedRow: some View {
        let shown = state.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = session.saved
        let title = shown.isEmpty
            ? SavedContent.title(saved.title, body: saved.text,
                                 platform: (saved.platform ?? Platform.detect(from: saved.url)).rawValue)
            : shown
        return HStack(spacing: 12) {
            Group {
                if let topicID = liveTopic {
                    QuickFileArtDisc(topicID: topicID, size: 44, style: style)
                } else {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Brand.sand)
                        .overlay {
                            Image(systemName: "link")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Brand.sandInk)
                        }
                }
            }
            .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(style.ui(16, .semibold))
                    .foregroundStyle(QuickFileStyle.ink)
                    .lineLimit(1)
                Text(session.platformName)
                    .font(style.ui(13, .medium))
                    .foregroundStyle(QuickFileStyle.inkSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .frame(minHeight: 62)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(QuickFileStyle.hairline, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("Saved row")
        .animation(.easeOut(duration: 0.2), value: shown)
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
                // No "+ Add … as a subtopic" here: the extension can't
                // create a custom subtopic, so a typed name would reach the
                // app as one its topic doesn't list.
                onAdd: nil,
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

    // MARK: Flow

    /// Done: a tag half-typed in the field is entered, the title and note
    /// are written, the filing becomes the person's, then the host closes.
    private func done() {
        guard !session.closed else { return }
        session.draftTag = tagQuery
        tagQuery = ""
        onDone(session.done())
    }

    private func showMore() {
        docked = nil
        withAnimation(.easeOut(duration: 0.22)) { showingMore = true }
    }

    private func hideMore() {
        withAnimation(.easeOut(duration: 0.2)) { showingMore = false }
    }

    private func pick(_ topicID: String, _ subtopic: String?) {
        withAnimation(.easeOut(duration: 0.2)) { showingMore = false }
        state.pick(topicID: topicID, subtopic: subtopic)
    }

    // MARK: Size

    private var wheelDiameter: CGFloat {
        diameter ?? Self.wheelDiameter(resting, besideWheel: besideWheel)
    }

    /// From the resting size, which the keyboard and the text never change.
    private func measure(_ size: CGSize) {
        guard size.width > 0, size.height > 0,
              abs(size.width - resting.width) > 1 || abs(size.height - resting.height) > 1 else { return }
        resting = size
        diameter = Self.wheelDiameter(size, besideWheel: besideWheel)
    }

    /// `FilingScreen.wheelDiameter`: at most 300 pt; less when the phone is
    /// narrower (its width less 140) or shorter (its resting height less what
    /// the page needs beside the wheel); never under 232.
    static func wheelDiameter(_ size: CGSize, besideWheel: CGFloat) -> CGFloat {
        guard size.width > 0 else { return 260 }
        let byWidth = size.width - 140
        let byHeight = size.height > 0 ? size.height - besideWheel : byWidth
        return max(232, min(300, byWidth, byHeight))
    }

    /// Only the art near the window: the seven on the ring and two either side.
    private func preloadArt() {
        let wheel = state.wheel
        QuickFileArt.preload((-2...8).compactMap { wheel.entry(atSeat: $0).item.topicID })
    }
}
