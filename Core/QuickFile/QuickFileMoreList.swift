import SwiftUI

/// "More…" where the full topic picker can't go: the Share Extension.
///
/// `TopicPickerSheet` reads SwiftData through `@Query`, which the extension
/// must never open, so this is the light version: every topic, searched and
/// ordered exactly as the picker orders them (`TopicPickerQuery.shown`), each
/// opening into its subtopics as chips. No adding, renaming or deleting
/// here; that stays in the app.
///
/// **A touch chooses; only the button finishes**, as in the app's list:
/// touching a subtopic or "Just Fitness" selects it and the list stays. The
/// pinned "Use Sports › Cycling" hands the choice back (`onPick`) and returns
/// to the wheel; "Back to the wheel" changes nothing. With nothing chosen
/// the button reads "Pick a topic" and does nothing.
///
/// The app picker's two fixes, here too: a search shows its matches at the
/// top (the list goes back to its top on every keystroke, so the best match
/// is never scrolled off), and the current topic and subtopic are marked
/// (the current topic opens with its subtopics showing, the current
/// subtopic deep with a check).
struct QuickFileMoreList: View {
    let topics: [Topic]
    let subs: (Topic) -> [String]
    var style: QuickFileStyle
    /// What the screen has selected now, marked in the list.
    var current: String?
    var currentSubtopic: String?
    let onPick: (String, String?) -> Void
    let onCancel: () -> Void

    @State private var filter = ""
    @State private var expanded: String?
    /// Chosen here, not yet confirmed: topic and subtopic (nil: just the topic).
    @State private var choice: (topicID: String, subtopic: String?)?

    init(topics: [Topic], subs: @escaping (Topic) -> [String], style: QuickFileStyle = .system,
         current: String? = nil, currentSubtopic: String? = nil,
         onPick: @escaping (String, String?) -> Void, onCancel: @escaping () -> Void) {
        self.topics = topics
        self.subs = subs
        self.style = style
        self.current = current
        self.currentSubtopic = currentSubtopic
        self.onPick = onPick
        self.onCancel = onCancel
        self._expanded = State(initialValue: current)
    }

    private static let top = "more-list-top"

    private static let builtIn = Set(Taxonomy.all.map(\.id))

    private var needle: String { filter.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// What is marked: the choice made here, else the screen's filing.
    private var markedTopic: String? { choice?.topicID ?? current }
    private var markedSubtopic: String? { choice != nil ? choice?.subtopic : currentSubtopic }

    private var confirmTitle: String {
        guard let choice else { return "Pick a topic" }
        let name = QuickFileCopy.topicName(choice.topicID)
        return "Use " + (choice.subtopic.map { "\(name) › \($0)" } ?? name)
    }

    private var shown: [Topic] {
        TopicPickerQuery.shown(topics: topics, subs: { subs($0) }, filter: filter)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            searchField
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            ScrollViewReader { proxy in
                ScrollView {
                    let list = shown
                    LazyVStack(spacing: 8) {
                        Color.clear.frame(height: 0).id(Self.top)
                        ForEach(list) { topic in
                            row(topic, open: expanded == topic.id || list.count == 1)
                        }
                        if list.isEmpty { empty }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    FilingDoneBar(style: style, gutter: 16, title: confirmTitle, isEnabled: choice != nil,
                                  identifier: "picker-use", hint: "Files it there and goes back to the wheel") {
                        guard let choice else { return }
                        onPick(choice.topicID, choice.subtopic)
                    }
                    .background(QuickFileStyle.paper)
                    .overlay(alignment: .top) {
                        Rectangle().fill(QuickFileStyle.hairline).frame(height: 1)
                    }
                }
                .onChange(of: filter) { _, _ in
                    // Searching opens the best match, so "yoga" is one tap
                    // from Fitness › Yoga, and the matches start at the top.
                    expanded = needle.isEmpty ? current : shown.first?.id
                    proxy.scrollTo(Self.top, anchor: .top)
                }
                .onAppear {
                    guard let current else { return }
                    proxy.scrollTo(current, anchor: .top)
                }
            }
        }
        .background(QuickFileStyle.paper.ignoresSafeArea())
    }

    private var header: some View {
        ZStack {
            Text(QuickFileCopy.allTopics)
                .font(style.display(18))
                .foregroundStyle(QuickFileStyle.ink)
                .accessibilityAddTraits(.isHeader)
            HStack {
                Button(action: onCancel) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .bold))
                        Text("Back")
                            .font(style.ui(15, .semibold))
                    }
                    .foregroundStyle(style.accentDeep)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to the wheel")
                Spacer()
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(QuickFileStyle.inkSecondary)
            TextField(QuickFileCopy.searchPrompt, text: $filter)
                .font(style.ui(15, .regular))
                .foregroundStyle(QuickFileStyle.ink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !filter.isEmpty {
                Button { filter = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(QuickFileStyle.inkFaint)
                        .frame(minWidth: 32, minHeight: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(QuickFileStyle.hairline, lineWidth: 1))
    }

    private func row(_ topic: Topic, open: Bool) -> some View {
        let palette = topic.palette
        let list = subs(topic)
        let hits = TopicPickerQuery.matchingSubs(list, needle: needle)
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) {
                    expanded = expanded == topic.id ? nil : topic.id
                }
            } label: {
                HStack(spacing: 10) {
                    QuickFileArtDisc(topicID: topic.id, size: 32, style: style)
                    Text(topic.name)
                        .font(style.ui(15, .semibold))
                        .foregroundStyle(QuickFileStyle.ink)
                    if topic.id == markedTopic {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(palette.deep)
                            .accessibilityHidden(true)
                    }
                    if !Self.builtIn.contains(topic.id) {
                        Text("yours")
                            .font(style.ui(11, .semibold))
                            .foregroundStyle(palette.deep)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(palette.tint, in: Capsule())
                    }
                    Spacer(minLength: 8)
                    Text("\(list.count)")
                        .font(style.ui(13, .medium))
                        .foregroundStyle(QuickFileStyle.inkSecondary)
                    Image(systemName: open ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(QuickFileStyle.inkSecondary)
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(topic.id == current ? "\(topic.name), current topic" : topic.name)
            .accessibilityHint(open ? "Hides its subtopics" : "Shows its subtopics")

            if open {
                QuickFileFlow(spacing: 8) {
                    pickChip(QuickFileCopy.just(topic.id), palette: palette, muted: true, hit: false,
                             selected: topic.id == markedTopic && markedSubtopic == nil) {
                        choice = (topic.id, nil)
                    }
                    ForEach(list, id: \.self) { sub in
                        pickChip(sub, palette: palette, muted: false, hit: hits.contains(sub),
                                 selected: topic.id == markedTopic && isMarked(sub)) {
                            // The selected one again: its topic, no subtopic.
                            choice = topic.id == markedTopic && isMarked(sub) ? (topic.id, nil) : (topic.id, sub)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(QuickFileStyle.hairline, lineWidth: 1))
    }

    private func isMarked(_ sub: String) -> Bool {
        markedSubtopic?.caseInsensitiveCompare(sub) == .orderedSame
    }

    /// `selected`: the screen's current subtopic, deep and white with a check.
    private func pickChip(_ title: String, palette: CategoryPalette, muted: Bool, hit: Bool,
                          selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                }
                Text(title)
                    .font(style.ui(14, .semibold))
                    .lineLimit(1)
            }
                .foregroundStyle(selected ? Color.white : muted ? Brand.sandInk : palette.deep)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(selected ? palette.deep : muted ? Brand.sand : palette.tint, in: Capsule())
                .overlay(Capsule().strokeBorder(hit ? palette.deep : Color.clear, lineWidth: 1.5))
                .frame(minHeight: 44)
                .contentShape(Capsule())
        }
        .buttonStyle(QuickFilePressStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Text("No topic matches “\(needle)”")
                .font(style.ui(15, .semibold))
                .foregroundStyle(QuickFileStyle.ink)
            Text("New topics are made in the bookmarker app.")
                .font(style.ui(13, .regular))
                .foregroundStyle(QuickFileStyle.inkSecondary)
        }
        .multilineTextAlignment(.center)
        .padding(.top, 40)
    }
}

/// Chips that wrap onto as many lines as they need, left-aligned.
struct QuickFileFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = fitted(view, maxWidth)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = fitted(view, bounds.width)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }

    private func fitted(_ view: LayoutSubview, _ maxWidth: CGFloat) -> CGSize {
        let size = view.sizeThatFits(.unspecified)
        guard size.width > maxWidth, maxWidth.isFinite else { return size }
        return view.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
    }
}
