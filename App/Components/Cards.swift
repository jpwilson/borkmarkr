import SwiftUI

// MARK: - Covers

/// The cover a save wears when it has no picture of its own: its topic's clay
/// art on the clay ground (design/SYSTEM.md: "never an empty box, never a
/// gradient").
///
/// Looks for the art in order: the bundled `topic{Id}` scene (built-ins), the
/// App Group thumbnail the app keeps for every topic including custom ones
/// (`QuickFileArt`), then `remote` (a custom topic's server scene). With no
/// topic, or nothing found, it is the compass on the clay ground.
///
/// Reports no intrinsic size: give it a frame (or an aspect ratio) and it
/// fills it. Decorative — hidden from VoiceOver.
struct ClayCover: View {
    let topicID: String?
    var remote: URL? = nil

    init(topicID: String?, remote: URL? = nil) {
        self.topicID = topicID
        self.remote = remote
    }

    var body: some View {
        Tokens.clayGround
            .overlay { art }
            .frame(maxWidth: .infinity)
            .clipped()
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var art: some View {
        if let topicID, let image = UIImage(named: TopicMotif.asset(for: topicID)) ?? QuickFileArt.image(for: topicID) {
            Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
        } else if let remote {
            RemoteImage(url: remote) { compass }
        } else {
            compass
        }
    }

    private var compass: some View {
        ClayArtImage(source: .quest(.compass))
    }
}

/// A real thumbnail when there is one, the topic's `ClayCover` underneath and
/// in its place when there isn't (or until it arrives — it cross-fades in).
///
/// The bitmap is an overlay, so it takes the cover's bounds and contributes no
/// intrinsic size: a loaded image can never enlarge the card (28 Sep zoom bug).
struct CoverImage: View {
    let url: URL?
    let topicID: String?

    init(url: URL?, topicID: String?) {
        self.url = url
        self.topicID = topicID
    }

    /// 1.3's signature. The palette can't say which topic's art to draw, so a
    /// missing picture shows the compass; move callers to `init(url:topicID:)`.
    init(url: URL?, palette: CategoryPalette) {
        self.url = url
        self.topicID = nil
    }

    var body: some View {
        ClayCover(topicID: topicID)
            .overlay {
                // Screenshot captures only (DEBUG): the clay, never the picture.
                if let url, !ScreenshotDefaults.neutralCovers { RemoteImage(url: url) }
            }
            .frame(maxWidth: .infinity)
            .clipped()
    }
}

// MARK: - Badges

/// Brand mark, not a two-letter tile. Letters read as a placeholder; these
/// are the shapes people actually recognise: X, IG camera, Shorts portrait
/// play, TikTok note, a globe (or the site favicon) for the open web.
struct PlatformBadge: View {
    let platform: Platform
    var size: CGFloat = 22
    var pageURL: URL? = nil

    var body: some View {
        let radius = size * (platform == .shorts ? 0.34 : 0.30)
        ZStack {
            fill
            mark
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .accessibilityLabel(platform.name)
    }

    @ViewBuilder
    private var fill: some View {
        if platform == .web, pageURL != nil {
            Color(hex: "2A3038")
        } else {
            LinearGradient(
                colors: platform.badgeColors.count > 1
                    ? platform.badgeColors
                    : [platform.badgeColors[0], platform.badgeColors[0]],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    @ViewBuilder
    private var mark: some View {
        if platform == .web {
            webMark
        } else {
            PlatformMarks.Mark(
                platform: platform,
                canvas: size,
                optical: PlatformMarks.Size.optical(for: size)
            )
        }
    }

    @ViewBuilder
    private var webMark: some View {
        if let host = pageURL?.host, let icon = Self.faviconURL(for: host) {
            RemoteImage(url: icon, contentMode: .fit, inset: size * 0.16) { webFallback }
        } else {
            webFallback
        }
    }

    private var webFallback: some View {
        ZStack {
            Image(systemName: "globe.americas.fill")
                .font(.system(size: size * 0.56, weight: .medium))
                .foregroundStyle(Color(hex: "9BE7C4"))
            if let host = pageURL?.host,
               let initial = host.replacingOccurrences(of: "www.", with: "").first
            {
                Text(String(initial).uppercased())
                    .font(.system(size: size * 0.28, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
    }

    private static func faviconURL(for host: String) -> URL? {
        let cleaned = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return URL(string: "https://www.google.com/s2/favicons?domain=\(cleaned)&sz=128")
    }
}

/// Small pill.
struct Pill: View {
    let text: String
    var fg: Color = Tokens.inkSecondary
    var bg: Color = Tokens.mutedControl
    var symbol: String?

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 9, weight: .bold))
            }
            Text(text)
                .font(Typo.ui(11.5, .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(bg, in: Capsule())
    }
}

/// A dot marking that an item carries a note.
struct NoteDot: View {
    var body: some View {
        Circle()
            .fill(Tokens.noteIconBG)
            .frame(width: 7, height: 7)
            .overlay(Circle().stroke(Tokens.noteBorder, lineWidth: 1))
            .accessibilityLabel("Has a note")
    }
}

/// The save card (grid): one shape for every kind of save (SYSTEM.md, Main.dc).
///
/// White, hairline, radius 18, no shadow. A 4:3 cover flush to the top, which
/// shows the post first (`PostContent.Face`):
/// - **picture / video**: the post's picture (a ▶ and the running time when
///   it plays), the platform mark top-left;
/// - **words**: a post with no picture is half its topic's clay art (with
///   the platform mark, as a bare card) and half what it says, on the
///   topic's tint: who wrote it, then the words, faded where they run out
///   (the owner, 17 Dec 2026: "keep half the wall of text and in the other
///   half we put the clay drawing"). When its title would only be the
///   byline ("Name on X", which the author row says), there is no title
///   line and the words take its room too (`bylineCover`);
/// - **bare**: neither, so the topic's clay art, with where it is from.
///
/// Under it: the title, 15/20 semibold, always two lines' worth of space;
/// one line that is the post's own opening (picture and video cards, when it
/// says more than the title) or when it was posted or saved; then the filing
/// line with the topic's medallion.
///
/// Every card in a row is the same height at a given width and text size, so
/// the Library's grid lines up. VoiceOver reads it as one element.
struct BookmarkCard: View {
    let bookmark: Bookmark

    var body: some View {
        let face = bookmark.face
        // A words card whose title is only "Name on X" says it twice (the
        // author row is right above): the title line goes and its room goes
        // to the words.
        let byline = face == .words && bookmark.wordsCardTitleIsByline
        VStack(alignment: .leading, spacing: 0) {
            if byline {
                bylineCover
            } else {
                cover(face)
            }
            VStack(alignment: .leading, spacing: 3) {
                if !byline {
                    title(face == .words ? bookmark.wordsCardTitle : bookmark.displayTitle)
                }
                Text(secondLine(face))
                    .textRole(.meta)
                    .lineLimit(1, reservesSpace: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                BookmarkFiling(bookmark: bookmark)
            }
            .padding(.top, byline ? 0 : 9)
            .padding(.horizontal, 12)
            .padding(.bottom, 11)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .waitingForAnAccount(bookmark.isWaiting)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(BookmarkCard.spoken(bookmark))
    }

    /// The post's opening under a picture; otherwise when it went up.
    private func secondLine(_ face: PostContent.Face) -> String {
        if face == .picture || face == .video, let lead = bookmark.postLead { return lead }
        return RelativeDate.postedOrSaved(saved: bookmark.savedAt, posted: bookmark.postedDate)
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .textRole(.cardTitle, color: Tokens.ink)
            .lineLimit(2, reservesSpace: true)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A words card with no title of its own: the clay art the size it is
    /// on every words card (half the 4:3 cover), and the words taking the
    /// rest of the cover and the title line's room (an invisible title
    /// holds it, so the card is exactly as tall as its neighbours at any
    /// text size).
    private var bylineCover: some View {
        VStack(spacing: 0) {
            Color.clear
                .aspectRatio(4 / 3, contentMode: .fit)
                .frame(maxWidth: .infinity)
            title(bookmark.wordsCardTitle)
                .hidden()
                .padding(.top, 9)
                .padding(.bottom, 3)
        }
        .overlay {
            GeometryReader { space in
                let clay = space.size.width * 3 / 8
                VStack(spacing: 0) {
                    ClayCover(topicID: bookmark.category?.id)
                        .frame(height: clay)
                    if let words = bookmark.postWords {
                        WordsFace(bookmark: bookmark, words: words, showsBadge: false)
                            .frame(height: max(0, space.size.height - clay))
                    }
                }
            }
        }
        .overlay(alignment: .topLeading) {
            PlatformBadge(platform: bookmark.platform, size: 22, pageURL: bookmark.url)
                .padding(8)
        }
        .clipped()
    }

    private func cover(_ face: PostContent.Face) -> some View {
        Color.clear
            .aspectRatio(4 / 3, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay { PostCover(bookmark: bookmark, face: face) }
            .overlay(alignment: .topLeading) {
                PlatformBadge(platform: bookmark.platform, size: 22, pageURL: bookmark.url)
                    .padding(8)
            }
            .overlay(alignment: .bottomTrailing) {
                if face != .words, let duration = bookmark.durationLabel {
                    DurationChip(text: duration).padding(8)
                }
            }
            .clipped()
    }

    /// One sentence for VoiceOver: title, the post's opening, where it's
    /// filed, where it's from.
    static func spoken(_ bookmark: Bookmark) -> String {
        var parts = [bookmark.face == .words ? bookmark.wordsCardTitle : bookmark.displayTitle]
        if let lead = PostContent.lead(bookmark.postWords), !PostContent.sameOpening(parts[0], lead) {
            parts.append(lead)
        }
        parts.append(bookmark.isWaiting ? "Waiting for an account" : bookmark.filingPath)
        parts.append(bookmark.platform.name)
        if let duration = bookmark.durationLabel { parts.append("video, \(duration)") }
        if bookmark.hasNote { parts.append("has a note") }
        return parts.joined(separator: ", ")
    }

    /// Kept for the Library's masonry until it moves to a grid: every card is
    /// now the same height at a given width — the 4:3 cover plus the text
    /// block (9 + 40 + 3 + 18 + 3 + 20 + 11).
    @MainActor
    static func cachedEstimate(for bookmark: Bookmark, columnWidth: CGFloat) -> CGFloat {
        estimatedHeight(for: bookmark, columnWidth: columnWidth)
    }

    static func estimatedHeight(for bookmark: Bookmark, columnWidth: CGFloat) -> CGFloat {
        columnWidth * 0.75 + 104
    }
}

/// What fills a card's cover, by its face. A picture that never loads falls
/// back to the words, then to the clay. Words alone share the cover with
/// the clay: the art on top, the words under it.
struct PostCover: View {
    let bookmark: Bookmark
    let face: PostContent.Face

    var body: some View {
        switch face {
        case .picture, .video:
            fallback
                .overlay {
                    // Screenshot captures only (DEBUG): never the picture.
                    if let url = bookmark.imageURL, !ScreenshotDefaults.neutralCovers { RemoteImage(url: url) }
                }
                .overlay {
                    if face == .video { PlayDisc() }
                }
                .frame(maxWidth: .infinity)
                .clipped()
        case .words:
            if let words = bookmark.postWords {
                GeometryReader { cover in
                    VStack(spacing: 0) {
                        ClayCover(topicID: bookmark.category?.id)
                            .frame(height: cover.size.height / 2)
                        WordsFace(bookmark: bookmark, words: words, showsBadge: false)
                            .frame(height: cover.size.height / 2)
                    }
                }
            } else {
                ClayCover(topicID: bookmark.category?.id)
            }
        case .bare:
            ClayCover(topicID: bookmark.category?.id)
                .overlay(alignment: .bottomLeading) {
                    if let url = bookmark.url {
                        Text(bookmark.platform.untitledLabel(for: url))
                            .font(Typo.ui(11.5, .semibold))
                            .foregroundStyle(Tokens.ink)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Tokens.surface, in: Capsule())
                            .padding(8)
                    }
                }
        }
    }

    @ViewBuilder
    private var fallback: some View {
        if let words = bookmark.postWords {
            WordsFace(bookmark: bookmark, words: words)
        } else {
            ClayCover(topicID: bookmark.category?.id)
        }
    }
}

/// A post with no picture, shown by what it says: on its topic's tint, the
/// platform mark (unless the card draws it elsewhere), the author (their
/// picture when known, else a monogram), then the words, faded at the
/// bottom where they run out.
struct WordsFace: View {
    let bookmark: Bookmark
    let words: String
    var showsBadge = true

    var body: some View {
        let palette = bookmark.category?.palette ?? NeutralPalette.value
        VStack(alignment: .leading, spacing: showsBadge ? 7 : 5) {
            PostAuthorRow(bookmark: bookmark, palette: palette, badge: 18, avatar: 20, showsBadge: showsBadge)
            // A card is small: an empty line between paragraphs would spend
            // a line of it on nothing, so paragraphs only start a new line.
            // The words run on past the space and fade there (no "…"), so
            // half a cover still shows two lines and the start of a third.
            // An overlay, so the words' full height never sizes the face.
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topLeading) {
                    Text(words.replacingOccurrences(of: #"\n\s*\n+"#, with: "\n", options: .regularExpression))
                        .font(Typo.ui(13.5, .medium))
                        .foregroundStyle(Tokens.ink)
                        .lineSpacing(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .clipped()
                .mask {
                    LinearGradient(stops: [.init(color: .black, location: 0.72),
                                           .init(color: .black.opacity(0), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, showsBadge ? 10 : 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.tint)
        .clipped()
        .accessibilityHidden(true)
    }
}

/// The platform mark, the author's picture or monogram, the name and the
/// @handle, in one line.
struct PostAuthorRow: View {
    let bookmark: Bookmark
    let palette: CategoryPalette
    var badge: CGFloat = 18
    var avatar: CGFloat = 20
    var nameSize: CGFloat = 12.5
    var showsBadge = true

    var body: some View {
        let author = bookmark.postAuthor
        HStack(spacing: 6) {
            if showsBadge {
                PlatformBadge(platform: bookmark.platform, size: badge, pageURL: bookmark.url)
            }
            PostAvatar(url: bookmark.avatarURL, letter: author.monogram, palette: palette, size: avatar)
            Text(author.name ?? bookmark.platform.name)
                .font(Typo.ui(nameSize, .semibold))
                .foregroundStyle(Tokens.ink)
                .lineLimit(1)
                .layoutPriority(1)
            if let handle = author.handle, handle.dropFirst().lowercased() != author.name?.lowercased() {
                Text(handle)
                    .font(Typo.ui(nameSize - 0.5, .medium))
                    .foregroundStyle(Tokens.inkSecondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The author's picture in a circle, or their initial on white in the
/// topic's deep colour until (or unless) it loads.
struct PostAvatar: View {
    let url: URL?
    let letter: String?
    let palette: CategoryPalette
    var size: CGFloat = 20

    var body: some View {
        Circle()
            .fill(Tokens.surface)
            .overlay {
                Text(letter ?? "•")
                    .font(Typo.ui(size * 0.5, .bold))
                    .foregroundStyle(palette.deep)
            }
            .overlay {
                if let url, !ScreenshotDefaults.neutralCovers { RemoteImage(url: url) }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay(Circle().stroke(Tokens.hairline, lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// ▶ in a white disc, centred on a cover that plays.
struct PlayDisc: View {
    var size: CGFloat = 34

    var body: some View {
        Circle()
            .fill(.white.opacity(0.92))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: "play.fill")
                    .font(.system(size: size * 0.38, weight: .bold))
                    .foregroundStyle(Tokens.ink)
                    .offset(x: size * 0.04)
            }
            .shadow(color: .black.opacity(0.18), radius: 4, y: 1)
            .accessibilityHidden(true)
    }
}

/// A topic's clay art in a small circle: what marks a topic on a card.
struct TopicMedallion: View {
    let topicID: String?
    var size: CGFloat = 20

    var body: some View {
        ClayCover(topicID: topicID)
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay(Circle().stroke(Tokens.hairline, lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// The running time on a cover: 20 pt, radius 6, ink at 72 %, white 11.5/600
/// tabular figures.
struct DurationChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.custom("Instrument Sans", size: 11.5, relativeTo: .caption2).weight(.semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .frame(minHeight: 20)
            .background(Tokens.ink.opacity(0.72), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .accessibilityLabel("Video, \(text)")
    }
}

/// The save row (list / compact density, Topic and Source pages, search): the
/// card's content in one row — a 56 pt thumb at radius 10, the title, one
/// line of the post's own words when they say more than the title, the
/// filing line and a meta line. White, hairline, radius 18, no shadow.
///
/// The thumb is the post's picture; for a save without one (words or not),
/// the topic's clay art, the author staying on the meta line.
struct BookmarkRow: View {
    let bookmark: Bookmark
    var showPlatformBadge: Bool = true

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            thumb
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: Tokens.thumbRadius, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(bookmark.displayTitle)
                    .textRole(.cardTitle, color: Tokens.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let lead = bookmark.postLead {
                    Text(lead)
                        .textRole(.meta)
                        .lineLimit(1)
                }
                BookmarkFiling(bookmark: bookmark)
                HStack(spacing: 5) {
                    if showPlatformBadge {
                        PlatformBadge(platform: bookmark.platform, size: 16, pageURL: bookmark.url)
                    }
                    Text(metaLine)
                        .textRole(.meta)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .waitingForAnAccount(bookmark.isWaiting)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(BookmarkCard.spoken(bookmark))
    }

    @ViewBuilder
    private var thumb: some View {
        switch bookmark.face {
        case .picture, .video:
            CoverImage(url: bookmark.imageURL, topicID: bookmark.category?.id)
        case .words, .bare:
            ClayCover(topicID: bookmark.category?.id)
        }
    }

    private var metaLine: String {
        let when = RelativeDate.cardLine(saved: bookmark.savedAt, posted: bookmark.postedDate)
        guard let author = bookmark.displayAuthor else { return when }
        return "\(author) · \(when)"
    }
}

/// Relative dates: Today / Yesterday / `Nd` under a week / `MMM D` beyond.
///
/// Uses calendar day differences rather than the prototype's trick of anchoring
/// both dates to noon and rounding the millisecond gap — that approach drifts
/// across DST boundaries and in timezones with non-hour offsets.
enum RelativeDate {
    static func label(for date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: date),
            to: calendar.startOfDay(for: now)
        ).day ?? 0

        switch days {
        case ..<1: return "Today"
        case 1: return "Yesterday"
        case 2..<7: return "\(days)d"
        default:
            return date.formatted(.dateTime.month(.abbreviated).day())
        }
    }

    static func full(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    static func calendar(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day())
    }

    /// Liked/saved date, plus posted date when the page published one.
    static func cardLine(saved: Date, posted: Date?, now: Date = .now, calendar: Calendar = .current) -> String {
        let liked = label(for: saved, now: now, calendar: calendar)
        guard let posted, !calendar.isDate(posted, inSameDayAs: saved) else { return liked }
        return "\(liked) · posted \(Self.calendar(posted))"
    }

    /// "Posted Dec 16" when the post's date is known, else "Saved today" /
    /// "Saved yesterday" / "Saved 3d ago" / "Saved Dec 3".
    static func postedOrSaved(saved: Date, posted: Date?, now: Date = .now, calendar: Calendar = .current) -> String {
        if let posted { return "Posted \(Self.calendar(posted))" }
        switch label(for: saved, now: now, calendar: calendar) {
        case "Today": return "Saved today"
        case "Yesterday": return "Saved yesterday"
        case let short where short.hasSuffix("d") && short.dropLast().allSatisfy(\.isNumber): return "Saved \(short) ago"
        case let day: return "Saved \(day)"
        }
    }
}

/// The mark on a bork that is saved but not yet counted — it arrived over the
/// signed-out limit and is waiting for an account or for room. See `SaveLimit`.
///
/// Small and factual. "Waiting" rather than "Locked" or "Blocked", because
/// nothing was refused: the bork is right there, on the phone, and the only
/// thing it is short of is a slot.
struct WaitingPill: View {
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "clock").font(.system(size: 8, weight: .black))
            Text("Waiting").font(Typo.ui(10, .heavy))
        }
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(Tokens.inkSecondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Tokens.mutedControl, in: Capsule())
        .accessibilityLabel("Waiting — sign up to keep this bookmark")
    }
}

/// Select mode's mark on a card: a hollow ring until tapped, a filled tick
/// after. Top-right, where every platform puts it, and on top of everything
/// else on the card — in select mode the only question is "this one?".
struct SelectionMark: View {
    let selected: Bool
    @Environment(\.accent) private var accent

    var body: some View {
        ZStack {
            Circle()
                .fill(selected ? accent.base : Tokens.surface.opacity(0.92))
            Circle()
                .stroke(selected ? accent.base : Tokens.inkFaint, lineWidth: 1.5)
            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .black))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 24, height: 24)
        .shadow(color: .black.opacity(selected ? 0.18 : 0.10), radius: 4, y: 2)
        .animation(Motion.snap, value: selected)
        .accessibilityHidden(true)
    }
}

private struct Selectable: ViewModifier {
    let active: Bool
    let selected: Bool
    let radius: CGFloat
    @Environment(\.accent) private var accent

    func body(content: Content) -> some View {
        content
            .overlay {
                if active && selected {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .stroke(accent.base, lineWidth: 2)
                }
            }
            .overlay(alignment: .topTrailing) {
                if active {
                    SelectionMark(selected: selected).padding(8)
                }
            }
            .accessibilityAddTraits(active && selected ? .isSelected : [])
            .accessibilityHint(active ? (selected ? "Tap to leave it out" : "Tap to include it in the link") : "")
    }
}

extension View {
    /// Select mode for a card or row: a ring in the corner, a tick and an
    /// outline once picked. Off (`active == false`) it draws nothing, so the
    /// feed is the same view in both modes and never re-lays out to switch.
    func selectable(_ active: Bool, selected: Bool, radius: CGFloat = Tokens.cardRadius) -> some View {
        modifier(Selectable(active: active, selected: selected, radius: radius))
    }

    /// Greys a bork that is waiting on an account.
    ///
    /// Colour is what the Library uses to mean "filed under something", so a
    /// waiting bork having none is the difference a glance can read. Desaturate
    /// rather than fade to near-nothing: the card still has to be legible and
    /// still has to be tappable, because deleting one of *these* is one of the
    /// ways a person makes room.
    @ViewBuilder
    func waitingForAnAccount(_ waiting: Bool) -> some View {
        if waiting {
            self.saturation(0).opacity(0.72)
        } else {
            self
        }
    }
}

/// The filing line on every card and row: the topic's clay art as a 20 pt
/// medallion (an 8 pt neutral dot when unfiled) and "Topic › Subtopic" in
/// meta (13/18 secondary), one line. A waiting bork shows the Waiting pill
/// instead; a bork with a note gets the note dot at the end.
struct BookmarkFiling: View {
    let bookmark: Bookmark

    var body: some View {
        HStack(spacing: 6) {
            if bookmark.isWaiting {
                WaitingPill()
            } else {
                if let topic = bookmark.category {
                    TopicMedallion(topicID: topic.id)
                } else {
                    TopicDot(palette: NeutralPalette.value).frame(width: 20, height: 20)
                }
                Text(bookmark.filingPath)
                    .textRole(.meta)
                    .lineLimit(1)
            }
            if bookmark.hasNote { NoteDot() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
