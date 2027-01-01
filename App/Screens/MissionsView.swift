import SwiftUI
import SwiftData

/// Side quests — what you're working on, and the borks that serve it.
///
/// Code type is still `Mission`. The UI noun is side quest. A quest is a reason
/// (become / decide / explore), not a topic. Topics file what a thing *is*.
struct MissionsView: View {
    var account: Account? = nil
    /// Set by Browse's sort chips. Defaulted so nothing else that embeds this
    /// view has to know the option exists.
    var sort: BrowseSort = .fallback

    @Environment(\.accent) private var accent
    @Environment(\.modelContext) private var context

    /// The one-time explainer. Set the first time Side quests opens with no
    /// quest in it; someone who already made one does not need telling.
    @AppStorage("sideQuestExplainerSeen") private var explainerSeen = false

    @Query(
        filter: #Predicate<Mission> { $0.deletedAt == nil && !$0.isArchived },
        sort: \Mission.createdAt, order: .reverse
    )
    private var missions: [Mission]

    @Query(filter: #Predicate<Bookmark> { $0.deletedAt == nil })
    private var bookmarks: [Bookmark]

    @State private var creating = false
    @State private var pendingSeed: Mission.Seed?
    @State private var open: Mission?
    @State private var seeds: [Mission.Seed] = []
    @State private var showingExplainer = false
    @State private var startAfterExplainer = false

    /// The quests in the order Browse's sort chips ask for.
    ///
    /// "Most borks" counts only the borks that still exist — a quest whose
    /// links you deleted should not keep its place in the list. "Most recent"
    /// is the later of created and updated, so working on an old quest brings
    /// it back to the top. `rank` carries the query's own newest-first order,
    /// which is what ties fall back to.
    private var sortedMissions: [Mission] {
        let live = Set(bookmarks.map(\.id))
        let entries = missions.enumerated().map { index, mission in
            BrowseSortEntry(
                id: mission.id,
                name: mission.title,
                count: mission.bookmarkIDs.filter(live.contains).count,
                recent: max(mission.createdAt, mission.updatedAt),
                rank: index
            )
        }
        let byID = Dictionary(uniqueKeysWithValues: missions.map { ($0.id, $0) })
        return sort.orderedIDs(entries).compactMap { byID[$0] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if missions.isEmpty {
                guide
            } else {
                ForEach(sortedMissions) { mission in
                    MissionCard(
                        mission: mission,
                        subcategory: Mission.dominantSubcategory(
                            among: mission.attached(from: bookmarks)
                        )
                    ) {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                            mission.toggle()
                            try? context.save()
                        }
                        Haptics.tap()
                    } onOpen: {
                        open = mission
                    }
                }
            }

            if !seeds.isEmpty {
                Text(Copy.fromYourLibrary)
                    .textRole(.label, color: Tokens.inkSecondary)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, missions.isEmpty ? 8 : 16)

                ForEach(seeds) { seed in
                    Button { accept(seed) } label: {
                        QuestSeedRow(seed: seed)
                    }
                    .buttonStyle(PressableStyle(scale: 0.99))
                }
            }

            // The guide above already says all this when there are no quests.
            if !missions.isEmpty {
                howRow.padding(.top, seeds.isEmpty ? 4 : 8)
            }

            Button { creating = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus").font(.system(size: 14, weight: .semibold))
                    Text(Copy.newSideQuest).textRole(.cardTitle)
                }
                .foregroundStyle(Tokens.inkSecondary)
                .frame(maxWidth: .infinity, minHeight: Tokens.slimRowHeight)
                .overlay(
                    RoundedRectangle(cornerRadius: Tokens.cardRadius, style: .continuous)
                        .strokeBorder(Tokens.dashed, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle(scale: 0.99))
        }
        .padding(.horizontal, Tokens.gutter)
        .sheet(isPresented: $creating) {
            NewMissionSheet(seed: pendingSeed)
                .environment(\.accent, accent)
                .onDisappear { pendingSeed = nil }
        }
        .sheet(item: $open) { mission in
            MissionDetailSheet(mission: mission, account: account).environment(\.accent, accent)
        }
        .sheet(isPresented: $showingExplainer, onDismiss: {
            // A sheet cannot present a sheet; the create form waits for this
            // one to leave.
            if startAfterExplainer {
                startAfterExplainer = false
                creating = true
            }
        }) {
            SideQuestExplainerSheet {
                startAfterExplainer = true
                showingExplainer = false
            }
            .environment(\.accent, accent)
        }
        .onAppear {
            #if DEBUG
            // `-newQuest`: the create form, for its screenshot. After the
            // first frame, or the sheet is dropped.
            if ScreenshotDefaults.openNewQuest {
                explainerSeen = true
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(700))
                    creating = true
                }
                return
            }
            #endif
            if !explainerSeen && missions.isEmpty {
                explainerSeen = true
                showingExplainer = true
            }
        }
        .task(id: bookmarks.count + missions.count) {
            #if DEBUG
            if QuestScreenshot.opensFirstQuest, open == nil, let first = sortedMissions.first {
                open = first
            }
            #endif

            let next = Mission.suggested(from: bookmarks, existing: missions)
            seeds = next

            let stiff = missions.filter { $0.title.lowercased().hasPrefix("get into ") }
            for quest in stiff {
                let items = quest.attached(from: bookmarks)
                quest.title = Mission.draftTitle(
                    topic: quest.topic?.name ?? "",
                    subcategory: items.compactMap(\.subcategory).first,
                    titles: items.prefix(6).map(\.displayTitle)
                )
                quest.updatedAt = .now
            }
            if !stiff.isEmpty { try? context.save() }

            let session = await account?.currentSession()
            let stiffSeeds: [Mission.Seed] = stiff.map { quest in
                let items = quest.attached(from: bookmarks)
                return Mission.Seed(
                    title: quest.title,
                    categoryID: quest.categoryID,
                    subcategory: items.compactMap(\.subcategory).first,
                    bookmarkIDs: quest.bookmarkIDs,
                    sampleTitles: items.prefix(6).map(\.displayTitle),
                    blurb: ""
                )
            }
            let refined = await SmartNamer.refine(next + stiffSeeds, session: session)
            let suggestionIDs = Set(next.map(\.id))
            seeds = refined.filter { suggestionIDs.contains($0.id) }
            var renamed = false
            for seed in refined where !suggestionIDs.contains(seed.id) {
                if let quest = stiff.first(where: { $0.categoryID == seed.categoryID || $0.id == seed.id }) {
                    quest.title = seed.title
                    quest.updatedAt = .now
                    renamed = true
                }
            }
            if renamed { try? context.save() }
        }
    }

    private func accept(_ seed: Mission.Seed) {
        let journey = Mission(title: seed.title, categoryID: seed.categoryID)
        journey.bookmarkIDs = seed.bookmarkIDs
        context.insert(journey)
        try? context.save()
        Usage.shared.record(.questCreated(from: .suggestion, bookmarks: journey.bookmarkIDs.count))
        Haptics.success()
        open = journey
    }

    /// A sample opens the create form filled in, not a quest already made:
    /// the name is theirs to change, and "Create" is the button that makes it.
    private func start(_ starter: (title: String, habit: String, categoryID: String)) {
        pendingSeed = Mission.Seed(
            title: starter.title,
            categoryID: starter.categoryID,
            subcategory: nil,
            bookmarkIDs: [],
            sampleTitles: [],
            blurb: "",
            habit: starter.habit
        )
        creating = true
        Haptics.tap()
    }

    // MARK: - Guide

    /// The empty state is the walkthrough. Same card as before — accent
    /// tint, soft stroke, the primary button at the bottom — with the three
    /// moves spelled out (`HowToSheet`'s numbered steps) and four sample
    /// quests as the same poster cards a real quest gets, so what you would
    /// be making is on screen before you make it.
    private var guide: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Copy.whatWorkingOn)
                    .textRole(.sectionTitle, color: Tokens.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(Copy.sideQuestOneLiner)
                    .textRole(.body, color: Tokens.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(Copy.sideQuestGuideSteps.enumerated()), id: \.offset) { index, step in
                    GuideStep(number: index + 1, title: step.title, detail: step.detail)
                }
            }

            Text(Copy.tryOneOfThese)
                .textRole(.label, color: Tokens.inkSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Tokens.gridGap) {
                    ForEach(Mission.starters, id: \.title) { starter in
                        Button { start(starter) } label: {
                            QuestCard(
                                title: starter.title,
                                count: 0,
                                palette: Taxonomy.category(id: starter.categoryID)?.palette ?? NeutralPalette.value,
                                cover: QuestCover.resolve(title: starter.title, categoryID: starter.categoryID),
                                layout: .rail,
                                topicName: Taxonomy.category(id: starter.categoryID)?.name,
                                caption: Copy.sampleQuestCaption
                            )
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 2)
            }
            // Bleed the rail to the card's edges so the posters scroll
            // under them rather than stopping short inside the padding.
            .padding(.horizontal, -16)

            Button(Copy.startSideQuest) { creating = true }
                .buttonStyle(.clayPrimary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    /// A row in the save row's shape: a small clay scene, two lines, a
    /// chevron. It opens the explainer; it is a link, not a nudge.
    private var howRow: some View {
        Button { showingExplainer = true } label: {
            HStack(spacing: 12) {
                QuestArt(motif: .scroll)
                    .frame(width: 36, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: Tokens.thumbRadius, style: .continuous))
                VStack(alignment: .leading, spacing: 0) {
                    Text(Copy.howSideQuestsWork)
                        .textRole(.cardTitle, color: Tokens.ink)
                    Text(Copy.sideQuestCoachLine)
                        .textRole(.meta)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Tokens.inkSecondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(minHeight: Tokens.slimRowHeight)
            .cardSurface()
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.99))
        .accessibilityElement(children: .combine)
    }
}

/// One numbered move in the guide — `HowToSheet.step`, shared by the empty
/// state and the explainer sheet so the two cannot drift.
private struct GuideStep: View {
    let number: Int
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(Typo.ui(12, .bold))
                .foregroundStyle(Tokens.sandInk)
                .frame(width: 24, height: 24)
                .background(Tokens.sand, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .textRole(.cardTitle, color: Tokens.ink)
                Text(detail)
                    .textRole(.meta)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

/// What a side quest is, in plain words, once. `OnboardingView`'s card: a
/// clay scene, a display heading, a line of body copy, the steps in a tinted
/// card, and the same 52pt button at the bottom. Two buttons, both saying
/// what they do.
struct SideQuestExplainerSheet: View {
    let onStart: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 22) {
                    QuestArt(motif: .run)
                        .frame(width: 148, height: 148)
                        .clipShape(RoundedRectangle(cornerRadius: Tokens.slabRadius, style: .continuous))

                    VStack(spacing: 8) {
                        Text(Copy.sideQuestExplainerHeading)
                            .textRole(.screenTitle, color: Tokens.ink)
                            .multilineTextAlignment(.center)
                        Text(Copy.sideQuestExplainerBody)
                            .textRole(.body, color: Tokens.inkSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 30)
                    }

                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(Copy.sideQuestGuideSteps.enumerated()), id: \.offset) { index, step in
                            GuideStep(number: index + 1, title: step.title, detail: step.detail)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardSurface()
                    .padding(.horizontal, Tokens.gutter)
                }
                .padding(.top, 34)
                .padding(.bottom, 16)
            }

            VStack(spacing: 4) {
                Button(Copy.startSideQuest, action: onStart)
                    .buttonStyle(.clayPrimary)

                Button { dismiss() } label: {
                    Text(Copy.notNow)
                        .textRole(.button, color: Tokens.inkSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: Tokens.minTapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Tokens.gutter)
            .padding(.bottom, 8)
        }
        .background(Tokens.paper.ignoresSafeArea())
        .presentationDetents([.large])
        .claySheet()
    }
}

private struct MissionCard: View {
    @Bindable var mission: Mission
    /// The subtopic most of the attached borks share — what the cover
    /// resolver reads after the title.
    let subcategory: String?
    let onTick: () -> Void
    let onOpen: () -> Void

    @Environment(\.accent) private var accent

    private var palette: CategoryPalette {
        mission.topic?.palette ?? NeutralPalette.value
    }

    /// One flat card: the quest row, and for a habit quest a hairline, the
    /// streak, the week and the daily tick inside the same card.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onOpen) {
                QuestCard(
                    title: mission.title,
                    count: mission.bookmarkIDs.count,
                    palette: palette,
                    cover: QuestCover.resolve(
                        title: mission.title,
                        categoryID: mission.categoryID,
                        subcategory: subcategory
                    ),
                    layout: .row,
                    quiet: false,
                    habit: mission.hasHabit,
                    topicName: mission.topic?.name,
                    framed: !mission.hasHabit
                )
            }
            .buttonStyle(PressableStyle(scale: 0.99))

            if mission.hasHabit {
                Tokens.hairline.frame(height: 1).padding(.horizontal, 12)
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            if mission.streak() > 0 {
                                Label("\(mission.streak()) day streak", systemImage: "flame.fill")
                                    .textRole(.meta, color: accent.deep)
                            }
                            Text("\(mission.completions(inLast: 30))/30 days")
                                .textRole(.meta)
                        }
                        WeekStrip(mission: mission, tint: accent.base)
                    }
                    TickButton(done: mission.isDone(), tint: accent.base, action: onTick)
                }
                .padding(12)
            }
        }
        .background {
            if mission.hasHabit {
                RoundedRectangle(cornerRadius: Tokens.cardRadius, style: .continuous)
                    .fill(Tokens.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: Tokens.cardRadius, style: .continuous)
                            .strokeBorder(Tokens.hairline, lineWidth: 1)
                    )
            }
        }
    }
}

/// Big, satisfying, unmissable. The daily tick is the entire retention loop —
/// it should not be a checkbox you hunt for.
private struct TickButton: View {
    let done: Bool
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(done ? tint : Tokens.mutedControl)
                    .frame(width: 40, height: 40)
                Image(systemName: done ? "checkmark" : "circle.dashed")
                    .font(.system(size: done ? 17 : 15, weight: .bold))
                    .foregroundStyle(done ? .white : Tokens.inkFaint)
            }
            .scaleEffect(done ? 1.0 : 0.94)
            .frame(width: Tokens.minTapTarget, height: Tokens.minTapTarget)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(done ? "Done today" : "Mark done today")
    }
}

/// Last seven days at a glance.
private struct WeekStrip: View {
    let mission: Mission
    let tint: Color

    var body: some View {
        HStack(spacing: 5) {
            ForEach(days, id: \.self) { day in
                let done = mission.isDone(on: day)
                VStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(done ? tint : Tokens.mutedControl)
                        .frame(height: 22)
                    Text(letter(for: day))
                        .font(.custom("Instrument Sans", size: 10, relativeTo: .caption2).weight(.semibold))
                        .foregroundStyle(Tokens.inkSecondary)
                }
            }
        }
    }

    private var days: [Date] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        return (0..<7).reversed().compactMap {
            calendar.date(byAdding: .day, value: -$0, to: today)
        }
    }

    private func letter(for day: Date) -> String {
        day.formatted(.dateTime.weekday(.narrow))
    }
}

// MARK: - Create

struct NewMissionSheet: View {
    var seed: Mission.Seed? = nil
    var seedIDs: [String] = []

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent
    @Environment(\.modelContext) private var context

    @State private var title = ""
    @State private var habit = ""
    @State private var categoryID: String?
    @State private var showingPicker = false

    private var canCreate: Bool { !title.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            ClaySheetHeader(title: Copy.newSideQuest)
                .overlay(alignment: .bottomTrailing) {
                    Button("Cancel") { dismiss() }
                        .font(.custom("Instrument Sans", size: 15, relativeTo: .subheadline).weight(.semibold))
                        .foregroundStyle(Tokens.inkSecondary)
                        .frame(minWidth: Tokens.minTapTarget, minHeight: Tokens.minTapTarget)
                        .frame(height: 36)
                }
                .padding(.horizontal, Tokens.gutter)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(Copy.sideQuestOneLiner)
                        .textRole(.body, color: Tokens.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    field(label: "WHAT'S GOING ON", placeholder: "Get through teething", text: $title)
                    field(label: "DAILY HABIT — ONLY IF IT NEEDS ONE", placeholder: "Leave blank for research or exploring", text: $habit)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Topic").textRole(.label, color: Tokens.inkSecondary)
                        Button { showingPicker = true } label: {
                            HStack(spacing: 10) {
                                let topic = Taxonomy.category(id: categoryID)
                                if let topic { TopicDot(palette: topic.palette) }
                                Text(topic?.name ?? "Link a topic")
                                    .textRole(.body, color: topic == nil ? Tokens.inkSecondary : Tokens.ink)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Tokens.inkSecondary)
                            }
                            .searchFieldSurface()
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    Text("Or pick one")
                        .textRole(.label, color: Tokens.inkSecondary)
                        .padding(.top, 4)

                    FlowLayout(spacing: Tokens.chipGap) {
                        ForEach(Mission.templates, id: \.title) { template in
                            TopicChip(
                                template.title,
                                palette: Taxonomy.category(id: template.categoryID)?.palette ?? NeutralPalette.value,
                                isOn: title == template.title
                            ) {
                                title = template.title
                                habit = template.habit
                                categoryID = template.categoryID
                            }
                        }
                    }
                }
                .padding(.horizontal, Tokens.gutter)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button("Create side quest", action: create)
                    .buttonStyle(.clayPrimary)
                    .disabled(!canCreate)
                    .padding(.horizontal, Tokens.gutter)
                    .padding(.top, 12)
                    .padding(.bottom, 8)
                    .background(Tokens.paper)
                    .overlay(alignment: .top) { Tokens.hairline.frame(height: 1) }
            }
        }
        .background(Tokens.paper)
        .onAppear {
            if let seed {
                title = seed.title
                categoryID = seed.categoryID
                if let starterHabit = seed.habit { habit = starterHabit }
            }
        }
        .sheet(isPresented: $showingPicker) {
            TopicPickerSheet(categoryID: $categoryID, subcategory: .constant(nil), topicOnly: true)
                .environment(\.accent, accent)
        }
        .presentationDetents([.large])
        .claySheet()
    }

    private func field(label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .textRole(.label, color: Tokens.inkSecondary)
            TextField(placeholder, text: text)
                .textRole(.body, color: Tokens.ink)
                .searchFieldSurface()
        }
    }

    private func create() {
        let mission = Mission(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            categoryID: categoryID,
            habitName: habit.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        )
        mission.bookmarkIDs = seed?.bookmarkIDs ?? seedIDs
        context.insert(mission)
        try? context.save()
        Usage.shared.record(.questCreated(from: .form, bookmarks: mission.bookmarkIDs.count))
        Haptics.success()
        dismiss()
    }
}

// MARK: - Detail

struct MissionDetailSheet: View {
    @Bindable var mission: Mission
    var account: Account? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent
    @Environment(\.modelContext) private var context

    @Query(filter: #Predicate<Bookmark> { $0.deletedAt == nil }, sort: \Bookmark.savedAt, order: .reverse)
    private var allBookmarks: [Bookmark]

    @State private var detail: Bookmark?
    @State private var editingTitle = false
    @State private var draftTitle = ""
    @State private var draftThoughts = ""
    @State private var newTodo = ""
    @State private var reordering = false
    /// Content identity, not just a count: replacing a save or renaming the
    /// quest invalidates the draft. Failed requests can always be retried.
    @State private var briefAskedFor: String?
    @State private var briefBusy = false
    @State private var briefError: String?

    private var briefInputKey: String? {
        mission.briefRequest(from: attached).map(QuestBrief.inputKey)
    }

    private var attached: [Bookmark] {
        let map = Dictionary(uniqueKeysWithValues: allBookmarks.map { ($0.id, $0) })
        return mission.bookmarkIDs.compactMap { map[$0] }
    }

    private struct Suggestions {
        var label: String
        var items: [Bookmark]
    }

    /// Borks not attached yet that might help — the whole point of linking
    /// quests to the library.
    ///
    /// The quest's own topic first, then its neighbours
    /// (`Mission.relatedTopicIDs`): a Health quest sees what is filed under
    /// Wellness and Fitness too, which is where Seb's breathing reel was.
    /// A quest with no topic, or whose family holds nothing, gets the most
    /// recent borks instead — a new quest always has something to pull in.
    private var suggested: Suggestions {
        let attachedIDs = Set(mission.bookmarkIDs)
        let unattached = allBookmarks.filter { !attachedIDs.contains($0.id) }
        if let categoryID = mission.categoryID {
            let related = Mission.relatedTopicIDs(to: categoryID)
            let same = unattached.filter { $0.categoryID == categoryID }
            let nearby = unattached.filter { $0.categoryID.map(related.contains) ?? false }
            if !same.isEmpty || !nearby.isEmpty {
                let label = nearby.isEmpty
                    ? "FROM THIS TOPIC"
                    : (same.isEmpty ? "FROM NEARBY TOPICS" : "FROM THIS TOPIC AND NEARBY")
                return Suggestions(label: label, items: Array((same + nearby).prefix(10)))
            }
        }
        return Suggestions(label: "RECENTLY SAVED", items: Array(unattached.prefix(10)))
    }

    var body: some View {
        VStack(spacing: 0) {
            // The quest's name wraps to a second line rather than truncating.
            ClaySheetHeader(title: mission.title) { dismiss() }
                .lineLimit(2)
                .padding(.horizontal, Tokens.gutter)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if mission.hasHabit { habitBlock }

                    summaryCard
                    thoughtsCard
                    todoCard

                    HStack {
                        section("ON THIS SIDE QUEST", count: attached.count)
                        Spacer()
                        if attached.count > 1 {
                            Button(reordering ? "Done" : "Reorder") {
                                withAnimation(.easeOut(duration: 0.18)) { reordering.toggle() }
                            }
                            .buttonStyle(.clayQuiet)
                        }
                    }

                    if attached.isEmpty {
                        Text("Nothing attached yet. Pull in the bookmarks that actually help.")
                            .textRole(.body, color: Tokens.inkSecondary)
                    } else {
                        ForEach(Array(attached.enumerated()), id: \.element.id) { index, bookmark in
                            HStack(spacing: 8) {
                                if reordering {
                                    VStack(spacing: 4) {
                                        Button {
                                            moveBork(from: index, by: -1)
                                        } label: {
                                            Image(systemName: "chevron.up")
                                                .font(.system(size: 11, weight: .bold))
                                        }
                                        .disabled(index == 0)
                                        Button {
                                            moveBork(from: index, by: 1)
                                        } label: {
                                            Image(systemName: "chevron.down")
                                                .font(.system(size: 11, weight: .bold))
                                        }
                                        .disabled(index == attached.count - 1)
                                    }
                                    .foregroundStyle(accent.deep)
                                    .buttonStyle(.plain)
                                }
                                Button { detail = bookmark } label: {
                                    BookmarkRow(bookmark: bookmark)
                                }
                                .buttonStyle(PressableStyle())
                            }
                        }
                    }

                    let picks = suggested
                    if !picks.items.isEmpty {
                        section(picks.label, count: picks.items.count)
                        ForEach(picks.items) { bookmark in
                            HStack(spacing: 10) {
                                Button { detail = bookmark } label: {
                                    BookmarkRow(bookmark: bookmark)
                                }
                                .buttonStyle(PressableStyle())

                                Button {
                                    mission.bookmarkIDs.append(bookmark.id)
                                    mission.updatedAt = .now
                                    try? context.save()
                                    Haptics.tap()
                                } label: {
                                    Image(systemName: "plus.circle.fill")
                                        .font(.system(size: 24))
                                        .foregroundStyle(accent.base)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Add to this side quest")
                            }
                        }
                    }
                }
                .padding(.horizontal, Tokens.gutter)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) { footerBar }
        }
        .background(Tokens.paper)
            .alert("Rename side quest", isPresented: $editingTitle) {
                TextField("Name", text: $draftTitle)
                Button("Save") {
                    let cleaned = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty {
                        mission.title = cleaned
                        mission.updatedAt = .now
                        try? context.save()
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .sheet(item: $detail) { DetailSheet(bookmark: $0, from: .quest).environment(\.accent, accent) }
            .recordsOnce(.questOpened(bookmarks: mission.bookmarkIDs.count))
            .onAppear {
                draftThoughts = mission.detail ?? ""
                #if DEBUG
                if let canned = QuestScreenshot.cannedBrief, mission.briefText == nil {
                    mission.storeBrief(canned, count: attached.count)
                }
                #endif
            }
            .task(id: briefInputKey) { await refreshBrief() }
        .presentationDetents([.large])
        .claySheet()
    }

    /// Delete, rename and share as quiet circles beside the one main action,
    /// as on a bork's detail sheet.
    private var footerBar: some View {
        HStack(spacing: 10) {
            Button(role: .destructive) {
                mission.deletedAt = .now
                try? context.save()
                Usage.shared.record(.questDeleted)
                dismiss()
            } label: {
                footerIcon("trash", color: Tokens.destructive)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Delete side quest")

            Button {
                draftTitle = mission.title
                editingTitle = true
            } label: {
                footerIcon("pencil", color: Tokens.ink)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Rename side quest")

            ShareLink(item: mission.shareText(from: allBookmarks)) {
                footerIcon("square.and.arrow.up", color: Tokens.ink)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Share this side quest")

            Button("Done") { dismiss() }
                .buttonStyle(.clayPrimary)
        }
        .padding(.horizontal, Tokens.gutter)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(Tokens.paper)
        .overlay(alignment: .top) { Tokens.hairline.frame(height: 1) }
    }

    /// A 54 pt white circle with a hairline, beside the primary pill.
    private func footerIcon(_ symbol: String, color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(color)
            .frame(width: Tokens.primaryButtonHeight, height: Tokens.primaryButtonHeight)
            .background(Tokens.surface, in: Circle())
            .overlay(Circle().strokeBorder(Tokens.hairline, lineWidth: 1))
            .contentShape(Circle())
    }

    /// Refreshes stale inputs without blocking the quest. The previous draft
    /// stays visible during a retry; failures never masquerade as completion.
    private func refreshBrief(force: Bool = false) async {
        guard let request = mission.briefRequest(from: attached) else { return }
        let key = QuestBrief.inputKey(request)
        let count = attached.count
        if !force && briefAskedFor == key { return }
        if !force && mission.brief?.version == 2 && mission.brief?.inputKey == key &&
            !QuestBrief.isStale(briefAt: mission.briefAt, briefCount: mission.briefBorkCount, count: count) { return }

        // A tap on + re-runs this. Wait, so five quick taps are one call;
        // the task for the previous count is cancelled by the next.
        if mission.briefAt != nil {
            try? await Task.sleep(for: .seconds(2))
            if Task.isCancelled { return }
        }

        guard let session = await account?.currentSession() else {
            briefError = "Sign in to generate a summary. Your quest and steps work without one."
            return
        }
        briefAskedFor = key; briefBusy = true; briefError = nil
        let outcome = await QuestBrief.generate(request, session: session)
        briefBusy = false
        guard !Task.isCancelled, briefInputKey == key else { return }
        switch outcome {
        case .ready(let brief):
            withAnimation(Motion.gentle) { mission.storeBrief(brief, count: count) }
            try? context.save()
        case .unavailable(let message): briefError = message
        }
    }

    /// THE THREAD: the model's brief when there is one, the template
    /// otherwise, and the model's next actions under it with a + that puts
    /// one on the to-do list — the same + as the rows further down.
    private var summaryCard: some View {
        let brief = mission.brief
        let pending = QuestBrief.pendingSteps(brief, existing: mission.todos.map(\.title))
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Text("THE THREAD")
                    .textRole(.label)
                    .foregroundStyle(Tokens.mutedHeading)
                if brief != nil {
                    Image(systemName: "sparkles")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(accent.deep)
                }
            }
            Text(brief?.summary ?? mission.summary(from: allBookmarks))
                .textRole(.body, color: Tokens.ink)
                .fixedSize(horizontal: false, vertical: true)

            if let brief {
                Text(brief.basis == "saved_text" ? "AI draft from saved excerpts — check the originals."
                     : brief.basis == "goal_only" ? "AI draft from your goal, not saved evidence."
                     : "AI draft from titles only — source details may be missing.")
                    .textRole(.meta)
                ForEach((brief.source_ids ?? []).compactMap { id in attached.first { $0.id == id } }) { source in
                    Button { detail = source } label: {
                        Label(source.displayTitle, systemImage: "link").textRole(.meta, color: accent.deep).lineLimit(2)
                    }.buttonStyle(.plain)
                }
            }
            if briefBusy { ProgressView("Reading saved excerpts…").textRole(.meta) }
            // A draft on screen is the answer; a failed refresh under it read
            // as the draft being wrong (FINDINGS, 18). Shown only when there
            // is no brief at all. `QuestBrief`'s messages are already plain.
            if brief == nil, let briefError {
                Text(briefError)
                    .textRole(.meta)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Button(brief == nil && briefError != nil ? "Retry summary" : brief == nil ? "Generate summary" : "Refresh summary") {
                Task { await refreshBrief(force: true) }
            }
            .buttonStyle(.clayQuiet)
            .disabled(briefBusy)
            .padding(.vertical, -6)
            Text("Uses up to 12 saved posts. Your private notes are not sent.")
                .textRole(.meta)

            if !pending.isEmpty {
                Text(Copy.suggestedSteps)
                    .textRole(.label)
                    .foregroundStyle(Tokens.mutedHeading)
                    .padding(.top, 4)
                ForEach(pending, id: \.self) { step in
                    HStack(spacing: 10) {
                        Text(step)
                            .textRole(.body, color: Tokens.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button { adopt(step) } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 22))
                                .foregroundStyle(accent.base)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add “\(step)” to your to-do list")
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 8)
                    .padding(.vertical, 6)
                    .background(Tokens.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                Text(Copy.suggestedStepsHint)
                    .textRole(.meta)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private func adopt(_ step: String) {
        withAnimation(Motion.snap) {
            mission.todos = mission.todos + [QuestTodo(title: step)]
        }
        try? context.save()
        Haptics.tap()
    }

    private var thoughtsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("YOUR THOUGHTS")
                .textRole(.label)
                .foregroundStyle(Tokens.mutedHeading)
            TextField("What are you noticing? What do you want to try?", text: $draftThoughts, axis: .vertical)
                .font(Typo.ui(14.5))
                .lineLimit(3...8)
                .onChange(of: draftThoughts) { _, value in
                    mission.detail = value.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                    mission.updatedAt = .now
                    try? context.save()
                }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private var todoCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("TO-DO")
                .textRole(.label)
                .foregroundStyle(Tokens.mutedHeading)

            ForEach(mission.todos) { item in
                Button {
                    var next = mission.todos
                    if let i = next.firstIndex(of: item) {
                        next[i].done.toggle()
                        mission.todos = next
                        try? context.save()
                    }
                    Haptics.tap()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(item.done ? accent.base : Tokens.inkFaint)
                        Text(item.title)
                            .font(Typo.ui(14.5))
                            .foregroundStyle(item.done ? Tokens.inkMeta : Tokens.ink)
                            .strikethrough(item.done)
                            .multilineTextAlignment(.leading)
                        Spacer()
                        Button {
                            mission.todos = mission.todos.filter { $0.id != item.id }
                            try? context.save()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Tokens.inkFaint)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                TextField("Add a step", text: $newTodo)
                    .font(Typo.ui(14.5))
                    .submitLabel(.done)
                    .onSubmit(addTodo)
                Button(action: addTodo) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(accent.base)
                }
                .buttonStyle(.plain)
                .disabled(newTodo.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private func addTodo() {
        let title = newTodo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        mission.todos = mission.todos + [QuestTodo(title: title)]
        newTodo = ""
        try? context.save()
        Haptics.tap()
    }

    private func moveBork(from index: Int, by delta: Int) {
        var ids = mission.bookmarkIDs
        let next = index + delta
        guard ids.indices.contains(index), ids.indices.contains(next) else { return }
        ids.swapAt(index, next)
        mission.bookmarkIDs = ids
        mission.updatedAt = .now
        try? context.save()
    }

    private var habitBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(mission.habitName ?? "")
                        .font(Typo.ui(15, .bold))
                        .foregroundStyle(Tokens.ink)
                    Text(mission.streak() > 0
                         ? "\(mission.streak()) day streak · \(mission.completions(inLast: 30))/30"
                         : "\(mission.completions(inLast: 30))/30 days this month")
                        .font(Typo.ui(12, .medium))
                        .foregroundStyle(Tokens.inkMeta)
                }
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                        mission.toggle()
                        try? context.save()
                    }
                    Haptics.tap()
                } label: {
                    ZStack {
                        Circle()
                            .fill(mission.isDone() ? accent.base : Tokens.mutedControl)
                            .frame(width: 46, height: 46)
                        Image(systemName: mission.isDone() ? "checkmark" : "circle.dashed")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(mission.isDone() ? .white : Tokens.inkFaint)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private func section(_ label: String, count: Int) -> some View {
        HStack {
            Text(label)
                .textRole(.label)
                .foregroundStyle(Tokens.mutedHeading)
            Text("\(count)")
                .textRole(.label, color: Tokens.inkSecondary)
            Spacer()
        }
        .padding(.top, 6)
    }
}

#if DEBUG
/// Screenshot hooks, DEBUG only. `-openQuest` opens the first quest's sheet
/// on launch; `-questBrief` puts a canned brief on it, so THE THREAD can be
/// photographed without a signed-in session (the fake `-signedIn` session
/// cannot call the function). These belong in `ScreenshotDefaults`, which
/// this round does not touch; move them when that file is next edited.
private enum QuestScreenshot {
    static var opensFirstQuest: Bool { CommandLine.arguments.contains("-openQuest") }

    static var cannedBrief: QuestBrief.Brief? {
        guard CommandLine.arguments.contains("-questBrief") else { return nil }
        return QuestBrief.Brief(
            summary: "You want hips and hamstrings that don't wreck your long runs. Seven bookmarks, mostly mobility drills, and the physio session still on the list.",
            steps: ["Warm up with the hip flow", "Book the physio appointment", "Run the hamstring set Tuesday and Friday"]
        )
    }
}
#endif

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
