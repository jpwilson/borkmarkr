import SwiftUI
import SwiftData

/// Pick a topic / subtopic, and manage the ones you added.
///
/// Built-ins stay a shipped constant — you add *around* them. Custom topics
/// and custom subtopics can be created, renamed and deleted from here. That
/// is also how you add a whole new topic, not only a subtopic under Fitness.
///
/// Search lives at the top of the sheet (not `.searchable`, which parks the
/// field under the keyboard). Topics are A–Z, and so are the subtopic pills
/// under an open topic — built-ins and yours in one alphabetical run, because
/// a wrapping block of forty pills in authored order can only be read by
/// scanning all forty. Expanding a topic never replaces "Add a subtopic" with
/// "create whatever is in the search box".
///
/// Making your own topic is offered three ways, because the first outside
/// tester never found the one way it was offered. A card at the top says what
/// a topic can be (anything); a footer pinned under the list says "New topic"
/// wherever you have scrolled to — the sheet opens scrolled to the topic
/// already picked, which is exactly where the top row is not; and a search
/// that matches nothing is not "no results", it is "Add topic “Van life”".
///
/// **A touch chooses; only the button finishes.** Touching a subtopic, "Just
/// Fitness", or making a topic or subtopic here selects it and the list
/// stays open. The pinned "Use Sports › Cycling" writes the choice to the
/// bindings and closes; Cancel and a swipe close and write nothing. What was
/// made here stays in the library either way.
struct TopicPickerSheet: View {
    @Binding var categoryID: String?
    @Binding var subcategory: String?
    /// Where the save already is, when the picker is opened with nothing
    /// picked (the filing screen's "All topics", so Cancel changes nothing):
    /// that topic opens, and its subtopic is marked.
    var current: (topicID: String?, subtopic: String?) = (nil, nil)
    /// Only a topic is wanted (a side quest's): a subtopic touch chooses
    /// its topic.
    var topicOnly = false

    /// What has been chosen here, not yet confirmed.
    private struct Choice: Equatable {
        var topicID: String
        var subtopic: String?
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent
    @Environment(\.modelContext) private var context

    @Query(filter: #Predicate<CustomTopic> { $0.deletedAt == nil })
    private var customTopics: [CustomTopic]

    @Query(filter: #Predicate<CustomSubtopic> { $0.deletedAt == nil })
    private var customSubtopics: [CustomSubtopic]

    @State private var expanded: String?
    @State private var filter = ""
    @State private var newSubtopicTopic: Topic?
    @State private var newSubtopicName = ""
    @State private var showingNewTopic = false
    @State private var newTopicName = ""
    @State private var renamingTopic: CustomTopic?
    @State private var renamingSub: CustomSubtopic?
    @State private var renameDraft = ""
    @State private var confirmingDeleteTopic: CustomTopic?
    @State private var confirmingDeleteSub: CustomSubtopic?
    @State private var choice: Choice?
    @FocusState private var searchFocused: Bool
    /// A topic or subtopic just made: the keyboard goes and the list
    /// scrolls to its row (a new token each time).
    @State private var made: Made?

    private struct Made: Equatable {
        let topicID: String
        let token = UUID()
    }

    private var merged: MergedTaxonomy {
        MergedTaxonomy(topics: customTopics, subtopics: customSubtopics)
    }

    private var trimmedFilter: String {
        filter.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var shown: [Topic] {
        TopicPickerQuery.shown(
            topics: merged.allTopics,
            subs: { merged.subs(for: $0) },
            filter: trimmedFilter
        )
    }

    /// What the caller had when the list opened: its bindings, else `current`.
    private var opening: (topicID: String?, subtopic: String?) {
        categoryID != nil ? (categoryID, subcategory) : current
    }

    /// The filing to mark: the choice made here, else what it opened on.
    private var marked: (topicID: String?, subtopic: String?) {
        choice.map { ($0.topicID, $0.subtopic) } ?? opening
    }

    private func path(_ topicID: String, _ subtopic: String?) -> String {
        let name = merged.topic(id: topicID)?.name ?? QuickFileCopy.topicName(topicID)
        return subtopic.map { "\(name) › \($0)" } ?? name
    }

    /// "Use Sports › Cycling"; "Keep Fitness › Mobility" with nothing chosen
    /// (closes, changes nothing); "Pick a topic", disabled, with neither.
    private var confirmTitle: String {
        if let choice { return "Use " + path(choice.topicID, choice.subtopic) }
        if let id = opening.topicID { return "Keep " + path(id, opening.subtopic) }
        return "Pick a topic"
    }

    private var canAddTopicFromFilter: Bool {
        TopicPickerQuery.canAddName(trimmedFilter, to: merged.allTopics.map(\.name))
    }

    /// Typed, and nothing answered it.
    private var searchFoundNothing: Bool {
        !trimmedFilter.isEmpty && shown.isEmpty
    }

    /// Where a subtopic typed into an empty search would go: the topic that
    /// is open, else the one already picked. The web offers the same.
    private var subtopicHost: Topic? {
        merged.topic(id: expanded ?? marked.topicID)
    }

    private func canAdd(_ name: String, to topic: Topic) -> Bool {
        TopicPickerQuery.canAddName(name, to: merged.subs(for: topic))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ClaySheetHeader(title: "Pick a topic")
                    .overlay(alignment: .bottomTrailing) {
                        Button("Cancel") { dismiss() }
                            .font(.custom("Instrument Sans", size: 15, relativeTo: .subheadline).weight(.semibold))
                            .foregroundStyle(Tokens.inkSecondary)
                            .frame(minWidth: Tokens.minTapTarget, minHeight: Tokens.minTapTarget)
                            .frame(height: 36)
                            .padding(.trailing, -6)
                    }
                    .padding(.horizontal, Tokens.gutter)
                searchField
                    .padding(.horizontal, Tokens.gutter)
                    .padding(.top, 8)
                    .padding(.bottom, 12)

                ScrollViewReader { proxy in
                    ScrollView {
                        // Hoisted: `shown` filters and ranks, and the body
                        // asks for it more than once.
                        let rows = shown
                        // The list's top, for a search to go back to.
                        Color.clear.frame(height: 0).id(Self.top)
                        LazyVStack(spacing: 8) {
                            // Nothing typed: the invitation, first. It scrolls
                            // away the moment a topic is open — the footer is
                            // what stays. Typed: what the search found, and
                            // never an offer to make a second Fitness above
                            // the Fitness it just found.
                            if trimmedFilter.isEmpty { makeYourOwnCard }

                            ForEach(rows) { topic in
                                topicRow(topic)
                                    .id(topic.id)
                            }

                            if rows.isEmpty, !trimmedFilter.isEmpty { nothingCalledCard }
                        }
                        .padding(.horizontal, Tokens.gutter)
                        .padding(.bottom, 24)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        // Pinned, so it is there wherever the list has been
                        // scrolled to — and above the keyboard while typing.
                        // The empty state carries the same add, so "New
                        // topic" steps aside there; the confirm button never
                        // does.
                        VStack(spacing: 0) {
                            if !searchFoundNothing { newTopicFooter }
                            confirmBar
                        }
                        .frame(maxWidth: .infinity)
                        .background(Tokens.paper)
                        .overlay(alignment: .top) {
                            Rectangle().fill(Tokens.hairline).frame(height: 1)
                        }
                    }
                    .onAppear {
                        #if DEBUG
                        if let seeded = ScreenshotDefaults.pickerQuery, filter.isEmpty {
                            filter = seeded
                            reconcileExpansion(needle: seeded)
                        }
                        #endif
                        scrollToExpanded(proxy)
                    }
                    .onChange(of: expanded) { _, _ in scrollToExpanded(proxy) }
                    .onChange(of: made) { _, made in
                        guard let made else { return }
                        reveal(made.topicID, proxy)
                    }
                    .onChange(of: trimmedFilter) { _, needle in
                        showMatches(for: needle, proxy)
                    }
                }
            }
            .background(Tokens.paper)
            .toolbar(.hidden, for: .navigationBar)
            .alert("New subtopic",
                   isPresented: Binding(get: { newSubtopicTopic != nil },
                                        set: { if !$0 { newSubtopicTopic = nil } })) {
                TextField("Name", text: $newSubtopicName)
                Button("Add") {
                    if let topic = newSubtopicTopic {
                        addSubtopic(newSubtopicName, to: topic)
                    }
                    newSubtopicTopic = nil
                    newSubtopicName = ""
                }
                Button("Cancel", role: .cancel) {
                    newSubtopicTopic = nil
                    newSubtopicName = ""
                }
            } message: {
                Text(newSubtopicTopic.map { "A subtopic of \($0.name). You can add more than one." } ?? "")
            }
            .alert("New topic", isPresented: $showingNewTopic) {
                TextField("Name", text: $newTopicName)
                Button("Add") { addTopic(newTopicName) }
                Button("Cancel", role: .cancel) { newTopicName = "" }
            } message: {
                Text("A topic is the top-level file — like Fitness or Cars. After you add it you can give it subtopics, or just use the topic.")
            }
            .alert("Rename topic",
                   isPresented: Binding(get: { renamingTopic != nil },
                                        set: { if !$0 { renamingTopic = nil } })) {
                TextField("Name", text: $renameDraft)
                Button("Save") {
                    if let topic = renamingTopic { Store.renameTopic(topic, to: renameDraft, in: context) }
                    renamingTopic = nil
                }
                Button("Cancel", role: .cancel) { renamingTopic = nil }
            }
            .alert("Rename subtopic",
                   isPresented: Binding(get: { renamingSub != nil },
                                        set: { if !$0 { renamingSub = nil } })) {
                TextField("Name", text: $renameDraft)
                Button("Save") {
                    if let entry = renamingSub {
                        let old = entry.name
                        Store.renameSubtopic(entry, to: renameDraft, in: context)
                        if let chosen = choice, chosen.topicID == entry.categoryID,
                           chosen.subtopic?.caseInsensitiveCompare(old) == .orderedSame {
                            choice?.subtopic = entry.name
                        }
                    }
                    renamingSub = nil
                }
                Button("Cancel", role: .cancel) { renamingSub = nil }
            }
            .confirmationDialog(
                "Delete \(confirmingDeleteTopic?.name ?? "this topic")?",
                isPresented: Binding(get: { confirmingDeleteTopic != nil },
                                     set: { if !$0 { confirmingDeleteTopic = nil } }),
                titleVisibility: .visible
            ) {
                Button("Delete topic", role: .destructive) {
                    if let topic = confirmingDeleteTopic {
                        Store.deleteTopic(topic, in: context)
                        if categoryID == topic.id {
                            categoryID = nil
                            subcategory = nil
                        }
                        if choice?.topicID == topic.id { choice = nil }
                        if expanded == topic.id { expanded = nil }
                    }
                    confirmingDeleteTopic = nil
                }
                Button("Cancel", role: .cancel) { confirmingDeleteTopic = nil }
            } message: {
                Text("Bookmarks filed here go back to Not filed yet. Built-in topics are not affected.")
            }
            .confirmationDialog(
                "Delete \(confirmingDeleteSub?.name ?? "this subtopic")?",
                isPresented: Binding(get: { confirmingDeleteSub != nil },
                                     set: { if !$0 { confirmingDeleteSub = nil } }),
                titleVisibility: .visible
            ) {
                Button("Delete subtopic", role: .destructive) {
                    if let entry = confirmingDeleteSub {
                        Store.deleteSubtopic(entry, in: context)
                        if subcategory == entry.name { subcategory = nil }
                        if let chosen = choice, chosen.topicID == entry.categoryID,
                           chosen.subtopic?.caseInsensitiveCompare(entry.name) == .orderedSame {
                            choice?.subtopic = nil
                        }
                    }
                    confirmingDeleteSub = nil
                }
                Button("Cancel", role: .cancel) { confirmingDeleteSub = nil }
            }
        }
        .presentationDetents([.large])
        .claySheet()
        .onAppear {
            if expanded == nil {
                expanded = categoryID ?? current.topicID
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Tokens.inkSecondary)
            TextField("Find a topic or subtopic", text: $filter)
                .textRole(.body)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .focused($searchFocused)
            if !filter.isEmpty {
                Button {
                    filter = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Tokens.inkFaint)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .searchFieldSurface()
        .overlay(
            RoundedRectangle(cornerRadius: Tokens.searchRadius, style: .continuous)
                .strokeBorder(accent.base.opacity(searchFocused ? 0.6 : 0), lineWidth: 1.5)
        )
    }

    // MARK: Making your own

    /// The invitation, with nothing typed. The Browse "New topic" tile's tint
    /// and plus, the suggested-quest card's dashed edge, and the one line the
    /// old row never had: what a topic can be, which is anything.
    private var makeYourOwnCard: some View {
        Button {
            newTopicName = ""
            showingNewTopic = true
        } label: {
            makeCard(title: "Make your own topic",
                     line: "Anything you like: Foot mobility, Van life, Sourdough")
        }
        .buttonStyle(PressableStyle())
    }

    /// A search that found nothing is not "no results" — it is the add
    /// itself, named, one tap. The topic you were in (or had picked) is the
    /// likeliest home for a subtopic, so that is offered under it, as the
    /// web does. A name too short to be a topic gets the plain line.
    @ViewBuilder
    private var nothingCalledCard: some View {
        if canAddTopicFromFilter {
            Button {
                addTopic(trimmedFilter)
            } label: {
                makeCard(title: "Add topic \u{201C}\(trimmedFilter)\u{201D}",
                         line: "Nothing called that yet. Make it a topic of your own.")
            }
            .buttonStyle(PressableStyle())

            if let host = subtopicHost, canAdd(trimmedFilter, to: host) {
                addChip(label: "Use \u{201C}\(trimmedFilter)\u{201D} as a subtopic of \(host.name)",
                        palette: host.palette) {
                    addSubtopic(trimmedFilter, to: host)
                }
                .padding(.leading, 2)
            }
        } else {
            Text("Nothing called \u{201C}\(trimmedFilter)\u{201D}.")
                .textRole(.meta)
                .padding(.top, 6)
        }
    }

    private func makeCard(title: String, line: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "plus")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(accent.base, in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .textRole(.cardTitle, color: Tokens.ink)
                    .lineLimit(2)
                Text(line)
                    .textRole(.meta)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .background(Tokens.surface, in: RoundedRectangle(cornerRadius: Tokens.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Tokens.cardRadius, style: .continuous)
                .strokeBorder(Tokens.dashed, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
        )
    }

    /// Stays put while the list scrolls. The picker opens scrolled to the
    /// topic already picked, which put the old "Add a topic" row off-screen
    /// before anyone saw it. Reads "New topic" until a name is typed, then
    /// "Add topic “x”" — and then it does that, on the spot. The dashed
    /// "Add a note" / "New side quest" affordance, in accent ink.
    private var newTopicFooter: some View {
        Button {
            if canAddTopicFromFilter {
                addTopic(trimmedFilter)
            } else {
                newTopicName = ""
                showingNewTopic = true
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                Text(canAddTopicFromFilter
                     ? "Add topic \u{201C}\(trimmedFilter)\u{201D}"
                     : "New topic")
                    .textRole(.chip)
                    .lineLimit(1)
            }
            .foregroundStyle(accent.deep)
            .frame(maxWidth: .infinity, minHeight: 48)
            .padding(.horizontal, 14)
            .overlay(
                RoundedRectangle(cornerRadius: Tokens.cardRadius, style: .continuous)
                    .strokeBorder(Tokens.dashed, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            )
            .contentShape(RoundedRectangle(cornerRadius: Tokens.cardRadius, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .padding(.horizontal, Tokens.gutter)
        .padding(.top, 10)
        .frame(maxWidth: .infinity)
    }

    /// The one way to finish: the filing screen's coral Done pill, saying
    /// what it will do. It writes the choice to the bindings, then closes.
    private var confirmBar: some View {
        FilingDoneBar(style: .app(accent), gutter: Tokens.gutter, title: confirmTitle,
                      isEnabled: choice != nil || opening.topicID != nil,
                      identifier: "picker-use",
                      hint: choice == nil ? "Closes. Nothing changes." : "Files it there and closes.",
                      action: confirm)
    }

    private func topicRow(_ topic: Topic) -> some View {
        let custom = merged.isCustomTopic(topic.id)
        let isOpen = expanded == topic.id
        // A–Z at the point of drawing, built-in and yours in one run — the
        // 1.0.1 picker listed Health as Conditions, Medications, Symptoms,
        // Sleep… (authored order), which nobody can scan. `Taxonomy` itself
        // keeps its order; the categoriser and fixtures depend on it.
        let subs = TopicPickerQuery.alphabetical(merged.subs(for: topic))
        let highlighted = TopicPickerQuery.matchingSubs(subs, needle: trimmedFilter)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        expanded = isOpen ? nil : topic.id
                    }
                } label: {
                    HStack(spacing: 10) {
                        ClayArtImage(source: .topic(topic.id))
                            .frame(width: 32, height: 32)
                            .clipShape(Circle())
                        Text(topic.name)
                            .textRole(.cardTitle, color: Tokens.ink)
                        if custom {
                            Text("yours")
                                .font(Typo.ui(11, .semibold))
                                .foregroundStyle(topic.palette.deep)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(topic.palette.tint, in: Capsule())
                        }
                        Spacer()
                        Text("\(subs.count)")
                            .textRole(.meta)
                        Image(systemName: isOpen ? "chevron.up" : "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Tokens.inkSecondary)
                    }
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if custom, let entry = customTopics.first(where: { $0.id == topic.id }) {
                    Menu {
                        Button("Rename") {
                            renameDraft = entry.name
                            renamingTopic = entry
                        }
                        Button("Delete", role: .destructive) {
                            confirmingDeleteTopic = entry
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Tokens.inkMeta)
                    }
                }
            }

            if isOpen {
                FlowChips(
                    items: subs,
                    custom: Set(subs.filter { merged.isCustom($0, in: topic) }),
                    highlighted: highlighted,
                    selected: marked.topicID == topic.id ? marked.subtopic : nil,
                    onPick: { sub in choose(sub, in: topic.id) },
                    onRename: { name in
                        guard let entry = customSub(named: name, in: topic.id) else { return }
                        renameDraft = entry.name
                        renamingSub = entry
                    },
                    onDelete: { name in
                        confirmingDeleteSub = customSub(named: name, in: topic.id)
                    },
                    tint: { topic.palette }
                )

                // The two ways to add under this topic, as chips among the
                // chips — the web's "+ Add a subtopic" pill — not a line of
                // small text under them.
                FlowLayout(spacing: Tokens.chipGap) {
                    addChip(label: "Add a subtopic", palette: topic.palette) {
                        newSubtopicTopic = topic
                        // Empty, always: the search text is how they found
                        // this topic ("mar" for Marketing), not a name for
                        // something under it. The chip after this one is the
                        // way to use what was typed.
                        newSubtopicName = ""
                    }
                    if canAdd(trimmedFilter, to: topic), !trimmedFilter.isEmpty {
                        addChip(label: "Use \u{201C}\(trimmedFilter)\u{201D} as a subtopic",
                                palette: topic.palette) {
                            addSubtopic(trimmedFilter, to: topic)
                        }
                    }
                }
                .padding(.top, 2)

                let justOn = marked.topicID == topic.id && marked.subtopic == nil
                Button {
                    choice = Choice(topicID: topic.id, subtopic: nil)
                    Haptics.tap()
                } label: {
                    HStack(spacing: 5) {
                        if justOn {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                        }
                        Text("Just \(topic.name) — no subtopic")
                            .textRole(.chip, color: justOn ? Tokens.ink : Tokens.inkSecondary)
                    }
                    .foregroundStyle(Tokens.ink)
                    .frame(minHeight: Tokens.minTapTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(justOn ? .isSelected : [])
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .cardSurface(radius: Tokens.cardRadius)
    }

    /// The Add sheet's dashed "+ New side quest" chip, in the topic's palette.
    private func addChip(label: String, palette: CategoryPalette, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
                Text(label)
                    .textRole(.chip)
                    .lineLimit(1)
            }
            .foregroundStyle(palette.deep)
            .padding(.horizontal, 12)
            .frame(minHeight: ChipSize.topic.height)
            .overlay(
                Capsule().strokeBorder(palette.mid,
                                       style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            )
            .tappableChip()
        }
        .buttonStyle(ChipStyle())
    }

    private func customSub(named name: String, in topicID: String) -> CustomSubtopic? {
        customSubtopics.first {
            $0.categoryID == topicID && $0.name.caseInsensitiveCompare(name) == .orderedSame
        }
    }

    /// Clearing search must not collapse the open topic. Auto-expand only
    /// when nothing is open (or the open row filtered out).
    ///
    /// The row that opens is the **first** one, which `TopicPickerQuery.shown`
    /// now ranks as the best match. It used to be the first row that matched
    /// through a *subtopic*, which is how "runn" opened Fitness while the
    /// user's own Running topic sat underneath it, closed — the app expanding
    /// its second-best guess and leaving the right answer looking like a
    /// dead end.
    private func reconcileExpansion(needle: String) {
        if let expanded, shown.contains(where: { $0.id == expanded }) {
            return
        }
        guard !needle.isEmpty else { return }
        expanded = shown.first?.id
    }

    /// Every change of the search text: back to the top of the list, where
    /// the matches are, with the first (best) match open. Without the jump a
    /// list that had been scrolled down to the picked topic stayed there
    /// while the matches drew above it: "Cycl" showed an empty screen with
    /// Sports › Cycling scrolled off the top.
    private func showMatches(for needle: String, _ proxy: ScrollViewProxy) {
        guard !needle.isEmpty else {
            // Clearing the search keeps the open topic, and goes to it.
            scrollToExpanded(proxy)
            return
        }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            proxy.scrollTo(Self.top, anchor: .top)
            expanded = shown.first?.id
        }
    }

    private static let top = "picker-top"

    private func scrollToExpanded(_ proxy: ScrollViewProxy) {
        // While searching the list stays at its top (`showMatches`): the
        // first match is the open one.
        guard trimmedFilter.isEmpty else { return }
        // Something was just made: `reveal` scrolls, once, without animating.
        guard made == nil else { return }
        let target = expanded
        guard let target, shown.contains(where: { $0.id == target }) else { return }
        Task { @MainActor in
            withAnimation(.easeOut(duration: 0.18)) {
                proxy.scrollTo(target, anchor: .top)
            }
        }
    }

    /// A subtopic chip: selects it (clearing any other choice); touching
    /// the selected one leaves its topic chosen with no subtopic. With
    /// `topicOnly`, it chooses its topic. The list stays open.
    private func choose(_ sub: String, in topicID: String) {
        if topicOnly {
            choice = Choice(topicID: topicID, subtopic: nil)
        } else if marked.topicID == topicID,
                  marked.subtopic?.caseInsensitiveCompare(sub) == .orderedSame {
            choice = Choice(topicID: topicID, subtopic: nil)
        } else {
            choice = Choice(topicID: topicID, subtopic: sub)
        }
        Haptics.tap()
    }

    /// The pinned button: the choice goes to the bindings, then the list
    /// closes. With no choice it closes and changes nothing ("Keep …").
    private func confirm() {
        if let choice {
            categoryID = choice.topicID
            subcategory = topicOnly ? nil : choice.subtopic
        }
        dismiss()
    }

    /// Something was just made in this topic: the search gives up the
    /// keyboard, so the row (at the bottom of the list, for a new topic) is
    /// not left behind it and the pinned buttons, and `reveal` scrolls to it.
    private func showMade(_ topicID: String) {
        searchFocused = false
        made = Made(topicID: topicID)
    }

    /// Once the keyboard has gone, the made row's top at the top of the
    /// list, so its subtopics and "Add a subtopic" show under it (at the end
    /// of the list the scroll stops at the bottom, the row above the pinned
    /// buttons).
    private func reveal(_ topicID: String, _ proxy: ScrollViewProxy) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            // Not animated: an animated scroll to a row the list can't
            // bring to its top (the last one) never reports itself done.
            proxy.scrollTo(topicID, anchor: .top)
            made = nil
        }
    }

    private func addSubtopic(_ raw: String, to topic: Topic) {
        let formatted = TaxonomyName.formatted(raw)
        guard !formatted.isEmpty else { return }
        if canAdd(formatted, to: topic) {
            context.insert(CustomSubtopic(categoryID: topic.id, name: formatted))
            try? context.save()
            Usage.shared.record(.subtopicAdded)
            Haptics.success()
        } else {
            Haptics.tap()
        }
        let existingName = merged.subs(for: topic).first {
            $0.caseInsensitiveCompare(formatted) == .orderedSame
        }
        choice = Choice(topicID: topic.id, subtopic: topicOnly ? nil : (existingName ?? formatted))
        expanded = topic.id
        showMade(topic.id)
    }

    private func addTopic(_ raw: String) {
        let formatted = TaxonomyName.formatted(raw)
        guard formatted.count >= 2 else { return }
        filter = ""

        if let existing = customTopics.first(where: { $0.name.caseInsensitiveCompare(formatted) == .orderedSame }) {
            choice = Choice(topicID: existing.id, subtopic: nil)
            expanded = existing.id
            showMade(existing.id)
            newTopicName = ""
            Haptics.tap()
            return
        }

        if let builtin = Taxonomy.all.first(where: { $0.name.caseInsensitiveCompare(formatted) == .orderedSame }) {
            choice = Choice(topicID: builtin.id, subtopic: nil)
            expanded = builtin.id
            showMade(builtin.id)
            newTopicName = ""
            Haptics.tap()
            return
        }

        let wantedID = CustomTopic.makeID(from: formatted)
        var lookup = FetchDescriptor<CustomTopic>(predicate: #Predicate { $0.id == wantedID })
        lookup.fetchLimit = 1
        if let existing = try? context.fetch(lookup).first {
            existing.deletedAt = nil
            existing.name = formatted
            existing.updatedAt = .now
            try? context.save()
            choice = Choice(topicID: existing.id, subtopic: nil)
            expanded = existing.id
            showMade(existing.id)
            newTopicName = ""
            Haptics.success()
            return
        }

        let topic = CustomTopic(name: formatted, hue: CustomTopic.nextHue(existing: customTopics))
        context.insert(topic)
        try? context.save()
        Usage.shared.record(.topicCreated)
        choice = Choice(topicID: topic.id, subtopic: nil)
        expanded = topic.id
        showMade(topic.id)
        newTopicName = ""
        Haptics.success()
    }
}

/// Wrapping chip row — subcategory lists run long and a horizontal scroller
/// hides most of them. Custom chips carry a menu to rename or delete.
struct FlowChips: View {
    let items: [String]
    var custom: Set<String> = []
    var highlighted: Set<String> = []
    /// The subtopic the save is filed under: the topic's deep fill, white
    /// text and a check.
    var selected: String? = nil
    let onPick: (String) -> Void
    var onRename: ((String) -> Void)?
    var onDelete: ((String) -> Void)?
    let tint: () -> CategoryPalette

    var body: some View {
        let palette = tint()
        FlowLayout(spacing: Tokens.chipGap) {
            ForEach(items, id: \.self) { item in
                let isCustom = custom.contains { $0.caseInsensitiveCompare(item) == .orderedSame }
                let isHit = highlighted.contains { $0.caseInsensitiveCompare(item) == .orderedSame }
                let isOn = selected.map { $0.caseInsensitiveCompare(item) == .orderedSame } ?? false
                Button { onPick(item) } label: {
                    HStack(spacing: 5) {
                        if isOn {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        Text(item)
                            .textRole(.chip, color: isOn ? .white : palette.deep)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: ChipSize.topic.height)
                    .background(isOn ? palette.deep : palette.tint, in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(palette.deep.opacity(isHit && !isOn ? 1 : 0), lineWidth: 1.5)
                    )
                    .frame(minHeight: Tokens.minTapTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(ChipStyle())
                .accessibilityLabel(item)
                .accessibilityAddTraits(isOn || isHit ? .isSelected : [])
                .contextMenu {
                    if isCustom {
                        Button("Rename") { onRename?(item) }
                        Button("Delete", role: .destructive) { onDelete?(item) }
                    }
                }
            }
        }
    }
}

// `FlowLayout` lives in Core/Layout/FlowLayout.swift (shared with the filing screen).
