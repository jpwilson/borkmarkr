import SwiftUI
import SwiftData

/// "Edit save": the filing screen (`FilingScreen`) on a save you already
/// have, on a `FilingState` from `FilingHost.editing`. The same wheel,
/// Subtopics, Tags, Title, Note and Side quest as right after saving, so a
/// save is changed in one place and the same way it was filed.
///
/// Nothing is written until the person acts (the state's rule). Done, or
/// swiping the sheet away, hands the host the toast line ("Filed to …") and
/// an Undo that puts back everything the screen changed, title and note
/// included. There is no "Remove this save" here: deleting stays on the
/// detail sheet and in the press-and-hold menu.
///
/// Opened from the detail sheet (its Edit button, and taps on the topic,
/// a tag, the title, the note or the side quests) and from "Edit…" in the
/// press-and-hold menu (`\.editSave`, presented by `RootView`).
struct EditSaveSheet: View {
    let bookmark: Bookmark
    /// What to say once the sheet has gone, and how to take it back.
    let onSaved: (String, (() -> Void)?) -> Void

    @Environment(\.accent) private var accent
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @Query(filter: #Predicate<Bookmark> { $0.deletedAt == nil })
    private var allBookmarks: [Bookmark]

    @Query(
        filter: #Predicate<Mission> { $0.deletedAt == nil && !$0.isArchived },
        sort: \Mission.createdAt, order: .reverse
    )
    private var quests: [Mission]

    @Query(filter: #Predicate<CustomTopic> { $0.deletedAt == nil })
    private var customTopics: [CustomTopic]

    @Query(filter: #Predicate<CustomSubtopic> { $0.deletedAt == nil })
    private var customSubtopics: [CustomSubtopic]

    @State private var filing: FilingState?
    /// "All topics": opened with nothing picked (so Cancel changes nothing),
    /// with the save's current filing open and its subtopic marked.
    @State private var showingPicker = false
    @State private var pickedTopic: String?
    @State private var pickedSub: String?
    @State private var showingNewQuest = false
    /// The side quests there were when "+ New side quest" opened, so the one
    /// it makes can be switched on.
    @State private var questsBefore: Set<String> = []

    var body: some View {
        // A ZStack, not a Group: the appear/disappear below must belong to
        // the sheet, not to whichever child is showing.
        ZStack {
            Tokens.paper.ignoresSafeArea()
            if let filing {
                FilingScreen(
                    state: filing, bookmark: bookmark, quests: quests,
                    onAllTopics: openPicker,
                    onNewQuest: openNewQuest,
                    finishTitle: QuickFileCopy.done,
                    onDone: finish
                ) {
                    ClaySheetHeader(title: "Edit save")
                }
            }
        }
        .presentationDetents([.large])
        .claySheet()
        .sheet(isPresented: $showingPicker, onDismiss: filePick) {
            TopicPickerSheet(categoryID: $pickedTopic, subcategory: $pickedSub,
                             current: (filing?.topicID, filing?.subtopic))
                .environment(\.accent, accent)
        }
        .sheet(isPresented: $showingNewQuest, onDismiss: attachNewQuest) {
            NewMissionSheet().environment(\.accent, accent)
        }
        .onAppear(perform: prepare)
        // Swiped away: what is shown stays, with Undo.
        .onDisappear(perform: closeIfSwiped)
    }

    private func prepare() {
        guard filing == nil else { return }
        let state = FilingHost.editing(
            bookmark, bookmarks: allBookmarks, customTopics: customTopics,
            customSubtopics: customSubtopics, context: context)
        state.wheel.onMore = { openPicker() }
        filing = state
    }

    // MARK: Closing

    private func finish() {
        guard let filing, !filing.isClosed else { return dismiss() }
        let line = filing.done()
        countFiling(filing)
        dismiss()
        onSaved(line, { filing.undo() })
    }

    private func closeIfSwiped() {
        guard let filing, !filing.isClosed else { return }
        let line = filing.dismissed()
        countFiling(filing)
        onSaved(line, { filing.undo() })
    }

    private func countFiling(_ filing: FilingState) {
        if let event = filing.filedEvent(in: .edit) { Usage.shared.record(event) }
    }

    // MARK: All topics, new side quest

    private func openPicker() {
        pickedTopic = nil
        pickedSub = nil
        showingPicker = true
    }

    /// "All topics" closed (confirmed, cancelled or swiped): the screen
    /// learns the topics and subtopics made there, then a confirmed pick
    /// spins the wheel to it, as if spun to.
    private func filePick() {
        guard let filing else { return }
        FilingHost.refresh(filing, context: context)
        guard let topic = pickedTopic else { return }
        filing.pick(topicID: topic, subtopic: pickedSub)
    }

    private func openNewQuest() {
        questsBefore = Set(FilingHost.missions(in: context).map(\.id))
        showingNewQuest = true
    }

    /// A side quest made from "+ New side quest" holds this save.
    private func attachNewQuest() {
        guard let filing, !filing.isClosed else { return }
        let made = FilingHost.missions(in: context).filter { !questsBefore.contains($0.id) && !$0.isArchived }
        for quest in made where !filing.questIDs.contains(quest.id) {
            filing.toggleQuest(quest.id)
        }
        questsBefore = []
    }
}

/// "Edit…" in the press-and-hold menu: opens "Edit save" for a bork. The
/// root provides it (and presents the sheet, with the toast and Undo);
/// where nothing provides it, the menu leaves the item out.
private struct EditSaveKey: EnvironmentKey {
    static var defaultValue: ((Bookmark) -> Void)? { nil }
}

extension EnvironmentValues {
    var editSave: ((Bookmark) -> Void)? {
        get { self[EditSaveKey.self] }
        set { self[EditSaveKey.self] = newValue }
    }
}
