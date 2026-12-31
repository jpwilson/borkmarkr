import SwiftUI

/// The filing screen's chip rail, used by Subtopics and Tags (and anywhere
/// else a "label, count, search, expand, one sideways row" section is wanted).
///
/// - **Label row:** the small-caps label ("SUBTOPICS"), a count beside it
///   ("18", "2 on"), then a magnifier and an expand chevron on the right,
///   each a 44 pt target.
/// - **The row:** one line of chips in a lazy, sideways-scrolling stack, out
///   to the screen's edges. A soft fade on the trailing edge says "more"
///   while there is more to the right. `target` keeps a chip in view: each
///   new value (a new id or a new token) scrolls it to the middle.
/// - **The nudge:** when the row appears wider than the screen, and again
///   when `nudgeKey` changes (the topic), the chips slide 15 pt left and back
///   once over 1.2 s. Each key nudges once per `RailNudges` (one per screen),
///   so closing the keyboard doesn't nudge again. Never with Reduce Motion
///   or VoiceOver.
/// - **Search in place:** given `search`, the label row is a text field with
///   "Close keyboard" after it, and the caller passes the filtered `ids` (and a trailing
///   "+ Add …" chip when nothing matches exactly). The magnifier itself only
///   calls `onSearch`: the filing screen docks the section above the keyboard
///   (`FilingDock`) and draws that copy with `search` set.
/// - **Expand in place:** the chevron opens the row into a wrapped block of
///   `expandedIDs` (A–Z, as given), pushing the page down; long lists come in
///   pages of `pageSize` with "Show more", so hundreds of chips stay cheap.
///   Never while searching.
///
/// Views only: everything arrives as plain values, bindings and closures.
struct QuickFileChipRail<Chip: View, Leading: View, Trailing: View>: View {
    /// "SUBTOPICS". Drawn as given.
    let label: String
    /// "18", "2 on".
    let count: String
    /// Plural, for VoiceOver: "subtopics" → "Search subtopics".
    let noun: String
    /// The row's chips, in order (already filtered while searching).
    let ids: [String]
    /// The expanded block's chips; nil means `ids`.
    var expandedIDs: [String]?
    @Binding var expanded: Bool
    /// The chevron opens the caller's own list instead of the wrapped block
    /// (Tags: `TagLibraryList`).
    var opensList = false
    var target: RailTarget?
    var nudgeKey: String
    var nudges: RailNudges?
    var search: RailSearch?
    var style: QuickFileStyle
    /// How far the page's gutter is from the screen edge: the row runs out
    /// to the edges.
    var edge: CGFloat
    let onSearch: () -> Void
    let leading: Leading
    let trailing: Trailing
    let chip: (String) -> Chip

    init(label: String, count: String, noun: String, ids: [String], expandedIDs: [String]? = nil,
         expanded: Binding<Bool>, opensList: Bool = false, target: RailTarget? = nil, nudgeKey: String, nudges: RailNudges? = nil,
         search: RailSearch? = nil, style: QuickFileStyle = .system, edge: CGFloat = 20,
         onSearch: @escaping () -> Void,
         @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing,
         @ViewBuilder chip: @escaping (String) -> Chip) {
        self.label = label
        self.count = count
        self.noun = noun
        self.ids = ids
        self.expandedIDs = expandedIDs
        self._expanded = expanded
        self.opensList = opensList
        self.target = target
        self.nudgeKey = nudgeKey
        self.nudges = nudges
        self.search = search
        self.style = style
        self.edge = edge
        self.onSearch = onSearch
        self.leading = leading()
        self.trailing = trailing()
        self.chip = chip
    }

    static var pageSize: Int { 150 }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @ScaledMetric(relativeTo: .caption) private var labelFont: CGFloat = 12.5
    @ScaledMetric(relativeTo: .subheadline) private var fieldFont: CGFloat = 16
    @ScaledMetric(relativeTo: .subheadline) private var chipHeight: CGFloat = 44
    @State private var nudge: CGFloat = 0
    @State private var viewport: CGFloat = 0
    @State private var extent: CGFloat = 0
    @State private var shown = Self.pageSize

    /// Room in the row for the chips' shadows.
    private static var bleed: CGFloat { 20 }
    private let space = "QuickFileChipRail.row"

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let search {
                searchRow(search)
                if let message = search.message {
                    Text(message.text)
                        .font(style.ui(labelFont * 1.08, .semibold))
                        .foregroundStyle(QuickFileStyle.inkSecondary)
                        .lineLimit(2)
                        .padding(.horizontal, 16)
                        .padding(.top, 2)
                        .accessibilityIdentifier(message.identifier)
                        .id(message.token)
                        .transition(.opacity)
                }
            } else {
                labelRow
            }
            if expanded, !opensList, search == nil {
                block
                    .transition(.opacity)
            } else {
                row
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Label row

    private var labelRow: some View {
        HStack(spacing: 0) {
            (Text(label).foregroundColor(QuickFileStyle.ink)
             + Text("  ") + Text(count).foregroundColor(QuickFileStyle.inkSecondary))
                .font(style.ui(labelFont, .semibold))
                .kerning(0.9)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(label.capitalized), \(count)")
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            iconButton("magnifyingglass", label: "Search \(noun)", action: onSearch)
            iconButton("chevron.down", label: expanded && !opensList ? "Show fewer \(noun)" : "Show all \(noun)") {
                withAnimation(.easeOut(duration: 0.22)) { expanded.toggle() }
            }
            .rotationEffect(.degrees(expanded && !opensList ? 180 : 0))
            .padding(.trailing, -10)
        }
        .frame(minHeight: 44)
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: labelFont * 1.3, weight: .semibold))
                .foregroundStyle(QuickFileStyle.inkSecondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(QuickFilePressStyle())
        .accessibilityLabel(label)
    }

    // MARK: Search in place

    private func searchRow(_ search: RailSearch) -> some View {
        let hasText = QuickFileRefine.cleanTag(search.text.wrappedValue) != nil
        return HStack(spacing: 4) {
            searchField(search, hasText: hasText)
            CloseKeyboardButton(action: search.typing.close)
                .padding(.trailing, -8)
        }
    }

    private func searchField(_ search: RailSearch, hasText: Bool) -> some View {
        HStack(spacing: 0) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: fieldFont * 0.9, weight: .semibold))
                .foregroundStyle(QuickFileStyle.inkSecondary)
                .padding(.leading, 14)
                .padding(.trailing, 8)
                .accessibilityHidden(true)
            TextField(search.prompt, text: search.text)
                .font(style.ui(fieldFont, .medium))
                .foregroundStyle(QuickFileStyle.ink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.return)
                .focused(search.typing.focus, equals: search.typing.field)
                .onSubmit(search.onSubmit)
                .accessibilityLabel(search.prompt)
                .accessibilityIdentifier(search.identifier)
            if let addLabel = search.addLabel, hasText {
                Button(action: search.onSubmit) {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(style.accent))
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(QuickFilePressStyle())
                .accessibilityLabel(addLabel)
                .transition(.opacity)
                .padding(.trailing, 4)
            } else {
                Color.clear.frame(width: 14, height: 1)
            }
        }
        .frame(minHeight: 48)
        .background(Color.white, in: Capsule())
        .overlay(Capsule().strokeBorder(style.accent.opacity(0.7), lineWidth: 1.5))
        .animation(.easeOut(duration: 0.12), value: hasText)
    }

    // MARK: The row

    private var overflows: Bool { viewport > 0 && extent > viewport + 1 }

    private var row: some View {
        let bleed = Self.bleed
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    leading
                    ForEach(ids, id: \.self) { id in
                        chip(id).id(id)
                    }
                    trailing
                }
                .padding(.horizontal, edge)
                .padding(.vertical, bleed)
                .offset(x: nudge)
                .background {
                    GeometryReader { content in
                        Color.clear.preference(key: RailExtentKey.self, value: content.frame(in: .named(space)).maxX)
                    }
                }
            }
            .coordinateSpace(name: space)
            .frame(height: chipHeight + bleed * 2)
            .background {
                GeometryReader { frame in
                    Color.clear
                        .onAppear { viewport = frame.size.width }
                        .onChange(of: frame.size.width) { _, width in viewport = width }
                }
            }
            .mask(fade)
            .padding(.horizontal, -edge)
            .padding(.vertical, -bleed)
            .onPreferenceChange(RailExtentKey.self) { extent = $0 }
            .onAppear {
                guard let target else { return }
                Task { @MainActor in
                    await Task.yield()
                    proxy.scrollTo(target.id, anchor: .center)
                }
            }
            .onChange(of: target) { _, target in
                guard let target else { return }
                Task { @MainActor in
                    await Task.yield()
                    withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(target.id, anchor: .center) }
                }
            }
            .task(id: nudgeKey) { await runNudge() }
        }
    }

    /// Opaque, then a 28 pt fade at the trailing edge while there is more.
    private var fade: some View {
        HStack(spacing: 0) {
            Rectangle()
            LinearGradient(colors: [.black, .black.opacity(overflows ? 0 : 1)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: 28)
        }
        .animation(.easeOut(duration: 0.2), value: overflows)
    }

    private func runNudge() async {
        // Let the row measure itself first.
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled, !reduceMotion, !voiceOver, search == nil, overflows else { return }
        if let nudges, !nudges.claim("\(label)|\(nudgeKey)") { return }
        withAnimation(.easeInOut(duration: 0.6)) { nudge = -15 }
        try? await Task.sleep(for: .milliseconds(600))
        withAnimation(.easeInOut(duration: 0.6)) { nudge = 0 }
    }

    // MARK: Expanded

    private var block: some View {
        let all = expandedIDs ?? ids
        let page = Array(all.prefix(shown))
        return VStack(alignment: .leading, spacing: 10) {
            FlowLayout(spacing: 8) {
                leading
                ForEach(page, id: \.self) { id in chip(id) }
                trailing
            }
            if all.count > page.count {
                Button {
                    shown += Self.pageSize
                } label: {
                    Text("Show more (\(all.count - page.count))")
                        .font(style.ui(fieldFont * 0.9, .semibold))
                        .foregroundStyle(style.accentDeep)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(QuickFilePressStyle())
            }
        }
        .padding(.top, 4)
    }
}

/// A chip to keep in view. A new `token` scrolls to the same id again.
struct RailTarget: Equatable, Sendable {
    var id: String
    var token: Int = 0
}

/// The rail's search field, while the section is docked above the keyboard.
struct RailSearch {
    let prompt: String
    let text: Binding<String>
    let typing: FilingTyping
    /// The field's accessibility identifier.
    let identifier: String
    /// Given, a round + inside the field while it holds text (the tag field).
    var addLabel: String?
    /// One line under the field (the tag field's last outcome).
    var message: Message?
    let onSubmit: () -> Void

    struct Message {
        let text: String
        let identifier: String
        /// A new token redraws the line, even with the same words.
        let token: Int
    }
}

/// Which rails have nudged on this screen: one per screen, so a rail nudges
/// once per topic however often it is redrawn.
@MainActor
final class RailNudges {
    private var done: Set<String> = []

    init() {}

    /// True the first time `key` asks.
    func claim(_ key: String) -> Bool { done.insert(key).inserted }
}

private struct RailExtentKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
