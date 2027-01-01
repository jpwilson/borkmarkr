import SwiftUI
import SwiftData
import StoreKit
import UIKit

/// Two taps: paste, then file.
///
/// **Tap 1 saves.** A paste (the paste card, or a paste-sized jump in the
/// field), Return, or a link handed in (`initialURL`) writes the bork at once,
/// with the best offline guess stored as `"automatic"`, before the page has
/// been read. Nothing waits on the network. A link that is being *typed* is
/// different — when it pauses, its page is read and a "Bork it" button is
/// offered, and nothing is saved until that is tapped, so a half-typed link
/// never becomes a bork.
///
/// **Then the filing screen** (`FilingScreen` on a `FilingState` from
/// `FilingHost.adding`): the wheel, Subtopics, Tags, Title, Note and Side
/// quest, all on one page, every change written as it happens. Done (the one
/// Done, pinned) or a swipe closes it with "Saved to Fitness › Running" and
/// Undo, always; Undo takes back everything the screen did, and a save made
/// here leaves the library. Nothing closes by itself.
///
/// The page, the on-screen text and the model's answer arrive while the
/// screen is up and go to the state (`applyLate`, `setFetchedTitle`), which
/// re-deals an untouched wheel or offers a chip once anything was changed.
/// After the screen has gone, the model's answer can still become the stored
/// guess (`keepGuess`, by `EnrichmentPolicy`), as before.
struct AddSheet: View {
    var initialURL: URL?
    /// What to say once the sheet has gone, and how to take it back (the
    /// toast's Undo), when it can be taken back.
    let onSaved: (String, (() -> Void)?) -> Void
    /// The signed-out limit was reached before this save could land. Hands the
    /// link back so the wall can raise and, after sign-up, the sheet can reopen
    /// with it already pasted. See `SaveLimit`.
    var onLimitReached: (URL) -> Void = { _ in }
    /// Only used to reach AI categorisation, which needs a signed-in session.
    /// Optional so the sheet still works in previews and when signed out.
    var account: Account?

    @Environment(\.accent) private var accent
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var scenePhase

    @Query(filter: #Predicate<Bookmark> { $0.deletedAt == nil })
    private var allBookmarks: [Bookmark]

    @Query(
        filter: #Predicate<Mission> { $0.deletedAt == nil && !$0.isArchived },
        sort: \Mission.createdAt, order: .reverse
    )
    private var journeys: [Mission]

    /// Your own topics, for the wheel's list and the order ties break in.
    @Query(filter: #Predicate<CustomTopic> { $0.deletedAt == nil })
    private var customTopics: [CustomTopic]

    /// Your own subtopics, for the Subtopics rail.
    @Query(filter: #Predicate<CustomSubtopic> { $0.deletedAt == nil })
    private var customSubtopics: [CustomSubtopic]

    enum Step { case paste, details }

    @State private var step = Step.paste
    @State private var urlText = ""
    /// The page's title (or the one made from the link), for ranking and the
    /// paste step's preview. Once saved, the screen's Title is `filing.title`.
    @State private var title = ""
    @State private var author: String?
    /// "All topics" on the wheel. It opens with nothing picked, so closing it
    /// (Cancel, or swiping it away) changes nothing; a pick spins to it.
    @State private var showingPicker = false
    @State private var pickedTopic: String?
    @State private var pickedSub: String?
    @State private var error: String?
    @State private var imageURL: URL?
    @State private var duration: Int?
    @State private var postedAt: Date?
    /// Whether the title came from the page or was generated.
    @State private var titleWasFetched = false
    /// The preview ran out of time. The bork saves without one, and
    /// enrichment fills it in afterwards.
    @State private var previewTimedOut = false
    /// The page has been read: before tap 1 for a typed link, after it for
    /// everything else.
    @State private var previewFetched = false
    /// This sheet has just saved its link. It is on its way out, and the
    /// bork it made must not read, mid-dismissal, as "Already in your
    /// library" — which it did, for the half second the sheet slid away.
    @State private var didSave = false
    /// `og:description` — the full caption on Instagram and TikTok. Read for
    /// filing, shown nowhere, saved nowhere.
    @State private var pageDescription: String?
    @State private var showingNewJourney = false
    /// The side quests there were when "+ New side quest" opened, so the one
    /// it makes can be switched on.
    @State private var questsBefore: Set<String> = []
    /// Whether the pasteboard holds text or a URL. Drives whether the paste
    /// card is on screen at all; see `refreshClipboard`.
    @State private var clipboardHasContent = false
    /// Set by "Save again anyway". The save that follows enriches the bork in
    /// place exactly as it always has; this is only so the card does not come
    /// straight back if that save is refused (the limit wall) rather than
    /// dismissing the sheet.
    @State private var saveAnyway = false
    /// The bork the duplicate card's "Open it" is showing.
    @State private var openingDuplicate: Bookmark?
    @FocusState private var urlFocused: Bool

    // MARK: Filing

    /// The bork tap 1 wrote. Everything after it edits a save that exists.
    @State private var saved: Bookmark?
    /// Tap 1 made it, so "Remove this save" may delete it and Undo removes
    /// it. False when it re-saved a bork that was already in the library.
    @State private var createdHere = false
    /// The filing screen's state, from tap 1 on.
    @State private var filing: FilingState?
    @State private var memory = FilingMemory.empty
    @State private var order: [String] = []
    /// A re-saved bork's own filing, which leads its wheel.
    @State private var pin: FilingPin?
    @State private var aiAnswer: Categorizer.Suggestion?
    @State private var onScreenText: String?
    /// A typed link has paused: its page is being read and "Bork it" is on
    /// offer. Nothing is saved until it is tapped.
    @State private var typedReady = false
    @State private var via = UsageEvent.Via.paste

    /// Borks that count against the signed-out limit. `allBookmarks` also
    /// feeds tag suggestions, where a waiting bork's tags are perfectly good
    /// history — so the filter lives here rather than in the query.
    private var liveCount: Int {
        allBookmarks.count { !$0.isWaiting }
    }

    private var parsedURL: URL? {
        let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4 else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: withScheme), let host = url.host, host.contains(".") else { return nil }
        return url
    }

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case .paste:
                    VStack(spacing: 0) {
                        sheetHeader
                            .padding(.horizontal, Tokens.gutter)
                        pasteStep
                            .frame(maxHeight: .infinity, alignment: .top)
                    }
                case .details:
                    detailsStep
                }
            }
            .background(Tokens.paper)
            .toolbar(.hidden, for: .navigationBar)
            .alert("Couldn't save", isPresented: .constant(error != nil)) {
                Button("OK") { error = nil }
            } message: {
                Text(error ?? "")
            }
        }
        .presentationDetents([.large])
        .claySheet()
        // "All topics" on the wheel. Opened with nothing picked, so closing
        // it changes nothing; a pick spins the wheel to it.
        .sheet(isPresented: $showingPicker, onDismiss: filePick) {
            TopicPickerSheet(categoryID: $pickedTopic, subcategory: $pickedSub,
                             current: (filing?.topicID, filing?.subtopic))
                .environment(\.accent, accent)
        }
        .sheet(isPresented: $showingNewJourney, onDismiss: attachNewQuest) {
            NewMissionSheet().environment(\.accent, accent)
        }
        // Where they change the topic, add a note, or delete it — the sheet
        // they would have opened from the Library, opened from here instead.
        .sheet(item: $openingDuplicate) { bork in
            DetailSheet(bookmark: bork, from: .duplicate).environment(\.accent, accent)
        }
        .onAppear {
            prepare()
            if let initialURL, urlText.isEmpty {
                urlText = initialURL.absoluteString
                saveNow()
            }
            #if DEBUG
            // Let this sheet finish presenting first; SwiftUI drops a
            // presentation raised into another sheet's transition.
            if ScreenshotDefaults.pickerQuery != nil {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(800))
                    openPicker()
                }
            }
            #endif
        }
        // Swiped away after tap 1: what is shown stays, with Undo.
        .onDisappear(perform: closeIfSwiped)
    }

    // MARK: Header

    /// A's sheet header: the grabber band, then the title at 17/600 on the
    /// left. Before tap 1 the one way out is Cancel; once saved there is
    /// nothing to cancel: the pinned Done closes, and the one way back is a
    /// deliberate "Remove this save" in the ••• menu.
    private var sheetHeader: some View {
        ClaySheetHeader(title: saved != nil ? "Saved to bookmarker" : "Add a link")
            .overlay(alignment: .bottomTrailing) {
                HStack(spacing: 2) {
                    if saved != nil {
                        if createdHere {
                            Menu {
                                Button(role: .destructive, action: removeSave) {
                                    Label("Remove this save", systemImage: "trash")
                                }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(Tokens.ink)
                                    .frame(width: 36, height: 36)
                                    .background(Tokens.surface, in: Circle())
                                    .overlay(Circle().strokeBorder(Tokens.hairline, lineWidth: 1))
                                    .frame(width: Tokens.minTapTarget, height: Tokens.minTapTarget)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("More")
                        }
                    } else {
                        Button("Cancel") { dismiss() }
                            .buttonStyle(.clayQuiet)
                    }
                }
                .frame(height: 36)
                .padding(.trailing, -6)
            }
    }

    // MARK: Step 1 — paste

    /// No "Fetch preview" button. Paste a link and it just goes — a button
    /// that only ever has one sensible outcome is a step, not a choice.
    ///
    /// Never read `UIPasteboard` ourselves. A custom Button that peeks at it
    /// is what produced "bookmarker would like to paste from Chimoco" on every
    /// tap — and users would get the same dialog from Instagram, Safari, etc.
    /// `PasteButton` is a system control; iOS grants paste without asking.
    /// Long-press in the field, or the keyboard paste key, also never prompts.
    ///
    /// `hasURLs`, `hasStrings` and `detectPatterns` are the one exception, and
    /// they are not an exception to the rule so much as the reason it can be
    /// kept: they report which *types* and which *patterns* are on the
    /// pasteboard without exposing a single byte of the value, which is
    /// precisely what the paste alert is gated on. They are how the card below
    /// knows whether to exist at all. See `refreshClipboard`.
    private var pasteStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TextField("Paste any link", text: $urlText, axis: .vertical)
                    .font(Typo.mono(13.5))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .focused($urlFocused)
                    .submitLabel(.go)
                    .onSubmit(saveNow)
                    .padding(14)
                    .frame(minHeight: 48)
                    .background(Tokens.surface, in: RoundedRectangle(cornerRadius: Tokens.fieldRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Tokens.fieldRadius, style: .continuous)
                            .stroke(parsedURL != nil ? accent.base.opacity(0.6) : Tokens.hairline,
                                    lineWidth: parsedURL != nil ? 1.5 : 1)
                    )

                if urlText.isEmpty && clipboardHasContent {
                    HStack(spacing: 12) {
                        Text("Paste the link you copied")
                            .textRole(.cardTitle, color: Tokens.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        PasteButton(payloadType: PastedLink.self) { links in
                            applyPasted(links.first)
                        }
                        .labelStyle(.titleAndIcon)
                        .tint(accent.base)
                        .buttonBorderShape(.capsule)
                        // The control sizes itself from its own label, and it
                        // re-renders when the pasteboard changes underneath it.
                        // A floor under that keeps the card the same shape
                        // through the re-render instead of twitching; a floor
                        // rather than a fixed size so a longer system label in
                        // another language is never clipped.
                        .frame(minWidth: 104, minHeight: 36, alignment: .trailing)
                        .accessibilityLabel("Paste the link you copied")
                    }
                    .padding(.vertical, 10)
                    .padding(.leading, 14)
                    .padding(.trailing, 10)
                    .cardSurface(radius: Tokens.cardRadius)
                }

                // A typed link that has paused: what it is, and the button
                // that saves it. Typing never saves on its own.
                if typedReady, let url = parsedURL {
                    VStack(spacing: 12) {
                        linkRow(url, saved: false)
                        Button(Copy.saveVerb, action: saveTyped)
                            .buttonStyle(.clayPrimary)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                HStack(spacing: 6) {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 11, weight: .bold))
                    Text("Saving from another app? Use the share sheet.")
                        .textRole(.meta)
                }
                .foregroundStyle(Tokens.inkSecondary)
            }
            .padding(.horizontal, Tokens.gutter)
            .padding(.top, 8)
            .padding(.bottom, 20)
            .animation(.easeOut(duration: 0.2), value: typedReady)
        }
        .task {
            try? await Task.sleep(for: .milliseconds(250))
            urlFocused = true
        }
        .onAppear(perform: refreshClipboard)
        // `changedNotification` only fires for changes this process can see, so
        // it catches a copy made inside the app and nothing else. Coming back
        // from Instagram is the case that matters and it arrives as a scene
        // phase change instead — both are needed, neither is enough.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshClipboard() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in
            refreshClipboard()
        }
        // Tap 1 by paste or Return. A jump of eight or more characters at
        // once is a paste, never typing; a newline is the Return key, which
        // a vertical field types rather than submits. Both save at once — but
        // only a real link (`PastedLink`), never a fragment.
        .onChange(of: urlText) { old, new in
            guard step == .paste, saved == nil else { return }
            if new.contains(where: \.isNewline) {
                urlText = new.filter { !$0.isNewline }
                saveNow()
            } else if new.count - old.count >= 8 {
                saveNow()
            } else if parsedURL == nil, typedReady {
                typedReady = false
            }
        }
        // A typed link that pauses only reads its page and offers "Bork it".
        // Debounced so it fires once you've stopped, not on every character.
        .task(id: urlText) {
            guard parsedURL != nil, step == .paste else { return }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, step == .paste else { return }
            await peek()
        }
    }

    /// Is there a link on the pasteboard worth offering to paste?
    ///
    /// The old card was unconditional, so an empty clipboard got "Have a link
    /// copied?" over a control that could not be tapped — a prompt to do
    /// something the app had already decided was impossible. Now the card is
    /// simply absent unless there is a link to paste.
    ///
    /// Three questions, none of which reads a byte or raises the "would like
    /// to paste from…" dialog:
    ///
    /// - `hasURLs` — a URL-typed item, which is what "Copy link" writes. Free
    ///   and synchronous; it is the common case and it ends here.
    /// - `hasStrings` — is there any text at all. Note that an *empty* string
    ///   still counts, which is why this cannot be the last word: pasteboards
    ///   in that state are common and the card would be back to lying.
    /// - `detectPatterns(for: [.probableWebURL])` — is there a link somewhere
    ///   *inside* that text. This is the API Apple added for exactly this
    ///   question; it reports the pattern, never the value, and so does not
    ///   notify the user. It is asynchronous, hence the `Task`.
    ///
    /// If detection fails the card is shown. A failure is not evidence that
    /// there is no link, and hiding the only paste affordance on a maybe is
    /// worse than offering one that turns out to have nothing behind it.
    private func refreshClipboard() {
        let board = UIPasteboard.general
        if board.hasURLs {
            clipboardHasContent = true
            return
        }
        guard board.hasStrings else {
            clipboardHasContent = false
            return
        }
        Task { @MainActor in
            clipboardHasContent = await Self.pasteboardHasProbableLink()
        }
    }

    /// `detectPatterns` is callback-shaped; this is the same call as an await.
    ///
    /// The handler is `@Sendable` on purpose. UIKit delivers it on its own
    /// pasteboard queue, and a closure written inside a `@MainActor` member
    /// otherwise inherits that isolation and traps the moment it runs.
    @MainActor
    private static func pasteboardHasProbableLink() async -> Bool {
        let board = UIPasteboard.general
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            board.detectPatterns(for: [.probableWebURL]) { @Sendable result in
                continuation.resume(returning: (try? result.get())?.contains(.probableWebURL) ?? true)
            }
        }
    }

    /// The paste card is tap 1: the link goes in and is saved.
    private func applyPasted(_ link: PastedLink?) {
        guard let url = link?.url else { return }
        urlText = url.absoluteString
        saveNow()
    }

    // MARK: Step 2 — saved: the filing screen

    /// The filing screen on the save tap 1 wrote; before that (a link that
    /// is already in the library) the "Already in your library" card.
    @ViewBuilder
    private var detailsStep: some View {
        if let filing, let bork = saved {
            FilingScreen(
                state: filing, bookmark: bork,
                rowNote: previewFetched && !titleWasFetched ? "couldn't read the page" : nil,
                quests: journeys,
                onAllTopics: openPicker,
                onNewQuest: openNewQuest,
                onDone: finish
            ) {
                sheetHeader
            }
        } else {
            VStack(spacing: 0) {
                sheetHeader
                    .padding(.horizontal, Tokens.gutter)
                ScrollView {
                    VStack(spacing: 14) {
                        if let duplicate { duplicateCard(duplicate) }
                    }
                    .padding(.horizontal, Tokens.gutter)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    // MARK: Already saved

    /// The bork this link would land on, if it is already in the library.
    ///
    /// `allBookmarks` is already filtered to `deletedAt == nil`, so a bork you
    /// deleted and are saving again reads as new — which is the right answer;
    /// `DuplicateSave.match` checks the tombstone again anyway, because that
    /// rule is the one worth being sure of.
    private var duplicate: Bookmark? {
        guard !saveAnyway, !didSave, let url = parsedURL else { return nil }
        return DuplicateSave.match(
            stableID: Bookmark.stableID(for: url),
            in: allBookmarks,
            id: \.id,
            deletedAt: \.deletedAt
        )
    }

    /// Save over the bork that is already there.
    ///
    /// Their filing wins. `Store.save` takes any topic the draft carries, and
    /// the draft carries the categoriser's guess for this link — so without
    /// this, "save again" would quietly re-file a bork the user had already
    /// put somewhere on purpose, which is a worse version of the bug this
    /// whole card exists for. Everything else — a title that reads now, a
    /// cover, a duration, new tags — enriches exactly as it always has.
    private func saveAgain(over bork: Bookmark) {
        guard let url = parsedURL else { return }
        saveAnyway = true
        commit(url, over: bork)
    }

    /// Not a warning and not a wall — a fact and two ways forward.
    ///
    /// Re-saving used to merge into the existing bork with nothing on screen to
    /// say it had, so the two things someone actually wants here are the two
    /// buttons: go and look at the one you have (and change where it's filed,
    /// which is what people usually meant), or go ahead and save over it.
    /// "Bork it" is gone in this state rather than disabled: a live button that
    /// does something you weren't told about is what caused this.
    @ViewBuilder
    private func duplicateCard(_ bork: Bookmark) -> some View {
        let topic = Taxonomy.category(id: bork.categoryID)
        let palette = topic?.palette ?? NeutralPalette.value
        let days = Calendar.current.dateComponents(
            [.day],
            from: Calendar.current.startOfDay(for: bork.savedAt),
            to: Calendar.current.startOfDay(for: .now)
        ).day ?? 0
        let when = DuplicateSave.savedPhrase(daysAgo: days) ?? "saved \(RelativeDate.calendar(bork.savedAt))"
        let filed = DuplicateSave.filedPhrase(topic: topic?.name, subtopic: bork.subcategory)

        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Already in your library")
                    .textRole(.sectionTitle, color: Tokens.ink)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 6) {
                    TopicDot(palette: palette)
                    Text("\(filed) · \(when)")
                        .textRole(.meta)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            savedRow(cover: CoverImage(url: bork.imageURL, topicID: bork.categoryID),
                     title: bork.title.isEmpty ? "Untitled" : bork.title,
                     meta: bork.displayAuthor.map { "\($0) · \(bork.platform.name)" }
                         ?? bork.url?.host ?? bork.platform.name)

            VStack(spacing: 10) {
                Button("Open it") { openingDuplicate = bork }
                    .buttonStyle(.clayPrimary)
                Button("Save again anyway") { saveAgain(over: bork) }
                    .buttonStyle(.claySecondary)
            }
        }
    }

    /// A's saved row: white, hairline, 62 pt, a 44 pt cover at radius 10,
    /// the title at 15/600 over "@author · Platform" in meta.
    private func savedRow<Cover: View>(cover: Cover, title: String, meta: String,
                                       note: String? = nil) -> some View {
        HStack(spacing: 12) {
            cover
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: Tokens.thumbRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .textRole(.cardTitle, color: Tokens.ink)
                    .lineLimit(1)
                (Text(meta) + Text(note.map { " · \($0)" } ?? ""))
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
    }

    /// The thing itself, compact: A's saved row — cover, title, who made it.
    /// Under the "Saved to bookmarker" header this is the confirmation: you
    /// see the post, not a form about it.
    private func linkRow(_ url: URL, saved isSaved: Bool) -> some View {
        let platform = Platform.detect(from: url)
        let creator = (Bookmark.isPlaceholderAuthor(author, url: url, platform: platform)
                       ? Platform.handle(in: url) : author) ?? url.host ?? platform.name
        return savedRow(cover: CoverImage(url: PostContent.isAvatar(imageURL) ? nil : imageURL, topicID: saved?.categoryID),
                        title: title.isEmpty ? Categorizer.fallbackTitle(for: url) : title,
                        meta: creator == platform.name ? creator : "\(creator) · \(platform.name)",
                        note: isSaved && previewFetched && !titleWasFetched ? "couldn't read the page" : nil)
            .animation(.easeOut(duration: 0.2), value: title)
    }

    // MARK: Tap 1 — save

    /// Memory and topic order, ready before tap 1 so ranking then is free.
    private func prepare() {
        _ = MergedTaxonomy(topics: customTopics)
        memory = QuickFileBridge.memory(allBookmarks)
        order = QuickFileBridge.taxonomyOrder(customIDs: customTopics.map(\.id))
    }

    /// Tap 1 by paste, Return or a link handed in: saves at once — but only a
    /// real link (`PastedLink`, which wants a host with a real TLD), and once.
    private func saveNow() {
        guard step == .paste, saved == nil, let link = PastedLink.firstURL(in: urlText) else { return }
        if link.absoluteString != urlText { urlText = link.absoluteString }
        save(link, via: .paste)
    }

    /// Tap 1 by "Bork it", under a typed link whose page has been read.
    private func saveTyped() {
        guard step == .paste, saved == nil, let url = parsedURL else { return }
        save(url, via: .typed)
    }

    private func save(_ url: URL, via: UsageEvent.Via) {
        urlFocused = false
        self.via = via
        // Already in the library: the card that says so, never a silent merge.
        guard duplicate == nil else {
            withAnimation(.easeOut(duration: 0.22)) { step = .details }
            return
        }
        commit(url)
    }

    /// Writes the bork with what is known so far and the best guess as
    /// `"automatic"`, then opens the filing screen on it at once and reads
    /// the page behind it. Re-saving over a bork that is already there keeps
    /// its filing, which leads the wheel.
    private func commit(_ url: URL, over existing: Bookmark? = nil) {
        // The + button raises the wall before the sheet ever opens; this is
        // the last line of defence, for a limit reached while the sheet was
        // up (a share draining behind it, another device syncing). Nothing
        // typed is lost: the link goes back to `RootView`, and after sign-up
        // the sheet reopens with it already in the field.
        if SaveLimit.shouldWall(liveCount: liveCount, signedIn: account?.isSignedIn ?? false) {
            onLimitReached(url)
            dismiss()
            return
        }

        if title.isEmpty { title = Categorizer.fallbackTitle(for: url) }
        if author == nil { author = Categorizer.fallbackAuthor(for: url) }
        let offline = Categorizer.suggest(url: url, title: title, description: pageDescription, author: author)
        pin = existing.flatMap { QuickFileBridge.pin(for: $0) }
        let ranking = rank(url)

        // What is stored before the screen writes its own opening values:
        // the wheel's guess (your history can outrank the keywords), else
        // the Categorizer's; a re-save keeps its filing.
        var categoryID = offline.categoryID
        var subcategory = offline.subcategory
        if ranking.preselect != nil, let best = ranking.candidates.first {
            categoryID = best.categoryID
            subcategory = best.subcategory
        }
        if let existing, let kept = existing.categoryID {
            categoryID = kept
            subcategory = existing.subcategory
        }

        var draft = BookmarkDraft(
            url: url, title: title, author: author,
            platform: Platform.detect(from: url), kind: nil,
            categoryID: categoryID, subcategory: subcategory, tags: offline.tags,
            text: SavedContent.excerpt(pageDescription),
            durationSeconds: duration
        )
        draft.imageURLString = imageURL?.absoluteString
        draft.postedAt = postedAt
        draft.previewFetched = previewFetched
        draft.filingSource = "automatic"

        do {
            didSave = true
            let isFirst = Store.isEmpty(context)
            let bork = try Store.save(draft, in: context)
            Usage.shared.record(.bookmarkAdded(platform: bork.platform, via: via, isFirst: isFirst,
                                               duplicate: existing != nil))
            saved = bork
            createdHere = existing == nil
            let state = FilingHost.adding(
                bork, createdHere: existing == nil, input: input(for: url), ranking: ranking,
                memory: memory, ai: aiAnswer, bookmarks: allBookmarks,
                customTopics: customTopics, customSubtopics: customSubtopics, context: context)
            state.wheel.onMore = { openPicker() }
            filing = state
            Haptics.tap()
            withAnimation(.easeOut(duration: 0.22)) { step = .details }
            Task { await enrich(url, bork: bork) }
        } catch {
            didSave = false
            let line = PlainError.message(error, doing: "save")
            self.error = line.isEmpty ? nil : line
        }
    }

    private func input(for url: URL) -> FilingInput {
        FilingInput(url: url, title: title, text: nil, description: pageDescription,
                    author: author, ocrText: onScreenText)
    }

    private func rank(_ url: URL) -> FilingRanking {
        var ranking = FilingSuggest.rank(input(for: url), memory: memory, ai: aiAnswer, pinned: pin,
                                         taxonomyOrder: order)
        #if DEBUG
        // `-filingNoGuess`: the screen opens with no guess, and nothing that
        // arrives later makes one.
        if ScreenshotDefaults.filingNoGuess { ranking.preselect = nil }
        #endif
        return ranking
    }

    // MARK: Reading the page

    /// A typed link has paused: read its page and offer "Bork it". Never
    /// saves — a half-typed link must not become a bork.
    private func peek() async {
        guard let url = parsedURL else { return }
        resetPreview()
        typedReady = true
        let fetched = await LinkPreview.fetch(for: url, within: .seconds(3))
        guard !Task.isCancelled, step == .paste, saved == nil, parsedURL == url else { return }
        apply(fetched, for: url)
    }

    private func resetPreview() {
        title = ""
        author = nil
        imageURL = nil
        duration = nil
        postedAt = nil
        pageDescription = nil
        titleWasFetched = false
        previewFetched = false
        previewTimedOut = false
    }

    /// What the page said, into the sheet. A real page title, or the one
    /// made from the link — never a routing word dressed up as a description
    /// — and never over a title you are editing.
    private func apply(_ fetched: LinkPreview.Result?, for url: URL) {
        previewTimedOut = fetched == nil
        previewFetched = fetched != nil
        if let preview = fetched {
            if let image = preview.imageURL { imageURL = image }
            if let seconds = preview.durationSeconds { duration = seconds }
            if let posted = preview.publishedAt { postedAt = posted }
            if let description = preview.description { pageDescription = description }
            if let name = preview.author { author = name }
            if let fetchedTitle = preview.title {
                title = fetchedTitle
                titleWasFetched = true
            }
        }
        if title.isEmpty { title = Categorizer.fallbackTitle(for: url) }
        if author == nil { author = Categorizer.fallbackAuthor(for: url) }
    }

    /// After tap 1, behind a screen that is already useful: the page (oEmbed
    /// for YouTube, TikTok and X, Open Graph for the web, never more than
    /// three seconds), then on-screen text and the model side by side. While
    /// the screen is up each goes to the state; the page's findings are
    /// written through the bork itself, so they land even if it has closed.
    private func enrich(_ url: URL, bork: Bookmark) async {
        if !previewFetched {
            let fetched = await LinkPreview.fetch(for: url, within: .seconds(3))
            Self.writePreview(fetched, url: url, to: bork)
            apply(fetched, for: url)
            if let filing, !filing.isClosed {
                if titleWasFetched { filing.setFetchedTitle(title) }
                filing.applyLate(
                    ranking: rank(url),
                    tags: Categorizer.postHashtags(title: title, description: pageDescription),
                    byTopic: Categorizer.tagsByTopic(url: url, title: title, description: pageDescription,
                                                     author: author),
                    input: input(for: url))
            }
        }
        readOnScreenText(bork)
        await askModel(url, bork: bork)
    }

    /// The page's findings, through `Store.save`'s merge rules: a fetched
    /// title replaces only the one made from the link, a real creator only a
    /// placeholder, and the filing is untouched (the draft carries no topic).
    private static func writePreview(_ fetched: LinkPreview.Result?, url: URL, to bork: Bookmark) {
        guard let fetched, bork.deletedAt == nil, let context = bork.modelContext else { return }
        var draft = BookmarkDraft(
            url: url, title: fetched.title ?? "", author: fetched.author,
            platform: bork.platform, kind: nil, categoryID: nil, subcategory: nil,
            text: SavedContent.excerpt(fetched.description),
            durationSeconds: fetched.durationSeconds
        )
        draft.imageURLString = fetched.imageURL?.absoluteString
        draft.postedAt = fetched.publishedAt
        draft.previewFetched = true
        _ = try? Store.save(draft, in: context)
    }

    /// The words on the cover, read quickly, as one more (weak) hint.
    private func readOnScreenText(_ bork: Bookmark) {
        guard let image = (PostContent.isAvatar(imageURL) ? nil : imageURL) ?? bork.imageURL else { return }
        let id = bork.id
        Task { @MainActor in
            guard let text = await ThumbnailText.read(id, imageURL: image, accurate: false) else { return }
            onScreenText = text
            guard let url = parsedURL, let filing, !filing.isClosed else { return }
            filing.applyLate(ranking: rank(url), input: input(for: url))
        }
    }

    /// The model, once for every save, however sure the ranking already is,
    /// and never waited on. Silent on every failure: signed out, offline,
    /// quota spent. While the screen is up its answer goes to the state (an
    /// untouched wheel re-deals to it; after any change it is the "AI
    /// suggests" chip). Once the screen has gone it becomes the stored guess
    /// if the bork's filing is still the app's and nothing has touched it
    /// since asking.
    private func askModel(_ url: URL, bork: Bookmark) async {
        guard filing != nil, bork.deletedAt == nil else { return }
        let request = SmartCategorizer.Context(url: url, title: title, author: author, description: pageDescription)
        let stamp = bork.updatedAt
        guard let answer = await modelAnswer(request) else { return }
        aiAnswer = answer
        let ranking = rank(url)
        if let filing, !filing.isClosed {
            filing.applyLate(ranking: ranking, ai: answer, tags: answer.tags, input: input(for: url))
        } else {
            Self.keepGuess(ranking, on: bork, unchangedSince: stamp)
        }
    }

    private func modelAnswer(_ request: SmartCategorizer.Context) async -> Categorizer.Suggestion? {
        #if DEBUG
        // `-filingLateAI health:Sleep:3`: a made-up answer, that late.
        if let late = ScreenshotDefaults.filingLateAI {
            try? await Task.sleep(for: .seconds(late.seconds))
            return Categorizer.Suggestion(categoryID: late.topicID, subcategory: late.subtopic, tags: [],
                                          score: Categorizer.Suggestion.confidentScore + 6)
        }
        #endif
        guard let account, let session = await account.currentSession() else { return nil }
        return await SmartCategorizer.suggest(request, session: session)
    }

    /// The ranking's guess becomes the bork's stored filing — only while that
    /// filing is still the app's to change, and, given a `stamp`, only if
    /// nothing has touched the bork since.
    private static func keepGuess(_ ranking: FilingRanking, on bork: Bookmark, unchangedSince stamp: Date? = nil) {
        guard bork.deletedAt == nil, EnrichmentPolicy.mayFile(source: bork.filingSource),
              ranking.preselect != nil, let best = ranking.candidates.first else { return }
        if let stamp, bork.updatedAt != stamp { return }
        guard best.categoryID != bork.categoryID || best.subcategory != bork.subcategory else { return }
        bork.categoryID = best.categoryID
        bork.subcategory = best.subcategory
        bork.touch()
        try? bork.modelContext?.save()
    }

    // MARK: Closing

    /// Done: what is shown is the person's filing. The toast always offers
    /// Undo.
    private func finish() {
        guard let filing, !filing.isClosed else { return dismiss() }
        let line = filing.done()
        countFiling(filing)
        dismiss()
        onSaved(line, undo(filing))
        ReviewPrompter.reached(.borkSaved, requestReview)
    }

    /// Swiped away after tap 1: what is shown stays (an untouched guess
    /// stays the app's), with Undo.
    private func closeIfSwiped() {
        guard let filing, !filing.isClosed else { return }
        let line = filing.dismissed()
        countFiling(filing)
        onSaved(line, undo(filing))
    }

    private func countFiling(_ filing: FilingState) {
        if let event = filing.filedEvent(in: .add) { Usage.shared.record(event) }
    }

    /// The toast's Undo: everything the screen changed goes back; a save made
    /// here leaves the library ("Save removed").
    private func undo(_ filing: FilingState) -> () -> Void {
        let created = createdHere
        let report = onSaved
        let platform = saved?.platform ?? .web
        return {
            filing.undo()
            if created { Usage.shared.record(.bookmarkRemoved(platform: platform)) }
            if created { report("Save removed", nil) }
        }
    }

    /// The one way back from tap 1, and it can itself be undone.
    private func removeSave() {
        guard let bork = saved, createdHere, let filing, !filing.isClosed else { return }
        filing.stop()
        bork.deletedAt = .now
        bork.touch()
        try? context.save()
        Usage.shared.record(.bookmarkRemoved(platform: bork.platform))
        let store = context
        dismiss()
        onSaved("Save removed", {
            bork.deletedAt = nil
            bork.touch()
            try? store.save()
        })
    }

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
        showingNewJourney = true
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
