#if DEBUG
import SwiftUI

/// `-filingSections` (DEBUG builds only): the filing screen's sections alone,
/// before the screen is assembled, wired to local state so everything can be
/// used and photographed. The saved row, the status line, a placeholder disc
/// where the wheel will be, the readout, Subtopics (Fitness's 18), Tags (two
/// on, one ✨ suggestion, 60 in the library), Title, Note and Done, inside
/// `FilingDock`, which keeps whatever is being typed above the keyboard.
///
/// "Nudge" (top right) replays the rails' nudge, so a UI test can photograph
/// it mid-way. Done never closes anything here: it writes "Done tapped"
/// under the header.
struct FilingSectionsHarness: View {
    private static let topic = "fitness"
    private static let library = [
        "abs", "ankles", "back pain", "balance", "bands", "barefoot", "beginner", "breathing",
        "cooldown", "core", "daily", "deadlift", "desk", "dumbbells", "endurance", "flexibility",
        "foam rolling", "form", "glutes", "grip", "hamstrings", "hips", "home gym", "intervals",
        "kettlebell", "knees", "legs", "lunges", "marathon", "minimal", "morning", "neck",
        "no equipment", "office", "outdoors", "posture", "pull-ups", "push-ups", "quads", "recovery",
        "rest day", "running", "shoulders", "sleep", "squats", "stability", "steps", "strength",
        "stretching", "swim", "tempo", "trail", "travel", "upper body", "walking", "warm-up",
        "weekly plan", "wrists", "yoga", "zone 2",
    ]
    private static let recent = ["ankles", "knees", "morning"]

    @State private var docked: FilingFocus?
    @State private var allSubs: [String] = Taxonomy.category(id: topic)?.subs ?? []
    @State private var selectedSub: String? = "Mobility"
    @State private var subOrder = RailOrder()
    @State private var subChips: [FilingOrder.SubChip] = []
    @State private var ledger = TagLedger(existing: ["hips", "desk"], selected: topic)
    @State private var tagOrder = RailOrder()
    @State private var tagChips: [FilingOrder.TagChip] = []
    @State private var subQuery = ""
    @State private var tagQuery = ""
    @State private var subExpanded = false
    @State private var tagExpanded = false
    @State private var echo: TagEcho?
    @State private var echoes = 0
    @State private var title = "5-minute hip mobility flow for desk workers"
    @State private var note = ""
    @State private var noteDate = Date()
    @State private var nudges = RailNudges()
    @State private var nudgeRound = 0
    @State private var log: String?
    @Environment(\.accent) private var accent

    private var style: QuickFileStyle { .app(accent) }
    private var nudgeKey: String { "\(Self.topic)#\(nudgeRound)" }

    var body: some View {
        GeometryReader { screen in
            FilingDock(docked: $docked) { typing in
                page(wheel: Self.wheel(for: screen.size.width), typing: typing)
            } dock: { typing in
                docked(typing)
            } bar: {
                if !tagExpanded {
                    FilingDoneBar(style: style, title: QuickFileCopy.bookmark, identifier: QuickFileCopy.finishID) {
                        docked = nil
                        log = "Done tapped"
                    }
                }
            }
        }
        .opacity(tagExpanded ? 0 : 1)
        .background(QuickFileStyle.paper.ignoresSafeArea())
        .overlay {
            if tagExpanded {
                TagLibraryList(chips: tagRail, style: style,
                               onToggle: { ledger.toggle($0); refreshTags() },
                               onEnter: { _ = ledger.enter($0, library: Set(Self.library)); refreshTags() },
                               onDone: { tagExpanded = false })
            }
        }
        .onAppear {
            _ = ledger.offer(["daily"], origin: .post, switchOn: false)
            refreshSubs()
            refreshTags()
        }
        .onChange(of: docked) { _, now in
            if now != .subtopicSearch { subQuery = "" }
            if now != .tagField { echo = nil }
        }
    }

    /// Plan B's numbers: 300 on a 440-wide phone, 262 on 402, 250 on 390,
    /// never under 232.
    private static func wheel(for width: CGFloat) -> CGFloat {
        max(232, min(300, width - 140))
    }

    // MARK: The page

    private func page(wheel: CGFloat, typing: FilingPageTyping) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            savedRow
            if typing.isTyping {
                FilingReadout(topicID: Self.topic, subtopic: selectedSub, compact: true, style: style,
                              onTap: typing.closeToWheel)
            } else {
                FilingStatusLine(status: .guess(reason: "the title mentions “mobility”"), style: style)
                Circle()
                    .fill(QuickFileStyle.palette(for: Self.topic).tint)
                    .overlay(Text("wheel \(Int(wheel))").font(style.ui(13, .semibold))
                        .foregroundStyle(QuickFileStyle.palette(for: Self.topic).deep))
                    .frame(width: wheel, height: wheel)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
                FilingReadout(topicID: Self.topic, subtopic: selectedSub, style: style)
            }
            if typing.field == .subtopicSearch {
                FilingDockedLabel(text: "SUBTOPICS", field: .subtopicSearch, style: style)
            } else {
                subtopics(typing: nil)
            }
            if typing.field == .tagField {
                FilingDockedLabel(text: "TAGS", field: .tagField, style: style)
            } else {
                tags(typing: nil)
            }
            Group {
                if typing.field == .title {
                    FilingDockedLabel(text: "TITLE", field: .title, style: style)
                } else {
                    FilingTitleField(title: $title, style: style) { docked = .title }
                }
            }
            .padding(.top, 4)
            if typing.field == .note {
                FilingDockedLabel(text: "NOTE", field: .note, style: style)
            } else {
                FilingNoteField(note: $note, date: $noteDate, style: style) { docked = .note }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 28)
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Saved to bookmarker")
                    .font(style.ui(17, .semibold))
                    .foregroundStyle(QuickFileStyle.ink)
                if let log {
                    Text(log)
                        .font(style.ui(13, .medium))
                        .foregroundStyle(QuickFileStyle.inkSecondary)
                        .accessibilityIdentifier("Harness log")
                }
            }
            Spacer()
            Button("Nudge") { nudgeRound += 1 }
                .font(style.ui(15, .semibold))
                .foregroundStyle(style.accentDeep)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel("Replay nudge")
        }
    }

    private var savedRow: some View {
        HStack(spacing: 12) {
            QuickFileArtDisc(topicID: Self.topic, size: 48, style: style)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(style.ui(16, .semibold))
                    .foregroundStyle(QuickFileStyle.ink)
                    .lineLimit(1)
                Text("@kaylawalks · TikTok")
                    .font(style.ui(14, .medium))
                    .foregroundStyle(QuickFileStyle.inkSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(QuickFileStyle.hairline))
    }

    // MARK: Sections

    @ViewBuilder
    private func docked(_ typing: FilingTyping) -> some View {
        switch typing.field {
        case .subtopicSearch: subtopics(typing: typing)
        case .tagField: tags(typing: typing)
        case .title: FilingTitleField(title: $title, typing: typing, style: style) {}
        case .note: FilingNoteField(note: $note, date: $noteDate, typing: typing, style: style) {}
        }
    }

    private func subtopics(typing: FilingTyping?) -> some View {
        SubtopicSection(
            topicID: Self.topic, chips: subChips, selected: selectedSub,
            query: $subQuery, expanded: $subExpanded,
            nudgeKey: nudgeKey, nudges: nudges, typing: typing, style: style,
            onToggle: { name in
                selectedSub = selectedSub?.caseInsensitiveCompare(name) == .orderedSame ? nil : name
            },
            onAdd: { typed in
                let name = typed.prefix(1).uppercased() + typed.dropFirst()
                if !allSubs.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                    allSubs.append(name)
                }
                selectedSub = name
                refreshSubs()
            },
            onOpen: { docked = .subtopicSearch }
        )
    }

    private func tags(typing: FilingTyping?) -> some View {
        TagSection(
            chips: tagChips, all: { tagRail }, query: $tagQuery, expanded: $tagExpanded, echo: echo,
            nudgeKey: nudgeKey, nudges: nudges, typing: typing, style: style,
            onToggle: { tag in
                ledger.toggle(tag)
                refreshTags()
            },
            onEnter: { raw in
                let outcome = ledger.enter(raw, library: Set(Self.library))
                if case .added(let tag) = outcome { tagOrder.insertFirst(tag, for: Self.topic) }
                if outcome != .empty {
                    echoes += 1
                    echo = TagEcho(outcome: outcome, token: echoes)
                }
                refreshTags()
            },
            onOpen: { docked = .tagField }
        )
    }

    private func refreshSubs() {
        let rail = FilingOrder.subtopicRail(all: allSubs, evidence: ["Mobility", "Stretching"], used: ["Running"])
        subChips = subOrder.arrange(rail, for: Self.topic) { $0.name }
    }

    private var tagRail: [FilingOrder.TagChip] {
        FilingOrder.tagRail(on: ledger.on, suggested: ledger.suggested, recent: Self.recent,
                            library: Self.library + ledger.entries.map(\.tag))
    }

    private func refreshTags() {
        let rail = FilingOrder.shortTagRail(tagRail, keep: Set(tagChips.map(\.tag)))
        tagChips = tagOrder.arrange(rail, for: Self.topic) { $0.tag }
    }
}
#endif
