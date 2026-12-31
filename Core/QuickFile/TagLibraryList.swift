import SwiftUI

/// "All tags": every tag in the library, A–Z, over the filing screen.
///
/// The Tags row itself holds only the likely ones (`FilingOrder.shortTagRail`);
/// this is where the hundreds or thousands live. A search field on top, rows
/// under letter headings, and a letter strip down the side to slide along.
///
/// A touch switches a tag on or off at once and the list stays; "Done with
/// tags" (or Back) goes back to the save. The button never says "Bookmark"
/// here: nothing is being bookmarked while a tag is being looked for.
///
/// Drawn in place rather than as a sheet, so the Share Extension can use it
/// too (`QuickFileMoreList`, for the same reason).
struct TagLibraryList: View {
    /// Every tag, in any order; switched on ones too.
    let chips: [FilingOrder.TagChip]
    var style: QuickFileStyle
    let onToggle: (String) -> Void
    /// Typed and not in the list: make it, switched on.
    let onEnter: (String) -> Void
    let onDone: () -> Void

    @State private var query: String
    /// Grouped once per change of the tags themselves, not per redraw.
    @State private var groups: [FilingOrder.TagGroup] = []

    init(chips: [FilingOrder.TagChip], query: String = "", style: QuickFileStyle,
         onToggle: @escaping (String) -> Void, onEnter: @escaping (String) -> Void,
         onDone: @escaping () -> Void) {
        self.chips = chips
        self.style = style
        self.onToggle = onToggle
        self.onEnter = onEnter
        self.onDone = onDone
        self._query = State(initialValue: query)
    }

    private var cleaned: String? { QuickFileRefine.cleanTag(query) }

    var body: some View {
        let on = Set(chips.filter(\.isOn).map(\.tag))
        VStack(spacing: 0) {
            header(onCount: on.count)
            searchField
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            if let cleaned {
                matches(cleaned, on: on)
            } else {
                alphabet(on: on)
            }
        }
        .background(QuickFileStyle.paper.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            FilingDoneBar(style: style, title: QuickFileCopy.doneWithTags, identifier: "tags-done",
                          hint: "Goes back to the save.", action: onDone)
                .background(QuickFileStyle.paper)
                .overlay(alignment: .top) { Rectangle().fill(QuickFileStyle.hairline).frame(height: 1) }
        }
        .onAppear { groups = FilingOrder.tagGroups(chips.map(\.tag)) }
        .onChange(of: chips.count) { _, _ in groups = FilingOrder.tagGroups(chips.map(\.tag)) }
    }

    private func header(onCount: Int) -> some View {
        ZStack {
            Text(QuickFileCopy.allTags)
                .font(style.display(18))
                .foregroundStyle(QuickFileStyle.ink)
                .accessibilityAddTraits(.isHeader)
            HStack {
                Button(action: onDone) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 15, weight: .bold))
                        Text("Back").font(style.ui(15, .semibold))
                    }
                    .foregroundStyle(style.accentDeep)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                Text("\(onCount) on")
                    .font(style.ui(14, .semibold))
                    .foregroundStyle(QuickFileStyle.inkSecondary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(QuickFileStyle.inkSecondary)
            TextField(QuickFileCopy.findTag, text: $query)
                .font(style.ui(16, .regular))
                .foregroundStyle(QuickFileStyle.ink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .accessibilityIdentifier("All tags search")
            if !query.isEmpty {
                Button { query = "" } label: {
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

    // MARK: Lists

    private func matches(_ cleaned: String, on: Set<String>) -> some View {
        let found = FilingOrder.filter(chips.map(\.tag), query: cleaned)
        return ScrollView {
            LazyVStack(spacing: 0) {
                if !chips.contains(where: { $0.tag == cleaned }) {
                    Button {
                        onEnter(cleaned)
                        query = ""
                    } label: {
                        rowBody(icon: "plus", text: "Add #\(cleaned)", tint: style.accentDeep)
                    }
                    .buttonStyle(.plain)
                }
                ForEach(found, id: \.self) { row($0, on: on.contains($0)) }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func alphabet(on: Set<String>) -> some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                    ForEach(groups) { group in
                        Section {
                            ForEach(group.tags, id: \.self) { row($0, on: on.contains($0)) }
                        } header: {
                            Text(group.letter)
                                .font(style.display(15))
                                .foregroundStyle(style.accentDeep)
                                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                                .background(QuickFileStyle.paper)
                                .accessibilityAddTraits(.isHeader)
                        }
                        .id(group.letter)
                    }
                }
                .padding(.leading, 20)
                .padding(.trailing, groups.count > 1 ? 44 : 20)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .overlay(alignment: .trailing) {
                if groups.count > 1 {
                    LetterStrip(letters: groups.map(\.letter), style: style) { proxy.scrollTo($0, anchor: .top) }
                }
            }
        }
    }

    private func row(_ tag: String, on: Bool) -> some View {
        Button { onToggle(tag) } label: {
            rowBody(icon: on ? "checkmark.circle.fill" : "circle", text: "#\(tag)",
                    tint: on ? QuickFileStyle.ink : QuickFileStyle.inkFaint, strong: on)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(QuickFileCopy.tagChip(tag))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func rowBody(icon: String, text: String, tint: Color, strong: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24)
            Text(text)
                .font(style.ui(16, strong ? .semibold : .medium))
                .foregroundStyle(QuickFileStyle.ink)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 46)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { Rectangle().fill(QuickFileStyle.hairline).frame(height: 1) }
    }
}

/// The letters down the right edge: tap one or slide along them.
private struct LetterStrip: View {
    let letters: [String]
    var style: QuickFileStyle
    let onLetter: (String) -> Void

    @State private var last: String?

    var body: some View {
        GeometryReader { geometry in
            let step = min(20, geometry.size.height / CGFloat(max(1, letters.count)))
            let height = step * CGFloat(letters.count)
            VStack(spacing: 0) {
                ForEach(letters, id: \.self) { letter in
                    Text(letter)
                        .font(style.ui(min(12, step * 0.8), .semibold))
                        .foregroundStyle(style.accentDeep)
                        .frame(width: 36, height: step)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    let index = min(letters.count - 1, max(0, Int(drag.location.y / step)))
                    guard letters[index] != last else { return }
                    last = letters[index]
                    onLetter(letters[index])
                }
                .onEnded { _ in last = nil })
            .frame(height: height)
            .frame(maxHeight: .infinity)
        }
        .frame(width: 36)
        // The headings are VoiceOver's way through the letters.
        .accessibilityHidden(true)
    }
}
