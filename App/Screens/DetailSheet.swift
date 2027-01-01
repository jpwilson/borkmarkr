import SwiftUI
import SwiftData

/// Near-fullscreen item sheet. Text posts render as the post; media and
/// articles get a cover.
///
/// It **shows** the save: title, topic › subtopic, side quests, tags and
/// note. It does not edit them itself. The Edit button in the header, and a
/// tap on the title, the topic, a side quest, a tag or the note, open "Edit
/// save" (`EditSaveSheet`, the filing screen) for this save, so a save is
/// changed in one place, a tap never deletes a tag, and Done offers Undo.
/// What the edit wrote shows here as soon as it is written.
struct DetailSheet: View {
    @Bindable var bookmark: Bookmark
    /// Which screen it was opened from, for `Usage`.
    let from: UsageEvent.OpenedFrom

    @Environment(\.accent) private var accent
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var confirmingDelete = false
    /// "Edit save" for this bork.
    @State private var editing = false
    /// The edit's toast ("Filed to …", Undo), shown here: a toast at the
    /// root would be under this sheet.
    @State private var toast: String?
    @State private var toastAction: ToastAction?
    @State private var toastToken = UUID()
    @StateObject private var previews = PreviewFetcher()
    @State private var refreshingPreview = false
    @State private var showingSingleShare = false
    /// Another bork opened from "More from …", stacked over this one.
    @State private var nested: Bookmark?

    @Query(
        filter: #Predicate<Mission> { $0.deletedAt == nil && !$0.isArchived },
        sort: \Mission.createdAt, order: .reverse
    )
    private var allJourneys: [Mission]

    // Waiting borks are saved and visible in the Library, but held out of
    // every count, tile and result until admitted. See `SaveLimit`.
    @Query(filter: #Predicate<Bookmark> { $0.deletedAt == nil && $0.waitingSince == nil })
    private var allBookmarks: [Bookmark]

    private var palette: CategoryPalette {
        bookmark.category?.palette ?? NeutralPalette.value
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, Tokens.gutter)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    hero
                    VStack(alignment: .leading, spacing: 12) {
                        titleBlock
                        postBlock
                        breadcrumb
                    }
                    journeyRow
                    tagsBlock
                    noteBlock
                    moreFromCreator
                    VStack(alignment: .leading, spacing: 4) {
                        savedLine
                        Button {
                            Task {
                                refreshingPreview = true
                                bookmark.enrichmentVersion = nil; bookmark.enrichmentAttempts = 0; bookmark.previewFetchedAt = nil
                                await previews.fetchMissing(for: [bookmark], in: context)
                                refreshingPreview = false
                            }
                        } label: {
                            Label(refreshingPreview ? "Refreshing the preview…" : "Refresh the preview",
                                  systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.clayQuiet)
                        .disabled(refreshingPreview)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Tokens.gutter)
                .padding(.top, 10)
                .padding(.bottom, 20)
            }
            // The edit's toast gets its own band above the footer, so the
            // page (the note card included) ends above it instead of lying
            // under it while it shows.
            if let toast {
                ToastView(text: toast, action: toastAction) {
                    withAnimation(.easeOut(duration: 0.2)) { self.toast = nil }
                }
                .padding(.horizontal, Tokens.gutter)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .background(Tokens.paper)
                .overlay(alignment: .top) { Tokens.hairline.frame(height: 1) }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            footerBar
        }
        .recordsOnce(.bookmarkOpened(platform: bookmark.platform, from: from))
        .background(Tokens.paper)
        .presentationDetents([.large])
        .claySheet()
        .sheet(item: $nested) { other in
            DetailSheet(bookmark: other, from: .creator).environment(\.accent, accent)
        }
        .sheet(isPresented: $showingSingleShare) {
            SingleShareSheet(bookmark:bookmark).environment(\.accent,accent)
        }
        .confirmationDialog("Delete this bookmark?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive, action: softDelete)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It's removed from bookmarker. The original post isn't touched.")
        }
        .sheet(isPresented: $editing) {
            EditSaveSheet(bookmark: bookmark) { message, undo in
                showToast(message, action: undo.map { ToastAction(title: "Undo", perform: $0) })
            }
            .environment(\.accent, accent)
        }
    }

    /// "Saved from <Platform>", then Edit beside the close button.
    private var header: some View {
        ClaySheetHeader(title: "Saved from \(bookmark.platform.name)") { dismiss() }
            .overlay(alignment: .bottomTrailing) {
                Button("Edit", action: edit)
                    .buttonStyle(.clayQuiet)
                    .accessibilityHint("Change the topic, tags, title or note")
                    .frame(height: 36)
                    // Clear of the close button's 44 pt target.
                    .padding(.trailing, Tokens.minTapTarget - 2)
            }
    }

    private func edit() {
        editing = true
    }

    /// The post's picture, larger, when it has one; the topic's clay art
    /// when it has neither a picture nor words. A post with only words gets
    /// the clay art as a compact cover (`wordsCoverHeight`), its words, the
    /// post itself, shown under the title (`postBlock`).
    /// A words post's clay cover: compact (the owner wants covers compact),
    /// where a picture gets 220.
    static let wordsCoverHeight: CGFloat = 140

    @ViewBuilder
    private var hero: some View {
        let face = bookmark.face
        if face == .words {
            ClayCover(topicID: bookmark.categoryID)
                .frame(height: Self.wordsCoverHeight)
                .overlay(alignment: .topLeading) {
                    PlatformBadge(platform: bookmark.platform, size: 26)
                        .padding(12)
                }
                .clipShape(RoundedRectangle(cornerRadius: Tokens.cardRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Tokens.cardRadius, style: .continuous)
                        .strokeBorder(Tokens.hairline, lineWidth: 1)
                )
        } else {
            // The card's cover, larger: picture over the topic's clay art,
            // the platform mark top-left, the duration bottom-right.
            CoverImage(url: bookmark.imageURL, topicID: bookmark.categoryID)
                .frame(height: 220)
                .overlay {
                    if face == .video { PlayDisc(size: 44) }
                }
                .overlay(alignment: .topLeading) {
                    PlatformBadge(platform: bookmark.platform, size: 26)
                        .padding(12)
                }
                .overlay(alignment: .bottomTrailing) {
                    if let duration = bookmark.durationLabel {
                        DurationChip(text: duration).padding(12)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Tokens.cardRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Tokens.cardRadius, style: .continuous)
                        .strokeBorder(Tokens.hairline, lineWidth: 1)
                )
        }
    }

    @ViewBuilder
    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 5) {
            // Tap the title to fix it, in "Edit save". A fetched title is
            // usually right but not always, and a bork you can't correct is a
            // bork you distrust.
            Button(action: edit) {
                HStack(alignment: .top, spacing: 7) {
                    // The same title the card shows. The raw one is often
                    // `Name on Instagram: "caption"` or a title made from
                    // the URL; editing still writes the stored title.
                    Text(shownTitle)
                        .textRole(.sectionTitle, color: Tokens.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                    Image(systemName: "pencil")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Tokens.inkFaint)
                        .padding(.top, 5)
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("Detail title")
            .accessibilityHint("Opens Edit save")

            HStack(spacing: 6) {
                Text([bookmark.displayAuthor, bookmark.platform.name].compactMap { $0 }.joined(separator: " · "))
                    .textRole(.meta)
                if bookmark.openCount > 0 {
                    Text("· opened \(bookmark.openCount)×")
                        .textRole(.meta, color: accent.deep)
                }
            }
            .padding(.top, 2)
        }
    }

    /// The card's title, except that when the post's words are shown below
    /// it, a title that is only those words again gives way to "Name on X".
    private var shownTitle: String {
        bookmark.postWords == nil ? bookmark.displayTitle : bookmark.wordsCardTitle
    }

    /// What the post says, under its title: who wrote it, when, and the
    /// words with their line breaks. X's embed gives only the start of a
    /// long post, ending in "…"; then the way to the rest is offered.
    @ViewBuilder
    private var postBlock: some View {
        if let words = bookmark.postWords {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    PostAuthorRow(bookmark: bookmark, palette: palette, badge: 22, avatar: 30, nameSize: 15)
                    if let posted = bookmark.postedDate {
                        Text("Posted \(posted.formatted(.dateTime.day().month(.abbreviated).year()))")
                            .textRole(.meta)
                    }
                }
                Text(words)
                    .textRole(.body, color: Tokens.bodyOnWhite)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("Detail words")
                if PostContent.isTruncated(words) {
                    Button {
                        BorkOpener.open(bookmark, in: context, using: openURL)
                    } label: {
                        HStack(spacing: 5) {
                            Text("Read the rest on \(bookmark.platform.name)")
                            Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .semibold))
                        }
                        .font(Typo.ui(14, .semibold))
                        .foregroundStyle(accent.deep)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
        }
    }

    @ViewBuilder
    private var breadcrumb: some View {
        // The topic chip in its own clay colours; tap to refile.
        HStack(spacing: 8) {
            if let category = bookmark.category {
                TopicChip(
                    [category.name, bookmark.subcategory].compactMap { $0 }.joined(separator: " › "),
                    palette: palette, isOn: false
                ) { edit() }
                .accessibilityIdentifier("Detail topic")
                .accessibilityHint("Opens Edit save")
            } else {
                FilterChip("File under a topic", isOn: false, symbol: "folder.badge.plus", size: .topic) {
                    edit()
                }
                .accessibilityIdentifier("Detail topic")
            }
            Spacer(minLength: 0)
        }
    }

    private var onJourneys: [Mission] {
        allJourneys.filter { $0.contains(bookmark.id) }
    }

    private var journeyRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: edit) {
                HStack(spacing: 12) {
                    ClayArtImage(source: .quest(.compass))
                        .frame(width: 36, height: 36)
                        .background(Tokens.clayGround)
                        .clipShape(RoundedRectangle(cornerRadius: Tokens.thumbRadius, style: .continuous))
                    Text(onJourneys.isEmpty ? "Add to a side quest" : "On \(Copy.countedSideQuests(onJourneys.count))")
                        .textRole(.cardTitle, color: Tokens.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: onJourneys.isEmpty ? "plus" : "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accent.deep)
                }
                .padding(.leading, 12)
                .padding(.trailing, 16)
                .padding(.vertical, 8)
                .frame(minHeight: Tokens.slimRowHeight)
                .cardSurface()
            }
            .buttonStyle(PressableStyle(scale: 0.99))

            if !onJourneys.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Tokens.chipGap) {
                        ForEach(onJourneys) { journey in
                            TopicChip(journey.title, palette: journey.topic?.palette ?? NeutralPalette.value,
                                      isOn: false, size: .filter) { edit() }
                        }
                    }
                }
                .scrollClipDisabled()
            }
        }
    }

    /// The tags on this save, shown. A tap on one opens "Edit save"; it
    /// never takes the tag off (one tap used to delete it, with no Undo).
    private var tagsBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Tags")
                .textRole(.label, color: Tokens.inkSecondary)
                .padding(.leading, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Tokens.chipGap) {
                    ForEach(bookmark.tags, id: \.self) { tag in
                        TagChip(tag, isOn: true, size: .filter) { edit() }
                            .accessibilityHint("Opens Edit save")
                    }
                    FilterChip(bookmark.tags.isEmpty ? "Add tags" : "Change tags", isOn: false,
                               symbol: bookmark.tags.isEmpty ? "plus" : "pencil", size: .filter) { edit() }
                        .accessibilityHint("Opens Edit save")
                }
            }
            .scrollClipDisabled()
        }
    }

    /// The note, shown; a tap opens "Edit save", where it is typed.
    @ViewBuilder
    private var noteBlock: some View {
        if bookmark.hasNote {
            Button(action: edit) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "note.text")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Tokens.noteMeta)
                        .frame(width: 26, height: 26)
                        .background(Tokens.noteIconBG, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(bookmark.noteText ?? "")
                            .textRole(.body, color: Tokens.noteInk)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        if let date = bookmark.noteDate {
                            Text(RelativeDate.full(date))
                                .textRole(.meta, color: Tokens.noteInk.opacity(0.8))
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(16)
                .background(Tokens.noteTop, in: RoundedRectangle(cornerRadius: Tokens.cardRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Tokens.cardRadius, style: .continuous)
                        .strokeBorder(Tokens.noteBorder, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("Detail note")
            .accessibilityHint("Opens Edit save")
        } else {
            Button(action: edit) {
                HStack(spacing: 8) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Add a note")
                        .textRole(.chip, color: Tokens.inkSecondary)
                    Spacer()
                }
                .foregroundStyle(Tokens.inkSecondary)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: Tokens.slimRowHeight)
                .overlay(
                    RoundedRectangle(cornerRadius: Tokens.cardRadius, style: .continuous)
                        .strokeBorder(Tokens.dashed, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("Detail note")
            .accessibilityHint("Opens Edit save")
        }
    }

    /// Other borks from the same creator — the way people actually look for
    /// things ("that physio on TikTok"). Hidden when there are none.
    @ViewBuilder
    private var moreFromCreator: some View {
        if let creator = bookmark.displayAuthor {
            let others = Array(allBookmarks.lazy
                .filter { $0.id != bookmark.id && $0.displayAuthor == creator }
                .prefix(10))
            if !others.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader("More from \(creator)")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: Tokens.gridGap) {
                            ForEach(others) { other in
                                Button { nested = other } label: { CreatorTile(bookmark: other) }
                                    .buttonStyle(PressableStyle())
                            }
                        }
                    }
                    .scrollClipDisabled()
                }
                .padding(.top, 4)
            }
        }
    }

    private var savedLine: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Liked \(RelativeDate.full(bookmark.savedAt)) · from \(bookmark.platform.name)")
                .textRole(.meta)
            if let posted = bookmark.postedDate {
                Text("Posted \(RelativeDate.full(posted))")
                    .textRole(.meta)
            } else if bookmark.platform == .instagram || bookmark.platform == .tiktok {
                Text("Posted date isn’t published by \(bookmark.platform.name)")
                    .textRole(.meta)
            }
        }
        .padding(.top, 4)
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            Button(role: .destructive) {
                confirmingDelete = true
            } label: {
                footerIcon("trash", color: Tokens.destructive)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Delete")

            Button { showingSingleShare = true } label: {
                footerIcon("square.and.arrow.up", color: Tokens.ink)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Share this bookmark")

            Button {
                BorkOpener.open(bookmark, in: context, using: openURL)
            } label: {
                HStack(spacing: 7) {
                    Text(bookmark.platform.openLabel)
                    Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .semibold))
                }
            }
            .buttonStyle(.clayPrimary)
        }
        .padding(.horizontal, Tokens.gutter)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(Tokens.paper)
        // With the toast up, its band carries the line above it instead.
        .overlay(alignment: .top) { if toast == nil { Tokens.hairline.frame(height: 1) } }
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

    /// The edit's toast, with its own timer (as `RootView.showToast`).
    private func showToast(_ message: String, action: ToastAction?) {
        let token = UUID()
        toastToken = token
        withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
            toast = message
            toastAction = action
        }
        Task {
            try? await Task.sleep(for: .seconds(action == nil ? 2.1 : 4.5))
            guard toastToken == token else { return }
            withAnimation(.easeOut(duration: 0.2)) { toast = nil }
        }
    }

    /// Soft delete — sets a tombstone rather than removing the row, so the sync
    /// fast-follow can propagate the deletion instead of the other device
    /// helpfully re-adding it.
    private func softDelete() {
        bookmark.deletedAt = .now
        bookmark.touch()
        try? context.save()
        Usage.shared.record(.bookmarkDeleted(platform: bookmark.platform))
        dismiss()
    }
}

/// A small cover-and-title tile for "More from …".
private struct CreatorTile: View {
    let bookmark: Bookmark

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // A text post wears its topic's clay art, as on the card.
            CoverImage(url: bookmark.imageURL, topicID: bookmark.categoryID)
                .frame(width: 118, height: 148)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Tokens.hairline, lineWidth: 1)
                )
                .overlay(alignment: .topLeading) {
                    PlatformBadge(platform: bookmark.platform, size: 18, pageURL: bookmark.url).padding(7)
                }

            Text(bookmark.displayTitle)
                .font(.custom("Instrument Sans", size: 13, relativeTo: .footnote).weight(.semibold))
                .foregroundStyle(Tokens.ink)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(width: 118, alignment: .leading)
        }
    }
}
