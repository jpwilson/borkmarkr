# Engineering decisions

Where this implementation deliberately departs from `archive/design_handoff_borkmarkr/README.md`.

The handoff is authoritative on look, feel and flow. It was produced from a
prototype with 26 fixed sample items, so it doesn't model what happens at three
thousand saves, across timezones, or with a second process writing. Everything
below is a place where following the spec literally would have shipped a worse
product. Each one is also commented at the code site.

---

## Data model

| Spec | Here | Why |
|---|---|---|
| `date: 'YYYY-MM-DD'` | `savedAt: Date` | String dates sort incorrectly across timezones and can't be range-queried. |
| `dur: 'M:SS' \| ''` | `durationSeconds: Int?` | The spec encodes *"is a video"* in whether a string is empty. Duration is a quantity; `"12:48"` can't be compared or summed. Formatting belongs in the view. |
| `id: 'n' + seq` | content-derived `stableID` | A sequential counter can't dedupe and collides immediately once two devices sync. |
| — | `updatedAt`, `deletedAt` | Required by the sync fast-follow. Free now, a migration later. Deletes are tombstones: a device that was offline during a delete would otherwise re-upload the row. |
| — | `searchBlob` | Precomputed lowercase haystack. Search becomes one `contains` per item instead of six. |

## Correctness

**Platform detection.** The spec's `detectPreview` matches substrings against the
whole URL: `url.includes('x.com')` files **netflix.com**, **max.com** and
**sfx.com** as X, and `includes('threads')` catches any URL with "threads" in its
path. Detection here matches the registrable host instead, which removes the
whole bug class.

**Deduplication.** The spec has none — sharing the same reel twice creates two
items. `Bookmark.stableID` normalises the URL (drops `utm_*`, `igshid`, `si`,
`s`, `t`, `fbclid`; strips `www.`/`m.`, trailing slashes; sorts query params), so
share-sheet duplicates collide into one bookmark.

**Relative dates.** The prototype anchors both dates to noon and rounds the
millisecond gap, which drifts across DST and in non-hour-offset timezones. This
uses calendar day differences.

## Layout

**Masonry packing.** The spec mandates strict alternation — "evens→left,
odds→right" — and correctly warns that CSS `column-count` destroys recency
ordering. But alternation ignores card height. Cards here range ~96pt to ~260pt;
a run of tall media into one column and short text posts into the other leaves
the columns hundreds of points apart and the feed ends in a one-sided stack.
`MasonryVStack` places each item into whichever column is currently shorter,
still in strict recency order. Where heights are equal it degenerates to the
spec's alternation — which is what the design was reaching for.

## Performance

**Category colours** are precomputed once into an immutable table rather than
recomputed from HSL per render. A masonry feed does thousands of colour
conversions per scroll otherwise.

**Search** matches the precomputed `searchBlob` and debounces input by 180ms.
The prototype re-scans six fields per item per keystroke.

**No fake latency.** The spec fakes 950ms in the Add flow to make the categoriser
look like it's thinking. Ours is genuinely instant; a fabricated spinner costs a
second of the user's time on every save. The `reading` step remains in the state
machine because real link unfurling will need it.

## Architecture

**Share Extension writes to an inbox, not the database.** v1 opened the SwiftData
container inside the extension. Two processes on one SQLite store risks
corruption and lost writes when the app is backgrounded and the extension
launches. The extension now writes an atomic JSON draft into the App Group inbox
and exits; the app drains it on launch and foreground. Single writer, no
coordination, and a crash mid-save loses nothing — the draft is still queued.

This also respects the extension's ~120MB memory cap: booting a persistent store
to save one URL is slow and risky while the user waits over someone else's app.

**Expiring covers are copied server-side, never re-fetched by clients.** Instagram,
Facebook and TikTok sign their CDN image URLs and let them die in about five days,
so a library of reels goes grey a week after it was saved. `0008_thumbs.sql` queues
a job whenever a bookmark arrives with one of those URLs (statement-level trigger:
a phone pushing 500 rows is one wake-up, not 500) and pokes the `thumb` Edge
Function through pg_net; pg_cron retries every minute while anything is due. The
function copies the bytes into the public `thumbs` bucket — magic-byte sniffed,
1.5MB cap, same SSRF guard as `preview` — and rewrites `image_url` to a permanent
URL. Three rules fell out of the clients' sync model:

1. **Nothing here may fail a save.** Bookkeeping lives in `thumb_jobs`, not on
   `bookmarks`, every trigger swallows its own errors, and the RPCs are
   service-role only. `select=*` on `bookmarks` is unchanged for both clients.
2. **The rewrite must bump `updated_at`** (the existing `bookmarks_touch` trigger
   does it) or neither client ever pulls the new cover — and it waits ~8s after
   the client's write so the phone has stamped its sync cursor first.
3. **A stale client re-pushing the dead URL is swapped back in-row** by a BEFORE
   trigger, so the copy is never lost to last-writer-wins.

The shared token lives in Vault and in the function's secrets, never in git — the
hard-coded token in `0007_signup_notify.sql` is the anti-pattern this replaces.

**Feedback is a write-only table, and the inbox is email.** The Help tab posts to
`public.feedback` over REST (`0009_feedback.sql`). The table grants `insert` on
four columns and nothing else: no `select` for anyone, `user_id` outside the grant
so it can only be the default `auth.uid()`, and a contact address accepted only
from signed-out senders (a signed-in user's address is already on the account).
A trigger then mails the row through the `notify` function — the same function
`beta_signups` uses, so there is one Vault token and one place to rotate it — and
stops mailing after 20 rows in ten minutes, so a script hitting the public
endpoint fills a table, not an inbox. Nothing about the sender is sent to PostHog
beyond `{kind, signed_in}`, and the message field is `ph-no-capture`.

**Sync pulls the whole library, every time — there is no since-cursor.** The
obvious optimisation is `updated_at > lastSynced`, and 1.0 shipped it. It is
wrong here, because `updated_at` is stamped by whichever **client** wrote the
row and never by the database. A row therefore reaches the server routinely
carrying a timestamp *older* than a cursor this device already saved — a phone
that saved offline and pushed on the next foreground, a second device a few
seconds behind, or a phone save at 20:48Z followed by a web edit that advanced
the cursor past it. Once that happens the row is never newer than the cursor
again and the device simply cannot see it: not a delayed sync, a permanent hole,
and two devices editing on the same day quietly diverge. iOS 1.0.1 now reads
every row on every sync — 1,000 per request, ordered `updated_at.asc,id.asc`
(the `id` tiebreak matters: a bulk import stamps hundreds of rows inside one
millisecond), merged last-writer-wins with tombstones respected, with the page
offset held in a local variable and never written down. The web app got here
first (`pull()` in `docs/index.html`).

Two deliberate differences from the web:

- **Offset paging, not the web's `updated_at=gte.<last>` keyset.** With ties —
  and an import produces thousands — a keyset page can repeat the same rows
  forever or skip past them. Offset with a total order can't. The cost is that a
  row rewritten *during* a pull can shift between pages; it arrives on the next
  sync, which is a delay rather than a hole.
- **`lastSynced` stays, and stays persisted.** It is no longer a download
  filter, which was the bug; it remains the *upload* watermark (`push` uploads
  what changed since it) and the "Backed up 5 minutes ago" line. Dropping it
  entirely would make every launch re-push the entire library, and since the
  upsert is `resolution=merge-duplicates` — an unconditional overwrite — that
  re-push would clobber a second device's newer edits with this device's older
  copies. Both sides of the push comparison are stamped by the same device's
  clock, so it can only over-send, never under-send.

Nothing changes on the push side, and missions/side quests are untouched because
iOS doesn't sync them at all yet — `Mission` is local SwiftData only, and the
`missions` table has just the one client (the web app).

**Search stopped being a tab, and Revisit took the slot.** Search was one of
five tabs and the only one that opened onto nothing: an empty field, a recents
list most people never had, and no library in sight. Meanwhile Browse *is* the
screen you are on when you are looking for something, and it made you leave it
to type. So in 1.1 the field moved to the top of Browse — results replace the
topic grid while a query is live, clearing it puts the grid back — and the dock
slot went to a tab that had something to show. `AppTab.resolve` maps a
persisted or deep-linked `search` to `browse` rather than falling through to the
Library: a phone updating from 1.0.x can be carrying `startingTab = "search"`,
and dropping that person on the Library when they asked to search is the kind of
silent wrong answer a default hides.

Two things the old tab had are deliberately gone, and one is new:

- **Recents** had no home once the empty state became the topic grid. There is
  no longer a screen whose default content is a list of words you typed.
- **The Topic and Side quest filter axes** are replaced by the scope chips.
  Filtering to a topic is what Browse's grid already does, and two
  differently-shaped filter systems stacked on one screen made it look like two
  apps. Finding a bork by the name of a side quest it is on survives, unscoped.
- **Scope chips — Topics · Subtopics · Tags.** None selected is the pre-1.1
  behaviour exactly (`searchBlob`, one substring test per bork), which matters:
  that is what every existing user's muscle memory is built on. With one or more
  selected, every query term has to land in a selected field and the scopes OR
  together per term, so "hip mobility" with Subtopics+Tags matches a bork tagged
  `hips` filed under `Mobility`, and a two-word query can't be satisfied by one
  word matching twice. The rules live in `Core/SearchScope.swift` as a pure
  `SearchSubject.matches(query:scopes:)` over plain values — no SwiftData, so
  `Scripts/test_search.swift` compiles and runs under `swiftc` in about two
  seconds. Search is the feature people judge the app on; it should be the part
  with tests that run in two seconds.

**Revisit is the "revisited" verb, given a home.** The thesis is *everything
interesting you scroll past every day, captured, organised, revisited, shared*.
Capture is the Share Extension, organising is Browse, sharing is coming — and
revisiting was the one verb with no surface. Nothing in the app ever said "you
saved eleven things last month and opened none of them", which is the single
most useful sentence a bookmark app can say and precisely the sentence platform
bookmarks never say, which is why they are write-only graveyards. The tab is six
stacked sections — saved this week, what you keep opening, **saved and never
opened**, a month ago, side quests with steps left, what's shifting — each
hidden when it has nothing to show, ordered by how likely they are to send
someone back into their library rather than by how clever they are. Under ten
borks it is one warm card naming what the sections will be, because six empty
headings is not an empty state.

It reads only what was already on the device: `openCount` and `lastOpenedAt`
have been recorded since 1.0 — that was their entire purpose — so the tab has a
history to show on the day someone updates rather than starting blank.

**Every section is a value, not a view.** `Revisit.build` is a pure function
over plain structs (`Core/Revisit.swift`), and `Core/RevisitSource.swift` is the
only file where it meets `Bookmark` and `Mission`. Two reasons, one of them
immediate:

1. Every section here is a perfectly good paragraph of a weekly digest — "you
   saved 14 things, 11 of them you never opened, a month ago you were reading
   about X". Computing it inside a SwiftUI view means writing it all again the
   day that ships. A digest built server-side from Postgres rows writes a second
   adapter and reuses every line of the computation.
2. It is testable in two seconds (`Scripts/test_revisit.swift`) against a fixed
   `now`, which is the only honest way to check date windows. Three of them are
   subtle: "a month ago" is a 28–35 day *window* because an exact 30-days-ago
   lookup is empty most days and reads as broken; "never opened" needs a week of
   age before it means anything, because not opening something the afternoon you
   saved it is normal; and "what's shifting" compares *share* of saves rather
   than counts, or a quiet month reads as "less of everything".

The view builds the model off the main actor and never blocks the tab switch —
on a large library the sections arrive a frame later rather than the dock
hanging.

**Signed out is a state the app has to show, not a modal it has to sell.** People
were using bookmarker for weeks without knowing their library was only on the
phone. Saving is never gated behind an account and never will be — which is
exactly why the app owes them the sentence: the only place that said it was the
You tab, and the You tab is the one tab a happy user never opens. `SignInNudge`
holds the whole policy (the `ReviewPrompter` shape: one small type, one-line
call sites): a persistent Library banner from the third bork, a dot on the You
tab, and a sheet at the 5th, 25th and 100th bork.

Three rules keep it a statement rather than nagging:

1. **Never on launch.** A milestone fires only on a crossing the app can
   *prove*, against a watermark of the count it last looked at. A library
   already past 25 the first time the policy sees it never gets a sheet for 25 —
   opening the app is not an achievement, and a modal on launch is the thing we
   refuse to ship. The count comes from the store, so a bork saved through the
   Share Extension counts exactly as much as one saved in the app.
2. **Never on top of something else.** A milestone that can't be shown (another
   sheet, the Add flow, the first-run tour) leaves the watermark alone and stays
   due for the next Library appearance, rather than being spent on a sheet
   nobody saw.
3. **Fourteen days of quiet after any dismissal**, ✕ or "Not now", and at most
   one sheet per fourteen days however many milestones a bulk import crosses at
   once. Two weeks is long enough that a second ask reads as new information
   instead of pestering, and short enough to still reach someone before they
   drop the phone in a river. Signing in removes every surface permanently.

The banner's message is "this only lives on this phone", never "you must sign
in": the honest fact, with the fix next to it.


## The share extension (build 14)

Seb — the first outside user — on 1.0.1: the share sheet "doesn't load". JP
could not reproduce it, and a fix was already in review. But
`git diff ios/1.0.1 main -- ShareExtension/` is empty: the review fix was
`Store.drainInbox`, on the app side, and could not have touched what Seb saw.
The extension he has is the one on main. Run in the simulator with his report
in mind, it does exactly what he described — a blank sheet that never closes —
and the log says why: *Unable to find NSExtensionPrincipalClass
(ShareViewController) in extension bundle*. Info.plist names the class bare; a
Swift class is registered with the Objective-C runtime as
`ShareExtension.ShareViewController`, so iOS never created the controller and
there was nobody in the sheet to complete the request. The value has been bare
since the first commit, so nothing in `ShareViewController.swift` has ever run
on a share. `@objc(ShareViewController)` on the class fixes it, and it is done
in the class rather than the plist because `project.yml` rewrites Info.plist on
every `xcodegen generate` — a fix in a generated file is not one. Why JP's own
phone did not show this is not explained by it; a runtime that resolved the
name more loosely is the likely difference, and the fix is right under either.
Beyond that,
read with a slow host in mind, the controller could still hang in four ways
and show nothing while it did.

**Something is on screen from the first frame, and there is a Cancel.** The
old controller set its background to clear and drew nothing until the host
had handed over the link. A host that took two seconds looked like a sheet
that had frozen, and there was no way out of it but the home button. Now a
card is up before anything is asked of the host — spinner, "Saving to
bookmarker…", Cancel — in the app's paper-and-ink palette, and it turns into
the app's dark toast when the answer comes. The extension target can't compile
`App/`, so the card carries `Tokens` by value and uses the system font; the
app's fonts are bundled with the app.

**Every request to the host has a deadline, and so does the whole run.**
`loadItem` was wrapped in a continuation with no timeout, so a host that never
called back (Instagram has been seen doing it) held the extension open until
iOS killed it. Each request now gets 2.5 seconds, and a five-second watchdog
completes the request whatever else is going on. `finish` is the one exit and
runs exactly once; the save, the Cancel, the watchdog and "no link" all go
through it and the first one wins.

**The post text is read before the host is asked.** X and Threads put the post
in `attributedContentText`, with the link in it. A share from either now never
waits on a provider at all. When the text has several links — a post whose
body links an article, then the post's own URL — the post's link wins, since
every app that shares a post as text puts the post's link last and the post is
what the person tapped Share on. Only the post's own link — one on a platform
bookmarker knows — is trusted this early: a caption that links someone's
website is not a share of that website, and the host's `public.url` says what
was actually shared, so a caption whose only links are plain web links waits
its turn behind the providers. Only links written out in full count: the data
detector also matches bare domains, and a caption that mentions "sophie.co"
is not a share of sophie.co.

**Every shape of `public.url` is accepted, and `file:` is not.** Hosts hand
the link over as `URL`, `NSURL`, `String` or UTF-8 bytes in `Data`; the old
`item as? URL` took the first only, and the rest fell through to "No link
found". A `file:` URL — a movie attachment that also conforms to `public.url`
— was accepted and saved as a web bookmark. `ShareInput.webURL` keeps http(s)
with a host and refuses the rest. The pure half of the extension lives in
`Core/ShareInput.swift` and `Scripts/test_share_input.swift` runs it on a Mac.
Instagram's `igsh=` stays on the URL: the extension is not where identity is
decided, `Bookmark.stableID` is.

**Every input item is looked at.** The old code inspected `inputItems.first`
and, if its attachments were empty, completed silently with no toast.

**A draft is named by a digest, not `hashValue`.** `Store.enqueue` promised
that the same link shared twice before a drain overwrites rather than queuing
twice. It didn't: Swift seeds its hasher per process and every share is a new
process, so the name was different every time and the app then said "2 new
saves" for one link. The name is now the first 64 bits of a SHA-256 over the
stable id. The brief asked for `TopicArt`'s FNV-1a to be reused; it is private
to a file this change does not own and is a 32-bit topic-id helper, and
CryptoKit is a system framework the app already links, so no second FNV was
written and nothing outside the change's files was touched.

**A breadcrumb, not analytics.** The extension writes what it did — saved,
timeout, no link, couldn't save, cancelled — and when, to the App Group's
`UserDefaults`, one entry, overwritten every run. The share guide shows one
line when the last run failed. It is there so "it didn't work" can be
diagnosed from across the world without a screenshot of a sheet that has
already closed. Nothing leaves the phone.

**The guide says how to pin it, because that is the only answer.** Seb's first
request was to be in the first row of X's and Instagram's share sheets. X has
two: its own row (Copy link, Share via…, Messages, WhatsApp), which no
third-party app can join, and the system sheet behind *Share via…*, where
bookmarker is. Instagram's is the system sheet. The first row of app icons
there is Siri's suggestions plus the person's own Favorites; an app cannot put
itself in it. The old sheet's "tap More, then switch bookmarker on" is where
iOS 13 left things. The guide now says the four taps in plain words — Share
(*Share via…* on X), More, Edit and add bookmarker, drag it to the front — with the mock sheet showing the end state, bookmarker first. The same
sentences are in the web Help and on the landing page's first step, and
onboarding's share step shows the same mock and links to the same guide.

**Deliberately not done.** The activation rule is unchanged: it decides which
hosts show the extension and changing it without a device to check on is how
bookmarker disappears from someone's sheet. The You tab's row still says
"Save from other apps"; retitling it to "Add bookmarker to your share sheet"
is a two-line change outside this change's lines, left for the merge. No
JavaScript preprocessing, no per-host special cases, no retry — every failure
tells the person the one thing that always works: copy the link, paste it in.

## Web app

**The topic picker is the iOS sheet, not a `<select>`.** Two native selects gave
the web app no way to add a subtopic, and on a phone the second one sat under the
keyboard. `#topic-dialog` ports `TopicPickerSheet`: one searchable list, A–Z,
subtopics as wrapping pills, "Just <Topic>", and an inline "add a subtopic" —
the same interaction on both platforms. A user's own subtopics have no table of
their own on either platform: they are whatever non-built-in `subcategory` values
their borks carry, so the web derives the list from the loaded library plus
anything added this session, exactly as the app does from SwiftData.

**The web app files through `categorize` on every signed-in save.** The iOS app
has an offline word-matcher and asks the model only when that falls through; the
web app has no such matcher, so it asks straight away — under the same per-user
daily quota, and only after the preview has resolved so the title travels with
the URL. The suggestion is marked `source: "ai"` and is dropped the moment the
user touches the picker; a slow answer for an earlier URL is discarded by
sequence number. Signed out, nothing is sent and the bork is simply "not filed".

**Custom topics on the web are derived from ids, not synced.** There is no
`custom_topics` table on the server: on iOS a `CustomTopic` is a SwiftData row
with a name, a hue and its art, and all that ever reaches the server is a
`bookmarks.category_id` of the shape `custom.<slug>`. So the web reads the topic
back out of the id — `makeTopicID` is a verbatim port of `CustomTopic.makeID`
(so a topic invented on either platform lands on one id and merges), and
`customTopicName` runs it backwards. Three things are lost and each is
deliberate rather than accidental: punctuation in the name ("Hair & grooming"
comes back "Hair grooming"), the hue (hashed onto the same grid of 7° steps
`CustomTopic.nextHue` walks, minus the ones a built-in sits on — the phone's
answer depends on creation order, which the server doesn't keep), and any topic
with nothing filed under it (which the Browse hint says out loud: "Topics appear
here once something is filed under them"). **A real `custom_topics` sync table —
name, hue, order, tombstones, LWW like `bookmarks` — is the fix, and it is the
right next step for both platforms**: it would give the phone rename/delete
across devices and give the web the name as typed.

**Custom topics are installed into `TOPIC_BY_ID`, not held beside it.** The
phone does exactly this — `MergedTaxonomy.init` calls
`Taxonomy.installCustomTopics` — and it is why one lookup change fixes every
call site at once: cards, chips, the search blob, search scopes, the Library
pills, `docs/revisit.js` (which reads the global at call time) and the quest
form all resolve a custom id without knowing custom topics exist. `TAXONOMY`
itself stays the shipped 50, so the picker and the quest form still list the
built-ins as a group, and the model's answer from `categorize` is still checked
against `BUILTIN_IDS` rather than "every topic we happen to know".

**Browse's three segments share one sort, and one set of labels.** Topics,
Sources and Side quests each get *Most borks · Most recent · A–Z*, because it is
the same three questions on each of them, and answering "how is this list
ordered" three different ways would make Browse look like three screens. The
ordering itself is `BrowseSort` in `docs/browse.js` — a port of
`Core/BrowseSort.swift`, entry for entry — so a chip cannot come to mean
something different on the two platforms; the labels are asserted in both test
suites for the same reason. The choice persists per segment
(`bm.browseSort.<segment>`): picking A–Z once to find a platform should not
permanently reorder the topic grid. Every branch that cannot decide falls
through to `rank`, the list's own canonical order — taxonomy order, `PLATFORM`
order, newest quest — so a grid of equal-count topics does not reshuffle on
each redraw, and the answer does not depend on the order the rows arrived in.

**One consequence, deliberately taken: "Most borks" now ranks your topics by
their borks like any other.** The first custom-topics pass put every built-in
before every custom one. That grouping cannot survive a chip that claims to
order by count — a topic of yours with eleven borks sitting below a built-in
with one is not "most borks" — and the phone has always mixed them. So the
grouping now lives only in `rank`, where it decides ties, and A–Z mixes them
alphabetically exactly as `MergedTaxonomy` does.

**The topic page opens with the tile you tapped, not with a line of text.** The
old header meant every topic page looked like every other topic page and none of
them looked like the tile that got you there. The hero band is the tile's own
composition at full width. Two details are load-bearing: the name and count sit
on the topic's tint *below* the art rather than over it — nothing then depends
on the contrast of a generated scene we cannot predict, and a long name grows
the band instead of overflowing a fixed image — and the band is deliberately
compact (120px, 96px on a phone), because the thing a topic page is for is the
borks, and the first one has to stay above the fold at 390×700.

**Sharing a topic is two different jobs, so it is two options.** *Share links*
is for someone who is going to tap them; *Share as image* is for a story or a
group chat, where nothing is tappable and the only job is to look like something
worth asking about. The message is `TopicShare` in `docs/browse.js`, the same
port as the phone's, and its rules are the interesting part: titles only and
never body text (an Instagram "title" is the whole caption), ten of them newest
first, a count line that says how many there really are, and links shortened
only where shortening leaves a link that still works — a query string carrying
the identity, a fragment, or a path too long to fit prints in full instead,
because a truncated URL is not a link and the entire point is that the other
person can tap it.

**The share card is rendered when the page opens, not when the button is
pressed.** A share sheet that stalls on an image is worse than one that only
offers a link, so the canvas runs on arrival and the image option appears once
it exists — the same thing `TopicPage` does with `ImageRenderer`. It is laid out
in the app's points and multiplied by three to 1080×1350, which is the 4:5 every
feed crops least, so the two cards are one design rather than two that rhyme.
The art is loaded `crossorigin="anonymous"` (the public `topic-art` bucket sends
the header and `/img` is ours); a scene that cannot be read falls back to the
tint band rather than tainting the canvas. Where `navigator.share` cannot take
files the PNG opens in a tab with a line about long-pressing it, and where there
is no share sheet at all the message goes to the clipboard — the point is that
every browser can do *something*, not that every browser does the same thing.

**"+ New topic" opens the Add sheet, not a bare naming dialog.** On the phone,
creating a topic from Browse inserts a row that persists on its own. On the web
a topic is only a `category_id`, so a name with nothing filed under it survives
exactly as long as the tab does. Rather than pretend otherwise, the Browse tile
opens the sheet that makes it real — Add, with the picker on top and the name
field already focused — so naming a topic and filing the first thing into it is
one gesture. The picker's own "+ Add a topic" row keeps the phone's copy and the
phone's behaviour: select, expand, stay open.

**A link you already have replaces the sheet, and never re-files itself.** The
Add sheet used to accept a duplicate all the way to "Bork it" and then refuse
it with one red line, *"Already in your library."* — a form filled in twice for
nothing, and no answer to the only question worth asking, which is where the
first one went. The moment the pasted link parses, `borks.get(stableID(url))`
is checked and a live match swaps the preview, "Sorted for you", the tags, the
quests, the title and the note for one card: the bork's own cover and title,
its topic in the topic's own colour, and when it was saved. "Bork it" stands
down; **Open it** hands over that bork's editor, which is where filing is
changed, and **Save again anyway** goes down the ordinary save path. A
tombstoned match is a new link again, the same rule `saveAdd` already used.

Two deviations from the brief, both about what "runs the existing save path"
should mean. (1) *The sheet is seeded from the bork you already have* —
its topic, subtopic, tags, note, title and picture — and the offline filer and
the model are both stood down for that link (`source: "user"`, which is true:
a person chose that filing). Without it the save path would happily write back
whatever the filer had just guessed for the URL, so "Save again anyway" could
silently move a bork out of the topic you had put it in. `Core/Store.save`'s
contract is that a second save *enriches a link in place* and never replaces
it, and this is how the web keeps that promise. `body_text` — which no control
on this sheet writes — is carried across for the same reason. (2) *No preview
is fetched for a duplicate.* There is nothing on the card that a fetch would
fill in, and letting one land would overwrite a title someone had written by
hand with the platform's SEO version. `saved_at` does move to now, so you land
on the bork at the top of the Library rather than on a wall where nothing
appears to have happened. `bork_added` gains `duplicate: true`, and only when
true, so existing events keep their exact shape.

**The picker ranks a topic's own name above a topic that only matched through
a subtopic.** Typing "runn" used to list Fitness — which merely has a *Running*
in it — above the person's own topic called Running, because the sheet listed
the shipped 50 first and put a "Your topics" heading in front of the rest. A
group heading can only ever put all of one kind above all of the other, so with
a query the two run together in one ranked list and every row keeps its "yours"
badge to say which is which; with nothing typed the heading comes back, because
there is nothing to rank by and fifty rows need the split to scan. The rule is
`TopicPickerQuery.order` in **`docs/picker.js`**, a port of
`Core/TopicPickerQuery.swift` with iOS 1.1.1's tiers — 2 a name match, 1 a
subtopic-only match, 0 no match — then exact, prefix and anywhere-else inside a
tier, then A–Z. *What* matches is unchanged: subtopics are still token-prefix
only, so "run" still never drags Gaming in through Speedruns. Its own file for
the reason `browse.js` and `revisit.js` are theirs — `Scripts/test_picker.mjs`
runs the ranking in node, and `fold` moved there so the page and the tests fold
identically. The auto-expanded row is now simply the first one, which is the
row you were about to tap, and "Add topic “runn”" moves below the matches when
there are any: a list a search returns should start with what the search found.

## Accessibility

**Small-text contrast.** The spec's tertiary ink `#A39A8D` on `#F6F3EE` paper is
about **2.4:1**, well under the WCAG AA floor of 4.5:1, and it's paired with
10–10.5px type. `Tokens.inkMeta` is darkened to `#6E655A` (~4.9:1) for anything
carrying information; the original remains as `inkFaint` for decorative marks
only.

**Tap targets.** Spec chips are ~24pt tall against Apple's 44pt minimum.
`tappableChip()` keeps the visual size and expands the hit area.

## Taxonomy

Rebuilt from 24 categories / ~230 subcategories to **50 / ~612**.

The handoff's set has real gaps for what actually gets saved off short-form feeds
in 2026: no cars, books, true crime, creator economy, cleaning/organising,
trades, anime, or photo/video — and AI sat as one sub-item under Tech. It also
merged audiences that behave nothing alike (Beauty inside Style, Nutrition inside
Food, Mental health inside Health). The original product brief asked for "a few
hundred" categories, which 24 never approached.

**Hues are assigned semantically**, in families (body/self, making/home,
growth/nature, money/commerce, screens/motion, play/mind, story/meaning) rather
than arbitrarily. Known trade-off: in a library concentrated in one family — a
lot of fitness and nutrition, say — the feed reads as mostly one colour. Spreading
hues randomly would give more variety at the cost of the colour meaning anything.
Worth revisiting with real usage.

**The categoriser derives its index from the taxonomy.** Every subcategory name is
already a keyword, so ~612 matchers come for free and stay correct as categories
are added; a curated hint layer covers only the phrases people actually write
that no label contains. Includes light stemming (both sides), so "stretches"
matches "Stretching" and "detailed" matches "Detailing".

**AI categorisation is a second pass, not the first one.** The keyword categoriser
still runs first on every save: it's instant, free, works offline and signed out,
and handles most links. The model is called only when that pass came back empty or
on thin evidence (`Suggestion.isConfident`), and only when signed in. Three reasons
that ordering rather than "always ask the model":

1. **Saving must never wait on the network** — the core product rule. The offline
   answer is on screen before the request is even sent, and the sheet is fully
   interactive; the AI result arrives and updates a chip, or doesn't.
2. **Cost tracks the hard cases.** ~2.2k input tokens per call on Haiku is about a
   quarter of a cent. Paying that on every save is roughly $25 per 10,000 saves;
   paying it only on the fall-through is a fraction of that, for the same
   user-visible quality — the easy links were already right.
3. **Every failure mode is already handled.** Signed out, offline, quota spent, key
   unset, server down, taxonomy drift — all of them mean "keep the offline answer",
   which is a working answer, not an error state.

**The Anthropic key is server-side, and that is not negotiable.** It lives in a
Supabase Edge Function's environment. A key shipped inside an iOS binary is a key
published to everyone who downloads the app — `strings` on an `.ipa` is all it
takes — and the bill lands on the developer. The app authenticates with the user's
own Supabase JWT and never sees the key.

**Spend is bounded server-side, not by client behaviour.** A per-user daily quota
(`ai_quota_consume`) is consumed *before* the model is called, and fails closed:
anonymous callers are denied at the grant level, and if the quota check itself
errors the function skips the model rather than risk an unmetered call. A public
anon key plus a retry loop is otherwise all it takes to spend someone else's money.

**The model's answer is validated against the app's own taxonomy.** The function
embeds a generated copy of the taxonomy (`Scripts/gen_taxonomy_ts.py`), which can
drift from the app across a redeploy-without-release. So `SmartCategorizer` drops
topic IDs this build doesn't have and case-matches subtopics against the real list.
Drift degrades to "not filed" rather than to a bookmark filed under a category that
doesn't exist and is invisible in Browse.

---

## Filing that reads the caption, not the hook

Seb's first two saves came back filed under *Relationships › Communication*
(a hip-mobility reel) and *Science › Space* (a foot-training reel), each under
a "✨ Sorted for you" header. Neither was the model's mistake: the offline
matcher had scored itself "confident" and the model was never asked. Three
things it was doing wrong, and one thing the UI was.

**It matched the author's bio and the opening hook as if they were the
subject.** Instagram's `og:title` is `"Sophie Rinkenbach | The Mobility
Framework on Instagram: "I'm not a relationship expert but…""`, one string, so
"Communication" (a subcategory name that happened to be in the caption) scored
like a headline and "Mobility" from the bio was outvoted. `SocialTitle.unwrap`
now takes that title apart — author, bio, caption — and only the caption is
matched at full weight; the author line and the URL are half-weight hints; a
caption's first clause is dropped when it carries a hook phrase ("expert",
"nobody tells you", "the truth about"). Mirrored in the web Filer.

**It never read the hashtags.** `LinkPreview` and the `preview` function
stopped at `og:title`; `og:description` — on Instagram and TikTok the whole
caption with `#flatfeet #mobility #footarch` — was thrown away. Both now return
`description`. Hashtags are the author's own filing, so they score double and
lead the tags, and up to two of the author's own unmatched hashtags ride along
("#flatfeet" beats anything we could derive). The description is read for
filing and stored nowhere: no schema change this round, and a caption is not
what a card should show.

**"Communication", "Space", "Training", "Reviews" are not subjects.** ~170
subcategory names are plain English words that sit under exactly one topic, so
the derived index treated them as precise as "Sourdough". They are now
*generic*: they still name the subtopic once the topic has a specific hit, but
alone they file nothing, and they count at half weight. The topic's own name
and id joined the index at the same time — "#travel" said nothing before.
Confidence is now one number with a meaning: `score ≥ 14` requires a real
caption match, two independent specific hits, or a hashtag that names a
subtopic; evidence that never touched the caption or the hashtags is capped at
13 and can only ever be a guess. The JS port only has to agree on the score,
and the parity fixture checks it does — 52 cases, none ambiguous, Seb's two
among them.

**The model is asked whenever the offline pass is not confident**, not only when
it was empty; it sees the caption, the description, the hashtags, the author
and the platform; it is told that hashtags outweigh the first clause and that
the bio is a hint; it answers with `confidence: high | medium | low` and a
one-line reason; and the function drops low answers before the app sees them —
not filed beats wrong. Temperature dropped from 0.4 to 0.2 (filing is not a
place for variety). Field caps rose to 300 / 1,200 so a real caption fits.
`Scripts/eval_categorize.mjs` scores the deployed function against
`Scripts/fixtures/categorize_eval.json` (Seb's two with their real captions,
hook traps, hashtag-only captions, bare URLs, an X thread, a recipe, a travel
vlog); the candidate ran as a separate `categorize-canary` deploy so production
was never overwritten mid-iteration.

**Shared saves get filed too.** A reel shared from Instagram arrives as a bare
URL, the extension files nothing, and nothing ever came back to it — so
"nothing matched" was the honest outcome and "wrong topic" was the
Add-sheet outcome. `PreviewFetcher` now re-runs the offline pass on the real
caption once metadata lands, applies it if confident, and otherwise asks the
model once — at most eight per pass (the 200/day quota is shared with every AI
feature), only when signed in, and only for brks whose filing is still the
machine's: re-running the extension's own pass on the pre-metadata inputs is
the provenance test, and a `updatedAt` snapshot taken before the request drops
the answer if the user touched the brk meanwhile. The save itself is unchanged
and instant. `LibraryView` hands the fetcher its `Account` in one line, the same
way `AddSheet` already gets it.

**The header says only what the evidence supports.** "✨ Sorted for you" is now
reserved for a strong answer. A thin offline match or the model's *medium* is
"Our best guess — tap to change"; nothing is "Where does this go?" over the
same Pick-a-topic control; a topic you chose yourself is "Filed by you" (an
added fourth state — the brief listed three, but "our best guess" over a
topic the user just picked would be a lie). Same tinted card, same chips, same
accent; only the icon, the copy and the tint weight move. Both platforms.

**Deliberately not done.** Storing `description` on the bookmark (schema
freeze; and the caption belongs to the platform, not the card). Retrying model
calls that failed (the next preview pass in a week is soon enough). Sending the
note text or any other save to the model (the function still sees one link).
Adding a "relationship" hint — it would file "my relationship with food"
under Relationships, and the hook rule already handles the case that hurt.

---

## Topic art

The 50 built-in topics each ship a bundled `topic{Id}` imageset, so Browse is a
wall of clay scenes. A topic you add yourself cannot have one — nobody bundles a
picture for "Looksmaxxing" before someone types it — so `TopicMotif.asset(for:)`
resolved to a name with no imageset, `ClayArt` fell back to paper, and the tile
read as a bug sitting next to Marketing and Health. **So the server draws it:**
`topic-art` renders one scene per custom topic, once, into a public bucket, and
the URL lands on `CustomTopic.imageURLString` to render through the same
`AsyncImage` path as a bookmark cover.

**Generated, not picked from a set.** Side quests take the opposite decision —
`QuestMotif` resolves a free-form title onto one of ten fixed scenes, because a
quest is a sentence and there are unbounded sentences. A topic is a noun the user
chose and will see on a tile forever, and the style guide is explicit that no
scene is ever shared between two topics. Ten reused scenes would put the same
clay heart on Juice and Looksmaxxing.

**Edit from the locked master, don't generate free.**
`Branding/ILLUSTRATION_STYLE.md` requires new scenes to be `image_edit`ed from
`questRabbit` because independent generations drift off the style. The function
does that, and falls back to a plain generation only when the master can't be
fetched — a slightly-off scene beats a blank tile, and it's the only path where
drift is possible.

**One AI key, not two.** The drawing goes through OpenRouter's Image API on the
same `OPENROUTER_API_KEY` as categorise and name-quest, rather than a second
credential for `api.openai.com`. The model is still `openai/gpt-image-1` and the
reference image still rides along as the edit source — OpenRouter routes to the
same endpoint — so scenes drawn before and after the switch match, which is the
only thing the style lock actually cares about. A second key would have been one
more secret to rotate for no difference in the picture.

**The spend ledger is the point of the table.** Unlike categorise and name-quest,
each call here costs real money for an artefact that is kept forever, so
`topic_art_begin` is a claim taken under `select … for update` *before* the model
is called, not a cache read afterwards. Two devices, a double tap and a retry
loop collapse onto one generation; three failures give up permanently; a
per-account cap bounds a client that invents topics in a loop. The daily AI quota
is consumed on top of all that.

**Art can never block a topic.** The phone inserts its `CustomTopic` locally and
returns before it ever calls out — creating a topic is offline-first like
everything else. Every failure (signed out, offline, quota spent, `OPENROUTER_API_KEY`
not deployed, model refusing the name) returns `{ url: null }` and leaves the tile
as paper, which is exactly what it looks like today. Browse asks for a few missing
scenes per appearance, oldest first, rather than firing fifteen generations the
first time someone with a lot of topics opens the tab.

**Both platforms now.** This was iOS-only while the web app's Browse filtered
everything through `TOPIC_BY_ID`, the fixed taxonomy. The web has custom topics
as of `web/custom-topics` and calls the same function on the same contract —
`{id, name}` in, `{url, reason}` out, three per Browse render, stamped whether
or not it worked. Two differences, both because a tab is not an app: it retries
after an hour rather than a day (a browser is reloaded far more often than an
app is launched, and `topic_art_begin` refuses to spend twice regardless), and
it reads `public.topic_art` over REST on every pull, so a scene drawn on the
phone appears on the web without generating anything. That read needed no new
grant: 0010's `own topic art is readable` policy and the default `select` on
public tables already allow it.

---

## Your own topics, impossible to miss — and whose initial that is

**Three offers, because one was never found.** The picker offered "Add a
topic" exactly once, as the first row of the list, and the first outside
tester filed everything under Fitness › Running because he never saw it. He
could not have: the sheet opens scrolled to the topic that is already picked
(`scrollToExpanded`, anchor `.top`), which is precisely where the first row is
not. `TopicPickerSheet` now offers it three ways. With nothing typed, a card
at the top — "Make your own topic — Anything you like: Foot mobility, Van
life, Sourdough" — says what a topic can be, which the row never did. A
footer pinned under the list (`safeAreaInset`, so it also rides above the
keyboard) says "New topic" wherever you have scrolled to, and "Add topic
“Van life”" once you have typed one. And a search that matches nothing is no
longer a hint under an empty list: it is the add itself, named, one tap —
with "Use “Van life” as a subtopic of Fitness" under it when a topic is open
or picked, which is where the web already put it. Browse's "New topic" tile
moves from the end of the grid to the front, with the same "Anything you
like" line, because the end of the grid is also one scroll away.

**Named adds create; unnamed adds ask.** "Add topic “Van life”" — from the
empty state or the footer — makes the topic on the spot (`addTopic`, which
already folds a name onto an existing built-in or custom topic instead of
doubling it) and opens it, the way "Use “x” as a subtopic" always did. It
used to open the name alert with the name filled in: a second tap to confirm
what the button had just said. "New topic" and "Add a subtopic", with no name
to go on, still ask through the existing `.alert` — kept because it is what
was there, not because it is the app's look; a designed name sheet is a
follow-up.

**Every new surface copies one that exists.** The picker card and the Browse
tile are the topic tile's tint and the suggested-quest card's dashed edge
(`QuestCard(dashed:)`); the footer is the dashed "Add a note" / "New side
quest" affordance in accent ink; "+ Add a subtopic" and "Use “x” as a
subtopic" are the dashed capsule chips from the Add sheet's side-quest row,
in the topic's own palette, under its pills instead of as a line of small
text. The web mirrors all four with the same tokens; its footer is
`position: sticky` inside the list, and its named add still opens the inline
name field with the name filled in, because a one-tap create there needs a
click handler in a region another PR of this round owns.

**Whose initial.** `LibraryView`'s header avatar was `Text("J")` — the
founder's initial, shipped to every phone, signed in or not. `Core/Initials`
is now the one rule both avatars use: the display name's first letter or
digit, else the email local part's, uppercased, one grapheme ("ß" is "S",
"🦊 Sam" is "S", "élodie" is "É"); `nil` signed out, and `nil` draws a neutral
`person.fill` in the same circle. iOS has no display name yet, so it passes
`nil` and the email decides; the parameter is there so a profile name lands in
one place when it arrives. The web's `initial()` already did this and is
untouched.

**Deliberately not done.** The ranking (`TopicPickerQuery`) is unchanged —
the problem was visibility, not order. No custom name sheet to replace the
two alerts. Nothing about what "Just Fitness — no subtopic" does.

---

## Sharing a topic

**A share is an invitation, not an archive.** The first version pasted up to
fifty `title` + `url` pairs using whatever the share extension had captured as
the title — which for Instagram is the entire caption. In Messages that lands
as a wall of text nobody reads. `Core/TopicShare.swift` sends ten instead,
newest first, **titles only** (a bork's `text` — an X thread's body, an IG
caption — cannot reach the message at all), a count line saying how many there
really are, "+ N more" for the rest, and one line pointing at
`bookmarker.lol/get`. Someone who wants all four hundred can install the app;
that is what sharing one is for.

**Shortened only where shortening keeps the link alive.** Links read as
`instagram.com/reel/abc` — scheme and `www.` dropped, which data detectors
still linkify. A URL whose identity is in its query (`youtube.com/watch?v=…`),
or one too long to fit, prints whole instead. Plain text has no display
strings, so a truncated URL is not a shorter link, it is a dead one, and the
entire value of a share is that the other person can tap it. The image card,
where nothing is tappable, uses the ellipsised form.

**And a picture, because half of sharing isn't links.** `TopicShareCard`
renders the band, the name and the first six titles as a 1080×1350 4:5 card
through `ImageRenderer` — the version that goes in a story or a group chat,
where a list of URLs is the wrong object entirely. Two items on the one button:
links for someone who will tap them, a picture for someone who will look.

---

## The signed-out save limit

**Twenty live borks without an account** (`Core/SaveLimit.swift`). Signed in
there is no limit and none of it applies.

**Why a limit at all.** The app has always worked signed out and the You tab
has always said the library lives only on this phone. People did not know: the
tab a happy user never opens is where that sentence lived. 1.0.2 added a
Library banner and a milestone sheet (`SignInNudge`), which made the fact
visible without making it land — someone with four hundred borks and no account
still loses all four hundred with the phone, and still can't open
bookmarker.lol and find anything. The limit is the first version of that
sentence that has consequences.

**Why twenty.** Twenty is past *trying it* — you have borked from three apps,
watched it file things, found one again — and short of the point where losing
the library would actually hurt. A limit that bites at two hundred arrives
after the damage it exists to prevent; one that bites at five arrives before
the app has shown what it does. The countdown starts at fifteen, which is
roughly a week of use in hand.

**Why waiting instead of refusing.** *Saving must always be instant and a save
is never gated* is the core product rule (`CLAUDE.md`), and it is not
negotiable — so the limit gates the twenty-first **slot**, never the act of
saving:

- The **Share Extension is untouched**. It writes its JSON draft to the App
  Group inbox in the same few milliseconds, over the top of Instagram, knowing
  nothing about the library. It cannot fail on a limit it never reads.
- A draft that drains over the limit is **saved as a real `Bookmark`** and
  flagged `waitingSince`. It is in the Library, greyed, with a "Waiting" pill,
  and it can be opened and deleted like anything else. It is held out of
  Browse, search, topic counts and the stats line, and never pushed to the
  server. Signing in admits every one; a delete admits the oldest first.
- The only place anything is refused is the **Add sheet and the + button**,
  where a person is in the app, looking at the screen, and can read a sheet.

Refusing the share instead would have meant a toast in an extension the user
has already dismissed, or worse, a silent drop — the one failure this
architecture was built to make impossible (see *Share Extension writes to an
inbox* above).

**Why signed-in is unlimited.** Because that is the offer, and an offer with an
asterisk is not one. A cap behind the sign-up would make the sign-up a lie and
the limit a toll rather than a reason.

**The privacy line is a promise the code keeps.** The wall says *"Your borks
are always private. Never sold, never shared, never visible to anyone else."*
That is checkable, not marketing: `bookmarks` rows are owner-scoped by RLS
(`supabase/migrations/0001_init.sql`), there is no sharing feature to leak them
through — the friend feed is schema-only and deliberately unwired — and there
is no analytics SDK in the app at all. If any of those three change, that
sentence has to change with them, and `Scripts/test_save_limit.swift` asserts
its exact wording so it cannot drift quietly.

**Deviations from the brief, and why.**

- *"Make room instead" was specified to show a toast reading "Swipe a bork to
  delete it."* There is no swipe-to-delete, on the masonry feed or the compact
  list — deleting is a tap into a bork and the bin in its footer. Shipping copy
  that names a gesture the app does not have would send someone swiping at a
  card until they gave up, which is worse than the wall it was trying to
  soften. The toast reads **"Open any bork and tap the bin to make room"**.
  Building swipe-to-delete was out of scope and would have been a second
  feature smuggled in under a toast.
- *The Library card and the wall were specified to read "20 borks on this
  phone".* They count the **real** library instead, so someone who signed out
  of an account holding thirty-four sees thirty-four. At exactly twenty the
  rendered string is identical to the brief's; over it, printing "20" would
  have the app arguing with the screen behind it.
- *The milestone sheet's 25 and 100.* Both are now unreachable signed out, so
  as sign-up prompts they are dead code. They survive as **signed-in backup
  reminders, and only when the account has never once synced** — the one case
  where a signed-in library is still in the danger the account was supposed to
  remove. When the backup is working, which is the normal case, both are
  skipped entirely.

**Known limitation.** A library that is *over* the limit — someone who signed
out of an account holding more than twenty — can view everything and add
nothing until they sign back in or delete down under twenty. Viewing is never
blocked, and deleting is the same delete as always. Re-saving a soft-deleted
bork also resurrects it past the limit rather than re-queuing it as waiting;
that is a one-tap edge case and the limit is a save gate, not a hard ceiling on
what may be on screen.

---

## Fifty borks before an account (build 14)

**The signed-out limit is fifty live borks, and the countdown starts at
forty** (`Core/SaveLimit.swift`). The shape of the limit — the Share Extension
never refuses, an over-limit draft waits as a real bork, the Add sheet is the
only door that closes, signed in is unlimited — is exactly as *The signed-out
save limit* above describes it. Only the two numbers moved, and every string
that quoted them (the You tab's "N of 50", the website, APPSTORE.md).

**Why fifty.** Twenty was chosen as "past trying it". The first outside user
showed it was not: he saved eleven or twelve a day and hit the wall on his
second day — before he had gone back and found anything, before the habit had
formed, while the app was still being judged. His own account of when saving
became a habit was somewhere between thirty and fifty. Fifty puts the ask after
that point, where losing the library would actually hurt and an account is a
reason rather than a toll, and it is still a number a phone can lose. Two
hundred would arrive after the damage the limit exists to prevent.

**Why forty.** Ten saves of warning is about a day at the pace that broke
twenty, and a week or more for most people. The old five (fifteen to twenty)
was a few hours for the same user. The card's rules are unchanged: below forty
the ✕ buys fourteen days; from forty it stays put.

**Twenty-five is reachable signed out again, and is deliberately not a
signed-out sheet.** `SignInNudge.signUpMilestones` stays `[5]`. Between the
sheet at five and the wall at fifty the signed-out reminder is the Library
card — dismissable, back after fourteen days, counting down from forty with no
✕ — plus the You tab's count. A modal at twenty-five would be a new nag in the
stretch where the app is supposed to be earning the account, and it would not
even reach the person it was aimed at: anyone saving fast enough to hit
twenty-five within a fortnight of the five-sheet is inside the quiet period,
`dueMilestone` returns nil, and `recordSeen` moves the watermark past it for
good. It would fire only for slow savers, for whom the countdown at forty is
already weeks of warning. Twenty-five and a hundred stay what 1.1 made them:
backup reminders for a signed-in account that has never synced.

**The privacy line now names its one exception.** The wall said *"Never sold,
never shared, never visible to anyone else."* Shared collections ship in this
build, so "never shared" stops being true of the product; *Shared collections*
above anticipated exactly this and left the sentence to the PR that changes
the App Store copy with it. It now reads **"Never sold, never visible to
anyone else — unless you choose to share a collection."** Same lead, same
promise about what bookmarker does with a bork; the only way one reaches
another person is its owner putting it in a collection and turning the link
on. `Scripts/test_save_limit.swift` asserts the new wording and that "never
shared" is gone, so neither can drift back. The What's New paragraph and the
description in APPSTORE.md repeat the new sentence.

**Deliberately not done.**

- No second banner, no new sheet, no toast. The limit is the same three
  surfaces with different numbers.
- The wall, the Library card and the You tab keep their layout and type. The
  longer privacy sentence was checked on the wall: it fits the card at two
  lines.
- `Marketing/` was not touched; nothing in it quotes the limit.
- The waiting queue, admission order and the over-limit case (someone who
  signed out of an account holding more than fifty) behave exactly as before,
  with fifty in place of twenty.

---

## The Add sheet (build 13)

**The paste card is a system `PasteButton` over a `Transferable` that accepts
both a URL and text.** The card used to be `PasteButton(payloadType:
String.self)`, and it showed three different faces after copying a link out of
Instagram or X: a working button, no button, and a greyed-out one. All three
are the control matching the pasteboard's *content types* against the declared
payload. "Copy link" in a number of apps writes a `public.url` item and no
plain-text item, which a `String` payload does not match, and the control
re-evaluates asynchronously, which is the third face. `PastedLink` declares an
importing `ProxyRepresentation` for each, so both match; the URL is then pulled
out of whatever arrives by one pure function with its own test.

**It stays a system control.** A custom `Button` that reads
`UIPasteboard.general.string` is what produced "bookmarker would like to paste
from…" on every tap. iOS grants the system paste control the same access with
no dialog, so the control is not negotiable and the payload type is the only
thing that could be fixed.

**The card exists only when there is a link to paste** — gated on `hasURLs`,
then `hasStrings`, then `detectPatterns(for: [.probableWebURL])` for text that
might have a link inside it. None of the three exposes a byte of the value, so
none of them raises the banner; the pasteboard is still never read. It is
re-asked on `scenePhase == .active` as well as on `UIPasteboard.changedNotification`,
because that notification only fires for changes this process can see, and
coming back from Instagram is the case that matters. An empty pasteboard is
still `hasStrings == true`, which is why the pattern check is the last word
rather than the first.

**Saving a link you already have now says so.** `Store.save` has always merged
a repeat save into the existing bork rather than making a second one, which is
what `stableID` is for — but the sheet gave no sign, so a link you saved a
month ago and filed by hand came back, got re-categorised by the guesser, and
merged silently. The sheet now looks the id up before it shows the form and
offers the bork instead: where it is filed, when it was saved, **Open it** (the
same `DetailSheet` as the Library, where the filing can be changed) and **Save
again anyway**. That second button keeps the existing bork's topic rather than
the guess for the link, because a re-save is not a re-filing. A tombstoned
match is not a duplicate: deleting a bork and saving it again is a new save.
The Share Extension is deliberately unchanged — one tap over someone else's
app, no screen to ask on, and merging silently is the right answer there.

**The topic picker ranks name matches above subtopic matches.** `matchRank`
already scored them (0 name token/prefix, 1 name contains, 2 subtopic) and
`shown` threw the score away and sorted A–Z, so typing "runn" listed Fitness —
which has a Running subtopic — above the user's own topic called Running. The
list is now ordered by rank and then A–Z within each tier, the auto-expanded
row is the first one rather than the first subtopic hit, and "Add topic “runn”"
moved below the matches, since offering to make a second topic with a name you
already have is not the first thing to read. Being a custom topic is not a
tier: yours and the built-ins are ranked by the same rule.

---

## Side quests that explain themselves (Seb round)

Seb made a quest called Breathing, under Health, with nothing on it. It wore
a map, its summary said "Nothing on this quest yet", and he did not know what
a side quest was for. Three fixes and a guide, one PR.

**The cover falls back to the topic's own scene, not the compass.**
`QuestMotif.resolve` picks one of ten quest scenes from the title, the subtopic
and a short list of topics; anything else was the compass — and "anything
else" was Health, Wellness, Mental health, Sleep, Parenting, Travel, most of
the fifty. `QuestCover.resolve` now runs three passes: a scene the kit draws
wins; then the linked topic's bundled clay scene, so a Health quest wears the
Health art; then, for a quest with no topic, the body-or-mind topic its words
point at ("breathing" → Wellness, "sleep" → Health, "anxiety" → Mental
health); the compass only when none of that exists. Callers now send the
subtopic too — the dominant one among the attached borks — which `resolve`
always accepted and nobody passed.

*Deviation:* the brief asked for keyword branches from breath / sleep / mental
onto the best *existing motif*. There isn't one — a running figure on a sleep
quest is a second wrong picture — and the topic scenes already exist and
already match the card's tint, so the keywords resolve to those. No new art.
Custom topics keep the compass: their scene is drawn on the server and
`TopicClayArt` shows paper until it arrives, and paper is worse than a map.

The web's `questArt` walks the same passes minus the title one. Its map is
now the iOS category switch verbatim — it had `career → business`,
`music → create`, `beliefs → scroll` and a `rabbit` default the phone never
had, so the same quest wore different art on the two platforms.
`RevisitView` still passes `motif:` and gets the old resolution: one line to
switch to `cover:`, in a file this round does not own.

**The summary is written by the model and cached on the quest.**
`Mission.summary(from:)` is a template — it counts borks and names the topic,
and with nothing attached it says there is nothing — and no model summary
existed anywhere: `name-quest` names seeds, `insights` reads a window. The new
`quest-brief` function (same shape as `name-quest`, Sonnet via OpenRouter,
200 a day through `consumeQuota`) reads the quest's name, topic, the titles on
it and the steps so far, and returns two sentences in the product voice plus
three next actions. `QuestBrief` shapes the request (twelve titles, eight
steps, 140 characters a field, never notes or URLs) and validates the reply
(no summary means no brief; steps deduplicated, at most three, an overlong one
dropped rather than cut). The brief lives on `Mission.briefText` / `briefAt` /
`briefBorkCount` — three optional columns, the same lightweight migration as
`CustomTopic.imageURLString` — and is asked for again when the attached count
changes or a week passes. A tap on + re-runs that; it waits two seconds so
five taps are one call. **Empty is not an error:** a quest with nothing on it
still gets a brief, which is exactly the case Seb hit. Signed out, offline,
quota spent, a bad reply: the template stays and nothing is shown as failed.
The three next actions sit under the thread with the same + as the "from this
topic" rows and go onto the to-do list; one you have taken is not offered
again.

**"From this topic" became "from this topic and nearby".** The suggestions
required `categoryID` equality, so a Health quest never saw a reel filed
Wellness › Breathwork — Seb's quest had nothing to attach. `Mission.topicFamilies`
follows the hue families in `Taxonomy` (neighbours on the wheel are neighbours
in life) plus the few that sit apart on the wheel but not in a library —
Money beside Business, Sports beside Fitness — and overlap is deliberate:
Nutrition is both body and food. Own topic first, then the family; a quest
with no topic, or whose family holds nothing, is offered the ten most recent
borks. A new quest always has something to pull in. The families live on
`Mission` rather than `Taxonomy` because "what may a quest pull from" is a
quest rule, and because this round does not own `Taxonomy.swift`.

**The guide says one sentence four times.** "Topics file what a bork is. A
side quest is why you kept it." — on the empty state, which is now the
walkthrough (three numbered moves in `HowToSheet`'s style and four sample
quests as the poster cards a real quest gets, each opening the create form
filled in rather than making a quest behind your back); on a "How side quests
work" row under the seeds; on the Library rail's coach card, beside the
running scene every line of copy uses; and in a one-time explainer sheet in
`OnboardingView`'s style. *Deviation:* the explainer shows the first time
Side quests opens **with no quest in it**, not the first time it opens at all
— someone who already made one does not need telling, and a sheet nobody
asked for is a cost. Two DEBUG-only launch arguments (`-openQuest`,
`-questBrief`) photograph the detail sheet and the brief without a session;
they sit in `MissionsView` under `#if DEBUG` and belong in `ScreenshotDefaults`
when that file is next edited.

---

## Custom topic ids fold to ASCII (build 13)

`CustomTopic.makeID` kept any character Unicode calls a letter, so "Café
culture" was stored as `custom.café-culture` — while `TopicArt.isCustomID`, the
`topic-art` function's `TOPIC_ID` and the web's `ART_ID` all require ASCII. The
topic could never be sent for art and sat as blank paper, and because the web
derives its whole idea of a custom topic from `bookmarks.category_id`, the two
platforms disagreed about which topic a bork was in. The slug now lives in
`TopicArt.customID`, beside the check it has to satisfy: NFD, drop combining
marks, lowercase, everything still outside `[a-z0-9]` becomes a separator.
`makeTopicID` in `docs/index.html` is the same three steps in the same order —
spelled out with `normalize("NFD")` and `\p{M}` rather than ICU folding, so the
two are one algorithm rather than two that agree on the cases someone tried.
One table of names and ids is duplicated between `Scripts/test_topic_art.swift`
and `Scripts/test_browse.mjs` to hold them together.

**Deviation: a hash tail when the fold loses letters.** Folding alone maps every
name with no Latin in it — Chinese, Cyrillic, Greek, Arabic — onto the empty
slug and therefore onto one id, and `CustomTopic.id` is `.unique`: a Russian
speaker's second custom topic would silently overwrite their first. So when a
letter or digit is lost, eight hex digits of FNV-1a over the folded name are
appended. Unreadable, deterministic, identical in both languages, and drawable.

**Migration.** `Store.foldCustomTopicIDs` re-keys topics, their subtopics and
their borks on launch. It runs every launch rather than once behind a flag: it
is idempotent by construction (a folded id folds to itself), and the case that
keeps happening is a bork syncing down from an account whose other device is
still on the old build, long after any one-time flag was set. Two topics that
fold onto one id merge, oldest keeps the id. A bork carrying a custom id with
no topic row behind it — which is everything the web sends — is repaired from
its own slug.

## Shared collections

The recipient's half: `bookmarker.lol/c/<slug>` — a page a stranger opens, and
the backend that answers it. `supabase/migrations/0011_shared_collections.sql`,
`supabase/functions/collection-page/`, `cloudflare/`. Nothing in the client
creates a collection yet; that is PR 2.

**The model is server-authoritative, and the RPC is the only anonymous door.**
0001 imagined sharing as a widening of row-level security: mark a collection
`public` and let the policy hand out the rows. That was the wrong shape twice
over. It made *every* signed-in account able to read *every* public collection
through PostgREST — `GET /rest/v1/collections?select=*` was a directory of
everything anyone had ever shared, and `collection_items` plus 0001's additive
bookmarks policy made it a directory of the contents — and it could not serve
an anonymous reader at all, which is the only reader that matters for a link
you send to a friend. So the public branch is gone from
`can_view_collection`, `anon` is revoked on all three tables, and the single
way in is `collection_by_slug(text)`: security definer, given a slug, returning
one fixed JSON shape. The shape is the policy. There is no query string a
caller can build to widen it, no column it forgot to exclude, and nothing to
enumerate — a wrong slug, a revoked link and a deleted collection all return
`null`, so the page cannot be asked whether a collection exists.

**`public` means "anyone with the link", not "published".** The slug is twelve
characters of `[a-z0-9]` from `gen_random_bytes` — 36¹² ≈ 4.7 × 10¹⁸, the whole
security model of an unlisted link, which is why it is a CSPRNG and not
`random()` or the name. The page sends `robots: noindex`. Nothing lists it.
This is the one place the ROADMAP's framing is deliberately not followed: it
calls a shared collection "an SEO asset", and indexing someone's curated links
under their display name is not a thing to do to people by default. Making a
collection indexable is a switch we can add when someone asks for it; making
one *un*-indexed after Google has it is not.

**Turning the link off keeps the slug.** `visibility = 'private'` is the link
off; the slug stays on the row, so turning sharing back on restores the same
URL instead of orphaning every copy of it already sent. The trade is explicit —
an old link starts working again when the owner re-enables it — and someone who
wants a permanently dead link deletes the collection.

**A leak in 0001, found while wiring this up.** The policy "own collection
items writable" checked that you owned the *collection* and never that you
owned the *bookmark*. Since a bookmark's id is its normalised URL, any signed-in
account could save the same reel, learn the id, insert `(a-stranger's-uuid,
that-id)` into a collection of its own, and read the stranger's row back —
`note_text` included — through the additive "bookmarks visible through shared
collections" policy. `bookmark_owner = auth.uid()` is now required on write,
and `collection_by_slug` refuses to serve an item whose owner is not the
collection's owner regardless, so a collection assembled before the fix cannot
leak through the new page either. The one `for all` policy is now three, split
by command: a `for all` policy is how four commands get widened by someone
thinking about one.

**Both caps are triggers, and that is not a style choice.** The obvious home
for "at most 200 items in a collection" is the policy's `with check`, and
Postgres refuses it: a policy on `collection_items` that counts
`collection_items` re-enters the table's own policies and every insert dies
with `infinite recursion detected in policy for relation "collection_items"` —
including the legitimate ones, and with an error that names recursion rather
than the cap, which masked the leak fix above until the probe found it. So 200
items per collection and 100 collections per account are `after` triggers,
where the new row is there to be counted and `security definer` means the count
is the real one.

**Why Cloudflare.** The page has to be server-rendered at a `bookmarker.lol`
URL, because the thing that decides whether a shared link gets tapped is the
card Messages and X draw for it, and every link scraper reads the HTML the
server returned and runs no JavaScript. GitHub Pages cannot proxy, rewrite or
render. The alternatives were pre-rendering each collection into
`docs/c/<slug>.html` — which makes a stale page the default and turns "turn the
link off" into a deploy — or moving the whole site to another host to add one
route. A Worker on the free plan changes nothing else about the site and is
reversible by putting the nameservers back. `cloudflare/README.md` is the
runbook; until it is run, `docs/404.html` fetches the same function from the
browser, so links work for people today and only the unfurls wait.

**The page trusts none of its own data.** Every string on it — the name, the
note, a title, an author, a URL, a thumbnail host — was written by the person
who made the collection, so `_shared/collection_html.ts` escapes every
interpolation, emits an `href` only for plain http(s) (a saved `javascript:`
URL renders as a card you cannot click), and renders an `<img>` only for hosts
known to serve permanent thumbnails. That last one is stricter than the "our
storage bucket" the brief asked for and stricter than "any https image" would
be: without it a collection could be assembled to make every viewer's browser
call a host of the owner's choosing. Instagram and TikTok covers are absent
from that list because everything those CDNs hand out expires — 0008 already
mirrors them into our own bucket, which is on it. The page's CSP is the
backstop, with a per-response nonce, which is why there is not one inline
`onerror` or `style=` attribute in the file. The image-error listener lives in
the `<head>` for a reason found by looking: at the end of the body it is
registered after the covers have already failed, and the reader gets Chrome's
broken-image icon instead of the topic gradient.

**What it measures.** One event, `collection_viewed {items}`, with
`persistence: 'memory'` — no cookie, no localStorage, no replay, no
autocapture, no pageview, no `identify`. A viewer arriving from someone else's
link is not someone to give an identity to; the only question worth asking is
whether shared links are opened at all.

**Copies, not references.** `collection_save` inserts the collection's live
borks into the caller's own library — `on conflict do nothing`, so tapping
twice adds nothing, and `note_text` starts empty because the curator's note is
theirs. The copies carry `source_collection_id` and survive the collection
being deleted or turned off. A bork the saver had previously deleted stays
deleted rather than being resurrected by somebody else's link.

**One thing this PR knowingly leaves wrong.** `Core/SaveLimit.swift` promises
*"Never sold, never shared, never visible to anyone else"*, and
`Scripts/test_save_limit.swift` asserts that wording so it cannot drift
quietly. It is still true today — nothing in the client can create a
collection, and a collection is private until its owner turns a link on — but
the sentence has to change in the PR that ships the sharing UI, along with the
App Store copy that repeats it. Shipping the change now would make the app
claim a feature it does not have.

---

## Shared collections, part two

The curator's half: picking borks, making the link, and the page asking for
the app. `supabase/migrations/0012_collection_expiry.sql`, the collect sheet
and `#collections` in `docs/index.html`, and the CTA in
`_shared/collection_html.ts`. The iPhone half is a separate PR built against
the same contract (`collection_create`, `expires_at`, `bookmarker://c/<slug>`).

**An expired link is a missing link.** `expires_at` is a timestamp, null for
never, and past it both RPCs return the same `null` a wrong slug gets — no
"this link has expired" page, because that page would confirm a collection
existed, which is the one thing the 0011 model refuses to tell a stranger. The
row is not tombstoned: the owner still sees it, marked closed, and picking a
new time reopens the same URL. That is the same trade 0011 made for turning a
link off and on, and it is the right one for the same reason — the copy of the
link somebody already sent should not be the thing that decides.

**Only three choices, and the server enforces them.** Never, 1 day, 10 days —
the two the brief asked for and the one that was already true. Any other
`p_expiry_days` raises rather than rounding or defaulting: a client bug that
quietly became "never" is exactly the wrong kind of quiet for a link that was
meant to close.

**`collection_create` is SECURITY INVOKER.** The one place a definer function
was tempting — one call, two tables, a slug to hand back — and it is not one,
because nothing here needs to see past the caller's own rows. Every insert runs
under the caller's RLS: 0011's `bookmark_owner = auth.uid()` fix is what keeps
a stranger's id out, the caps fire as the same `after` triggers a direct insert
would fire, and there is nothing the function can do that three PostgREST
calls could not. Ids that are not the caller's live borks are skipped, not
refused; the client already showed the person what they picked, and a bork
that has not synced yet is not a reason to fail the ones that have. Positions
are renumbered densely after the skip. List, turn off, delete and expiry need
no RPC at all — they are the 0001 owner policies over PostgREST, which is what
both clients send.

**The page's first button is the app.** "Get bookmarker" is the big coral one,
straight to the App Store listing rather than through `/get`, with "Save these
to my library" as the plain secondary. The page is the distribution strategy;
a stranger who tapped a friend's link is the person to ask. The smart banner's
`app-argument` is now `bookmarker://c/<slug>` — the scheme the app registers —
instead of the https URL, which Safari would simply have reopened as a tab.
Universal links (an `apple-app-site-association` on the domain) would be the
better answer and wait on the Cloudflare cutover, which is the same wait.

**Select mode is classes on cards that already exist.** Entering it rebuilds
nothing: a `selecting` class on the grid draws an empty ring in the cover
badge's own recipe (dark glass, a corner), a `sel` class fills it coral, and a
capture-phase listener turns a tap into a pick before the handler that would
open the bork's sheet ever sees it. One set of ids survives the source chips
and Library ↔ topic, so "3 Instagram + 4 YouTube + 1 X" is built the way you
would say it, and the bar counts as you go. "Share as a link" on a topic
pre-picks the whole topic and opens the sheet at once; Not now leaves the ring
on, so "not these two" is two taps and Share again rather than a restart. The
filtered Library view gained a title row for the source, because Select had to
live somewhere on it.

**The name is asked for once, in the sheet, not on a settings page.** Every
profile in production has a null `display_name`, so every page would read "by
Someone". The sheet asks the first time and PATCHes the profile before the
collection is made; the You page already lets it be changed.

**`#save=<slug>` did not exist yet.** 0011's page pointed at it; this PR is the
other end. Signed in, `collection_save` runs at once and the library re-pulls.
Signed out, the slug waits in the browser (an hour at most) and is honoured
the moment a session lands — including after Google's redirect, which drops
the hash, and which is why it is localStorage and not the URL.

**Two wrappers instead of two edits.** `render` and `adoptSession` are
reassigned at the end of the script — the new tab, the selection paint and the
pending save hang off them — rather than editing the render loop itself,
because five PRs were editing this file at once and the loop was not this
one's to touch. Function declarations are mutable bindings and every caller
resolves the name at call time, so it is a seam, not a trick; folding both
into `render()` and `renderShell()` is a five-line follow-up once the round
has merged.

**Deliberately not done.** No per-item removal or reordering on an existing
collection (delete it and share again — the slug was never the point). No
renaming after the fact. No `people` visibility. No indexing switch. No
universal links yet. The `Core/SaveLimit.swift` sentence ("never visible to
anyone else") is changed by the PR that owns that file this round, not here.

## Known gaps

- **Fonts.** The spec calls for Bricolage Grotesque + Instrument Sans. Neither is
  bundled — both are OFL Google Fonts and need adding as binary assets. `Typo`
  currently maps to system faces; swapping is a one-enum change.
- **Link previews.** Media covers are category-hue gradients, as in the
  prototype. Real thumbnails need per-platform work: Instagram's Basic Display
  API is gone, X's is paywalled. YouTube oEmbed is the honest first step.
- **Not visually verified.** Library is confirmed rendering on device. Browse,
  Topic page, Source page, Search, Detail, Add and Onboarding compile and are
  wired, but have not been screenshotted.
- **Friend feed.** Schema only (`supabase/migrations/0001_init.sql`), nothing
  wired to the client. Deliberate — post-launch fast-follow.

---

## Shared collections on the phone (build 14)

The sender's half: pick borks, get one link, open one somebody sent you.
`App/Screens/CollectSheet.swift`, `App/Screens/CollectionsList.swift`,
`Core/CollectionShare.swift`, the `rpc`/`get`/`patch` helpers in
`Core/Supabase.swift`, select mode in the Library, "Share as a web page" on a
topic page, and `bookmarker://c/<slug>` in `RootView`. Built against the 0012
contract (`collection_create`, `expires_at`, the list query) while the web PR
was building the migration; nothing here works until 0012 is applied.

**A collection is a server row, and the phone never keeps one.** `Bookmark.swift`
still carries a `BookmarkCollection` `@Model` from the scaffolding, and it is
not used. A collection exists to be served — the page, the expiry, the
"turn it off" are all decided on the server — so a local copy would be a
second source of truth that could only ever disagree. The list re-reads the
server every time it is shown; the web app edits the same rows, and a list
that was right an hour ago is the kind of wrong that makes someone re-send a
dead link.

**Every bork goes up before the link is made.** The page is built from the
backed-up copies, so the sheet runs a full sync first (`Account.syncAndWait`
— the fire-and-forget `sync` gained a way to be waited on, including one
already in flight) and refuses to make the link if that sync fails, with the
sync's own error in the sentence. The alternative — make the link, let the
next sync fill it in — produces the one outcome this feature cannot afford:
a link that opens empty. Signed out, the sheet asks for an account in plain
words (Sign up / Sign in, not one button that does whichever) and carries on
from the same tap once the auth sheet is gone. A *waiting* bork is left out
and counted out loud; signing in admits it, so this only ever bites on the
signed-out form.

**The name on the page is asked on the form, not in a second sheet.** Every
production profile has `display_name = null`, so the public page said "by
Someone" for everyone. The sheet reads the profile once per sign-in and, if
the name is blank, adds one field to the form with the sentence the page
will print. It is asked once; it is set with the same `PATCH` the web app
uses. If the profile *read* fails, the link is still made — "by Someone" is a
cosmetic fallback the page already has, and the link is the point.

**Expiry is three words everywhere.** Never / 1 day / 10 days, on the sheet,
in the list's menu and on the web, and `CollectionShare.Expiry` is the only
place they are defined. Giving an expired link more time also turns it back
on: an expired link being extended is a link being re-enabled, and offering
both as separate steps produced a state ("on, but expired") nobody wanted.

**A `PATCH` is counted, not trusted.** PostgREST answers a patch that
row-level security filtered to nothing with a 200 and `[]`. Every patch here
asks for `return=representation` and treats zero rows as the failure it is,
so "Turn the link off" can never say it did when it did not.

**"Share as a web page…", not "Share as a link…".** The brief's wording sat
two items under "Share links" in the same menu, and two entries with "link"
in them say nothing about the difference. What this one makes is a page.

**`bookmarker://`, not a universal link, this round.** Universal links need
the associated-domains entitlement, which changes the provisioning profile of
a build currently attached to an App Store review. The scheme is registered
in `project.yml` only; the parser already accepts
`https://bookmarker.lol/c/<slug>`, so the universal-link round is a plist
change and an entitlement, not code.

**An incoming link is read anonymously, signed in or not.** `collection_by_slug`
is the door the web page uses; a session adds nothing to what it returns. The
server's `null` — wrong slug, link off, deleted, expired — is one sentence on
the phone as on the web, and no attempt is made to tell them apart. A link
that arrives during the first-run tour waits for the tour; one that arrives
over the wall, the Add sheet or the auth sheet closes them — someone tapped a
link, and the link is what they want to see.

**Where the list lives.** A "Links you've shared" row on the You tab
(`CollectionsEntry`), in place of the dead "Collections" block that listed the
unused local model — and from the sheet's done step ("See all the links
you've shared"), so the person who just made a link is one tap from the rest
of them. `-collections` opens it in DEBUG.

**Deliberately not done.** No "Add to a collection" on a bork's detail sheet
— a collection is made in one go from a selection, and editing its contents
afterwards is the web app's job until someone asks for it on the phone. No
"select all". No editing a collection's name or note from the list. The
screenshot launch arguments (`-select`, `-collect`, `-collections`) live in
`CollectionsList.swift` rather than `ScreenshotDefaults.swift`, which is
another PR's file; fold them in next time it is open. And the privacy sentence
in `Core/SaveLimit.swift` ("never shared, never visible to anyone else"),
which the previous section said must soften in the PR that ships the sharing
UI, is not softened here: that file belongs to the cap-50 PR this round, and
the sentence is still true of a bork you have not put in a link.

## The zoomed, slow Library, and saved videos that look like videos (overnight, 28 Sep)

**The zoom.** On 1.1 build 14 (iPhone 17 Pro Max) the Library laid out ~70pt
wider than the screen on each side, dock included. Cause: a cover image with
`.scaledToFill()` inside a `ZStack` adopted its bitmap's size, widened its
card, then its column, then the scroll content; the root `ZStack` is as wide
as its widest child and re-proposes that width to every child, so the dock
went with it. The trigger is a **landscape** cover: YouTube's oEmbed returns
a 480×360 thumbnail for videos *and* Shorts, and 4:3 filling a ~250pt-tall
cover is ~333pt wide in a ~197pt column — which is the 578pt screen measured
from the owner's screenshot. Reproduced exactly on build 14's code in the
iOS 27 Simulator by giving the seed's YouTube/Shorts borks that thumbnail;
the portrait-only seed covers are why earlier attempts could not. The repair stack's #76 already moved the cover into an overlay.
This round makes every remote bitmap size-neutral by construction
(`RemoteImage` reads its box from a `GeometryReader`), fixes the same bug in
`TopicClayArt`'s remote path, and pins tab content and dock to the container
width so any future overflow stays inside its tab.

**The slowness.** The masonry `Layout` measured every card, twice, on every
pass, with every card and every full-resolution `AsyncImage` alive at once; a
pass ran whenever any card changed, including each cover arriving. Two
`LazyVStack` columns balanced by (memoised) estimates, plus `RemoteImage`
(ImageIO downsampling to the drawn size, `NSCache`, 300 MB `URLCache`):
~890 MB → ~390 MB and ~9.8 s → ~2.6 s CPU at launch with 269 borks in the
Simulator. Signed in, sync also dirtied every row every 30 s (search blobs,
open counts reassigned unchanged); it now writes only changes.

**Creators and titles are display rules, not data.** The share sheet stores
the host as author and a URL-derived title; both stay stored exactly as
before (Swift/JS parity fixtures and `isDerivedTitle` depend on them).
`displayAuthor` treats a host on a social post as no author and falls back to
the handle the URL names; `displayTitle` calls a never-read post what it is
("Instagram reel"). Only placeholders are ever replaced by enrichment or a
re-share. `Bookmark.stableID` is untouched — merging youtu.be / Shorts /
watch?v= duplicates is an identity migration and was left for a decision.

**TikTok and X previews come from their public oEmbed.** No key, no login,
documented for this. The old header's claim that TikTok's was gated was
wrong. Instagram still has none, and nothing scrapes past a login.

**Press-and-hold carries Delete.** With a confirmation, the same soft delete
as the detail sheet's bin, and the same sentence. Off in select mode.

**Sync survives a server that is behind the app.** Optional parts (topics,
quests, opens) skip on "table/column does not exist"; the bookmark push
retries once without the 0016 columns. Applying 0013–0017 before release is
still the plan; this makes the order survivable.

**Not done.** No widget (a new target and provisioning), no "add a note" in
the share extension (release-critical path, needs device acceptance), no
duplicate merging across URL forms, no install on the owner's phone.
UI tests: `bookmarkerUITests` runs on the DEBUG `-layoutStress` fixture,
which now includes the landscape YouTube thumbnail. Run with
`-collect-test-diagnostics never`: in the iOS 26/27 Simulator XCTest spends
many minutes symbolicating a failure before reporting it, which looks like a
hang. `measure` hangs after its last iteration there, and its hitch, CPU and
memory metrics only harvest on a device, so the scroll test times itself.
Card accessibility frames in a scrolled `LazyVStack` are reported taller than
drawn, so the layout test checks horizontal containment only and attaches a
screenshot per pass; decorative covers are hidden from accessibility.

## Quick File: saved first, filed in one more tap (feat/quick-file)

Every save now gets a dial: seven likely topics, the best guess in the
centre, one more tap to file it. It appears on the share sheet, in the
iPhone's Add sheet, in the web's Add dialog, and in a triage deck for
whatever is left unfiled. The save is never part of the decision. It
happens first, exactly where it happened before, and the dial only ever
writes a filing onto a save that already exists.

**"Advisory" now means "stored as a guess until you confirm it."** The rule
was that every caller lets the user override the Categorizer *before
saving*. Quick File saves before anyone has looked, so the override moves to
*before it counts*: the best guess is stored with `filingSource:
"automatic"`, shown as a guess, may be re-filed by enrichment, and never
replaces `"user"`. Only a tap on the dial, a pick in the full picker or a
filing in triage writes `"user"`. A save with no valid topic is unfiled; a
legacy save with no `filingSource` is never nagged about. Nothing waits on
the ranking, the preview, OCR or the model.

**The Share Extension now asks, which reverses "deliberately unchanged".**
The Add-sheet section above left it alone: "one tap over someone else's app,
no screen to ask on". That was right while asking meant waiting. Now
`Store.enqueue` is still tap 1 and still the first thing that happens, and
the dial appears over the saved card. Tap 2 re-enqueues the same inbox file
(named after a hash of the bookmark's id, so it is replaced atomically) with
`"user"`, which `Store.save` already lets win. "Not now" keeps the guess: it
drains after 6 seconds without a touch, any touch stops it, 60 seconds is the
hard cap, and under VoiceOver or Switch Control there is no timer at all.
There is no "Undo save" in the extension. A setting, "Ask where it goes after
sharing" (on by default), brings back the old one-tap exit. The extension
still never opens SwiftData, uses the network, calls the model, runs OCR or
decodes a full-size image. It ranks from a snapshot the app leaves in the App
Group (`FilingSnapshot`, `quickfile/snapshot-v1.json`) and draws topic art
from 240 px thumbnails the app copies there. `project.yml` is unchanged: the
extension keeps SF Rounded rather than bundling Bricolage.

*Note, 2026-11-11 (design/quiet-clay):* no longer true. The extension now
bundles both brand faces (`BricolageGrotesque.ttf` and `InstrumentSans.ttf`,
in its own `UIAppFonts`), in a commit of its own so it can be reverted if
device memory disagrees, and falls back to SF Rounded if they don't register.
See "Quiet clay: the 1.4 look" below.

**One ranking, written twice and held together.** `Core/FilingSuggest.swift`
and `docs/filing-suggest.js` score each topic as keywords
(`Categorizer.scores` / `Filer.scores`), plus on-screen text at half weight
capped at 13, plus the model's answer (high 28, medium 13), plus 12 per
filing of this creator up to 36, plus 6 per filing of this website up to 18
(web links only), plus the recency of your filings in that topic up to 6 (3
a week, 2 a month, 1 a year). Seven distinct topics go on the ring: by score,
then your most recent filing there, then taxonomy order. A pin (the filing a
save already has, or its stored guess) leads, and the onboarding interests
fill empty seats. The centre is preselected only for a reason about this link
and a score of 6 or more. "Sorted for you" is still 14, the Categorizer's own
line, but it also needs a reason about the link itself (its words, hashtags,
creator, site or the model). So on-screen text and habit can lift a guess up
the ring but never make it strong alone, while a second save from a creator
you filed a minute ago does arrive strong. Whole numbers, code-point
ordering, ASCII keys and a `now` passed in make the two ports agree exactly:
`Scripts/gen_filing_fixture.swift` writes 21 ranking cases, 18 key cases and 9
OCR cases to `Scripts/fixtures/filing_suggest_cases.json`, and `node
Scripts/check_filing_parity.mjs` compares the JS field by field. It is a
script, not CI; making it a test needs the owner's sign-off. `suggest` is
byte-for-byte unchanged: `scores` is the same analysis read a second way, and
the 52-case categorizer fixture still matches without being regenerated.

**A creator is a key, not a name.** It is the handle in the URL when the URL
names one, otherwise the stored author unless that is a placeholder (empty, a
platform name, the link's own host), folded to `a–z 0–9`. So `@Kayla.Walks` on
TikTok, `kayla_walks` on X and a "Kayla Walks" channel are one person, with
the same key on both platforms. Web links have no creator: their author is
usually the site, which the domain already counts, and counting it twice let
one website outvote what the page said. The reason line shows the URL's
handle or the author exactly as stored, never an invented "@".

**No new tables.** History is the bookmarks themselves: topic, subtopic,
author, URL, `filing_source` and `updated_at` already sync (`filing_source`
since 0016). Memory is rebuilt on demand (on the web from the live rows, on
the phone from SwiftData, in the extension from the snapshot) out of your own
filings from the last 365 days, capped at 400 creators and 200 sites with
three picks each, and 24 habits. No migration, no server change. On-screen
text is cached on the device by `stableID` and never synced, and `stableID`
itself is untouched.

**Triage is "Sort your borks".** Two decks: "Not filed yet" (no valid topic,
newest first) and "Check our guesses" (automatic saves from the last 30 days
whose ranking today is not strong), each card showing its current guess
first. Memory updates as you sort. The model is asked only when signed in,
never in the demo, only for the next two cards with no evidence at all, and
at most 12 times a session: the 200-a-day quota is shared with every AI
feature. The end screen is the clay compass, "Everything has a home." and
"12 sorted in 41 s".

**Late answers never move under a thumb.** A preview, OCR or the model can
re-rank after the dial is up. An untouched dial crossfades to the new order;
a touched one is frozen, and the newcomer gets a ✨ badge on the ring or an
"Also likely" chip below it. A tap on the centre within 350 ms of it changing
files what was showing before the change. On the web a late model answer is
written back only while the row is still `automatic` and unchanged (the old
Add dialog lost it), and each row's writes go out one after another.

**The web library follows the phone.** Cards come in three shapes. Media: the
cover's aspect follows iOS's per-kind heights (7/8 for clips, reels and
Shorts, 1/1 pins, 6/5 posts, 3/2 videos), at most 340 px, cropped from 50% 30%
to keep burned-in captions out, with a duration chip when one is known.
Poster: the topic's tint and clay stamp when there is no picture or it died,
and no play icon. Text: threads and articles. A cover that fails is
remembered (`localStorage` `bm.bad-img`, up to 1,500 URLs) so the next load
draws a poster, not an empty gradient box. Grid, Compact and List take their
columns from the grid's own width; at 1100 px and up a rail carries the sort
card, an insight, side quests and top topics, all with their clay art.
Colours come from `docs/palette.js`, an exact port of `CategoryPalette`: HSB,
which is not the HSL the old web maths fed the same numbers to. One post
saved from two platforms groups into one card as a display rule, off in select
mode and in search. Cards take J/K, the arrows and Enter, and "+ Bork a link"
sits in the nav with an N hint. No dark theme.

**Deliberately not done.** The model in the extension (it needs a shared
Keychain, which changes provisioning). OCR in the extension or in search.
Fixed seats for topics on the ring: the next notch is always the next best
guess. New tables or columns, ThumbHash placeholders, `grid-lanes` masonry.
Merging duplicates across URL forms, which is an identity migration. Sound in
the product. And two subtopic names the web Filer calls generic and the Swift
does not ("Hotels", "Presets"): fixing either side changes `suggest`'s
answers, which this round promised not to do, so the parity fixture steers
clear of them and the gap waits for a round that can regenerate the
categorizer fixture.

## The share sheet asks the model after all (feat/quick-file)

**This reverses "the model in the extension"**, which the Quick File round
left out on purpose because a shared Keychain seemed to mean a provisioning
change. Keychain sharing needed no provisioning change. Both targets now list
`$(AppIdentifierPrefix)com.jpwilson.borkmarkr` as their only
`keychain-access-groups` entry. That is the app's own application identifier,
which was already its default group and is where the signed-in session has
always been stored, so the app writes exactly where it did, nothing moves,
and nobody signed in needs a migration. Every profile for both targets
already allows any group under the team's prefix (`7RUN765V47.*`). Nothing
may ever be listed ahead of that entry: the first one is where the app
writes.

**The extension borrows the session and never refreshes it.**
`SessionKeychain` (moved out of `Account`, unchanged) lends the extension the
stored session only while its access token has at least 120 seconds left,
with the refresh token blanked. `save`, `clear` and `Supabase.refresh` are
compiled out of the extension (`SHARE_EXTENSION`), because Supabase rotates
refresh tokens and an extension that refreshed would leave the app holding a
spent one. Access tokens last an hour and the app refreshes when it opens, so
the sheet can ask only if bookmarker was opened within about the last hour.
Otherwise nothing changes: the save keeps the dial's guess, and
`PreviewFetcher` reads the page and files it when the app next opens.

**The same policy as the Add sheet.** While the dial is up, signed in, with a
server configured and nothing filed yet, `QuickFileShareSession.enrich` reads
the page (at most 2.5 seconds, skipped when the share already carried a real
title and creator) and re-ranks the dial: an untouched dial re-deals and the
stored guess follows it. Then, while the ranking is still not sure and the
post has words of its own, it asks the same `categorize` function (at most
6.5 seconds). The answer is ranked at the AI's weight, offered to the dial,
and stored as the guess, still automatic, whether the dial was touched or
not, unless something was filed (or filed and undone) since asking or the
sheet has closed. When what stays is settled (sure without the model, or the
model's answer), the page read goes with it under the Add sheet's
`writePreview` rules, marked as read, so `PreviewFetcher` doesn't read and
ask again as soon as the app opens. A touched dial's guess that the page has
since contradicted is not marked, so `PreviewFetcher` can still correct it.
Both deadlines are raced in code: `Supabase.send` sets every request's own
timeout to 20 seconds, and losing the race cancels the request.

**The save still never waits.** Tap 1 is unchanged. The drain is still six
seconds; past it, an untouched sheet whose question is still out waits for
the answer, but no later than nine seconds after it appeared, and it never
closes within 1.5 seconds of a re-deal that moved the centre. A touch hands
over to the 60-second cap; VoiceOver and Switch Control stay untimed. There
is no new UI and no new copy: the reason line, "Sorted for you" and
VoiceOver's "Suggestion updated: …" already say it.

**Instagram rarely gets an answer.** Its share sheet usually hands over a bare
link and its page is a login wall, so there are no words to ask about, and
those saves are filed when the app next opens, as before. The extension still
never opens SwiftData, runs OCR or decodes a full-size image.

## Undo after filing takes the save back (feat/quick-file)

On the phone's Add sheet and in the web's Add dialog, the toast after tap 2
offered Undo, and Undo only put the guess back. The bork stayed in the
library, often under the very topic that had just been tapped, so Undo looked
like it did nothing, and pasting the link again said "Already in your
library". People read Undo there as "I didn't mean to save that".

Now the Undo takes back everything the sheet did. A bork the sheet made
leaves the library: it is tombstoned like any delete, under the guess it was
saved with, so pasting the link again starts over, here or on another
device. The toast before the Undo says "Saved to Fitness › Running" rather
than "Filed to …", and the one after it says "Save removed". A save over a
bork that was already there ("Save again anyway") still only gets its
filing back, because the bork was in the library before. The share sheet is
unchanged. Its Undo appears for under a second, the sheet stays up and
still says "Saved to bookmarker", and Undo there brings the dial back to
choose again.

## The AI judges every save made by hand (feat/quick-file)

**Every save a person makes gets the model's answer once, however sure the
phone already is.** The owner's rule is an LLM as a judge: the topic and
subtopic are there straight away, and you tap only to change them. Until now
the model was asked only when the on-device ranking wasn't sure. Now the Add
sheet, the share sheet and the web's Add dialog ask it for every save, when
signed in and within the 200-a-day quota. The answer is still one more piece
of evidence (high 28, medium 13), not an override, so sure keywords or your
history with a creator can still win.

**The share sheet doesn't wait for an answer it doesn't need.** When the
ranking is already sure, the sheet asks but closes at its usual time. An
answer that lands first is kept, and one that doesn't leaves the save
unsettled. The page is now always read first (at most 2.5 seconds), because
the caption is what the model reads. When the ranking isn't sure, the sheet
still waits for the answer, for up to nine seconds after it appeared.

**PreviewFetcher asks for the shares the sheet couldn't.** A share can arrive
unsettled because there was no session to borrow, the sheet closed first,
Quick File was off, or it came from the Shortcut. It is told apart by being
unread with its page never read. It is asked ahead of the rest, whatever the
evidence, and its answer is weighed against your filing history the way the
dial weighs it, not taken as it comes. Imports, syncs, backfills and triage
keep their old rules.

## A one-time hint for the dial (feat/quick-file)

The dial only appears after a save, so someone who has heard of it can look
through every tab and not find it. The owner did exactly that. The Library
now shows one small card, "File every bork in one tap", that says where the
dial is (+ and paste, or share from any app), with a Try it button that
opens Add a link. It goes for good after the ×, after Try it, or after the
first filing on the dial since this build. It never stacks with another card
(the sort card, the backup banner, waiting borks), and it stays off the empty
Library, which already explains saving. It borrows the sort card's clay
compass and shape, since both are about where a bork goes.

## Every public page counts its visitors (feat/quick-file)

The written pages, Library Island, the 404 page and /get/ now carry the same
PostHog block as the home page, so PostHog sees everyone who lands on
bookmarker.lol, not only people who open the web app. The nine written pages
get it from `Scripts/seo-pages/tpl.py`, so regenerating them keeps it. Three
places differ on purpose:
- The 404 page leaves it out on /c/ links. Those turn into the collection
  page, which counts its readers with no cookie and no profile, as the
  privacy policy promises.
- /get/ sends iPhones to the App Store, which is another site. It now leaves
  just after PostHog has sent the pageview, and never more than 800 ms after
  loading (it used to leave after 60 ms).
- Library Island's CSP now names PostHog's two hosts and the snippet's hash.
  PostHog's api host accepts events for any project, so that is a deliberate
  gap in what the CSP fences off.

/web/ goes straight to /, which counts the visit, so it has no snippet of its
own.

## Every AI call is traced in Langfuse (feat/quick-file)

**One trace per model call, named after the feature.** The backend talks to a
model in exactly two places, `completeJSON` (`_shared/openrouter.ts`) and
`clayImage` (`_shared/clay.ts`). Each call records one Langfuse generation:
- the messages sent and the text that came back;
- the model and its parameters, and the start and end times;
- the tokens, and the cost OpenRouter reports as `usage.cost`.

The trace is named and tagged `categorize`, `insights`, `name-quest`,
`quest-brief` or `topic-art`. `feature` is `completeJSON`'s first argument and
is required, so no caller can leave it out. A failed call goes in as level
ERROR with its reason: an HTTP error, an empty or unparseable reply (with its
`finish_reason`), a network error, or an image refusal. Every function
returns and throws exactly what it did before.

**OTLP, not the ingestion API.** Langfuse Cloud stops taking traces on
`/api/public/ingestion` on 16 November 2026, so `_shared/langfuse.ts` posts
OTLP/HTTP JSON to `/api/public/otel/v1/traces`, with Basic auth and
`x-langfuse-ingestion-version: 4`. There is no SDK and no dependency.

**Tracing can't slow or break a request.** It is configured from the
environment only:
- `LANGFUSE_PUBLIC_KEY` and `LANGFUSE_SECRET_KEY`. Both must be set, or
  tracing is a silent no-op.
- `LANGFUSE_BASE_URL`. `LANGFUSE_HOST` also works; the default is the EU host.
- `LANGFUSE_ENVIRONMENT`. The default is `production`.

The span is sent once the answer is in, in the background under
`EdgeRuntime.waitUntil`, with a three-second timeout, and every error is
caught.

**Who asked is never sent.** There is no user id (hashed or not), no email and
no IP. The quota already caps anyone at 200 calls a day, and an identifier
would turn the log into a record of what each account asked, which the App
Store listing ("No tracking") and the privacy page rule out. The image trace
records the file type and size, never the bytes. `docs/privacy.html` says
this in a new section, "Checking the AI's work". The privacy page has to be
live before the secrets are set.

## bookmarker Pro is a link that counts taps, not a shop (feat/quick-file)

**The owner wants to know whether people would pay before building any of
it, so Pro is shown and nothing is sold.** There is no StoreKit, no product,
no entitlement, no Stripe and no limit, and nobody is ever stopped from
saving (`SaveLimit` is unchanged). The intended model, if it goes live, is
free up to 100 saves and Pro for unlimited. The prices are the owner's:
Monthly $9.99, Yearly $99.99 (two months free against monthly) and Lifetime
$199.99.

**The app sends nothing; the website counts.** `ProSheet` lists the three
plans with an honest footnote ("Pro isn't on sale yet… nothing is charged").
A tap opens
`https://bookmarker.lol/pro?plan=<monthly|yearly|lifetime>&from=<app-milestone|app-you>`
in Safari, not an in-app browser, because the age-rating answers rely on
there being none. The app's listing promises "No ads. No tracking. No
analytics.", which stays true. The sheet comes up by itself once each when
the live library first reaches 100, 250 and 500 borks (`ProNudge`). It uses
the sign-in sheet's watermark, now shared as `MilestoneLedger` with keys of
its own, so it never fires on launch or for a library already past a
milestone. It never goes over another sheet or while the sign-in sheet is
due: that one is about not losing the library, so it goes first. The other
way in is a "Plan" row on the You tab. Both are signed in only, because
signed out, the tab says an account alone makes the library unlimited.

**bookmarker.lol/pro is a waitlist with three prices.**
- A plan in the link counts as choosing it. Choosing says plainly that Pro
  isn't on sale and offers to hold that price with an email, which goes into
  `beta_signups` with `source` set to `pro-<plan>-<from>`.
- PostHog gets `pro_plan_chosen` and `pro_reserved` with the plan and the
  source, never the email.
- The page is `noindex` and out of the sitemap.
- The web app links to it from the You page and from a one-time toast at 100
  borks (`from=web-you`, `web-milestone`).
- /lifetime and its $30 founders' offer are unchanged.

The App Review notes describe the sheet as an interest check, because Apple
requires every feature to be described there. What's New leaves it out,
because nothing is for sale.

## The share sheet asks however long since the app was opened (feat/quick-file)

**This lifts the "opened within about the last hour" limit.** The share sheet
still borrows the app's session first, exactly as before. Once that token has
run out, it asks `categorize` with a share key instead. The app gets the key
when it syncs (`share_key_issue`, migration 0018): 32 random bytes tied to
its own auth session, of which the server keeps only a SHA-256. The key sits
in the Keychain beside the session, for this device only, so it is never in
a backup. It can do one thing: have `categorize` spend that account's
200-a-day quota through `ai_quota_consume_shared`, which only the service
role may call. Every use checks that the key's session still exists, so the
key dies on sign-out, when the session is ended somewhere else, and with the
account. The extension still never refreshes, saves or clears anything.
Without the server part, the app gets no key and nothing changes.

**Not a refresh in the extension, and not longer tokens.** Supabase rotates
refresh tokens and ends the whole session when a token two generations old
comes back. An extension that refreshed could sign the person out without
telling them, in cases no lock between the two processes can rule out.
Week-long access tokens would still fail eight days later, and would make
every token a week-long credential that signing out can't revoke.

**Signing out on the web now ends only that browser's session.** With no
scope, `/auth/v1/logout` ends every session the account has, so signing out
on bookmarker.lol also signed the phone out. It now passes `scope=local`, as
the app does. `categorize` no longer asks the gateway to check a JWT, because
the share sheet sends none. The gateway let the publishable key through
anyway, so the quota checks were always the gate. `SessionKeychain.save` now
updates the session in place instead of deleting and re-adding it, because a
crash between the two signed the person out.

## Quick File: pick, refine, done (feat/quick-file-refine)

**A tap on the dial now chooses, and the sheet stays.** The owner, after
using Quick File: "if you select, you can't select the subtopic. Also you
can't add tags." This reverses "files and leaves". Tap 1 is unchanged: the
link is saved at once with the best guess. A tap on a topic (a ring key, the
centre, a subtopic chip, "Also likely", More…) is written as `"user"` at
once, as before, but the Add sheet, the share sheet and the web's Add dialog
stay up. The ring stays live, and another topic re-chooses. Under the dial a
refine panel replaces the reason line: "Filed to Fitness › Running", one
sideways row of that topic's subtopics (tap sets, tap again clears), and one
of tags (tap toggles, "+ Tag" types one in place). Every change is written
as it happens. Triage keeps one tap per card (`QuickFileModel.Mode.once`).

**Done closes, and drains by itself only if nothing is touched.** After the
first choice, Done drains over six seconds and closes the sheet. Any touch
after that choice stops the drain for good. The share sheet's minute-long
cap still closes an idle sheet. Under VoiceOver or Switch Control nothing is
timed. On the Add sheet, Done is pinned to the bottom so it rides above the
keyboard, and a tag still in the field is kept.

**The share sheet's Undo is gone.** It appeared for under a second and
brought the dial back; now the dial never goes away, so changing the choice
is just another tap. The Add sheet and the web keep the toast's Undo, which
now also puts back the tags as they were before the first choice. A bork the
sheet created is still tombstoned.

**Late answers never move a choice.** The page, the on-screen text and the
model are still asked after a quick choice while the sheet is up. They can
add a ✨, new subtopic chips (only appended, so the row never reorders under
a thumb) and tags, which join only until the person touches a tag.

**The share sheet takes tags off with a list.** The extension can't see a
bork's existing tags, so a tag turned off there travels as
`BookmarkDraft.tagsRemoved`, and `Store.save` takes it off the bork's own.
The snapshot gains your most-used subtopics and recent tags per filing
(`subUse`, `recentTags`, both optional, so it stays version 1).

**One fixture for both platforms.** The chip order and the tag cleaning are
pinned by `Scripts/fixtures/quick_file_refine_cases.json`, which
`Scripts/test_quick_file_refine.swift` and `Scripts/test_quick_file_refine.mjs`
both read (workflow `quick-file-refine-tests.yml`).

## Quiet clay: the 1.4 look (design/quiet-clay)

**The owner chose "A's Library with B's wheel" from three directions, on
2026-11-11.** Two things in 1.3 had stopped working. The neon topic colours
fought the clay art they sat beside, so every screen with a picture on it
looked like two products. And the Library opened on chrome: a wordmark, an
insight card, banners and toggles all came before the first save. Direction A
put the saves first on a quiet paper page; direction B drew the dial as a
wheel of clay slabs. The 1.4 look is the two together, on the iPhone and on
the web. Behaviour didn't change: this is a restyle plus the layout moves the
design system names.

**Every colour comes from one recipe.** A topic's tint, mid and deep come from
its stored hue through `ClayRecipe`, an OKLCH table anchored on the seven
reference rows of the design system, each pinned at the hue of the topic it
was drawn for (Health, Cars & motors, Recipes, Garden, Nutrition, Travel,
AI). No stored hue changed, so Fitness comes out sage-teal and Cars
terracotta. Sand is the colour of anything not filed. `Core/ClayPalette.swift`
and `docs/palette.js` agree byte for byte on all 360 hues, pinned by
`Scripts/fixtures/clay_palette_cases.json`, and the tests require deep on
tint and white on deep to reach 4.5:1 for every hue. The web reads its values
from `docs/tokens.css` alone. Cards are flat with a hairline and no shadow;
only things that float (wheel slabs, the hub, toasts) get a `Lift`. Nothing
is bolder than 700. The tab bar is a bottom safe-area inset rather than a
floating layer, so nothing scrolls under it, and a paper band sits behind the
status bar on every tab, so scrolled cards disappear under it cleanly.

**Errors are sentences, never codes.** `Core/PlainError.swift` translates
whatever reaches the screen, and sync failures are stored already
translated, so the You tab and the share sheet both say "Couldn't back up —
please sign in again." while the raw text goes to the debug log. Sign-in
names the likely mistake ("That code didn't work") and leaves network
trouble to `PlainError`, because an expired code is not an expired session.

**The Library shows saves first, and at most one prompt.** Under the search
field sits one slim action row at most, chosen by `Core/LibraryPrompt.swift`
(pinned by `Scripts/test_library_prompt.swift`) in the order waiting, backup,
sort, dial hint. Waiting borks come first because they are saves the person
already made and can't see working; the backup countdown next, because past
ten borks it is the only warning before a save stops working. Each prompt
keeps its own snooze, so the next appears when the one above it goes. The
rows are shorter than 1.3's banners, but VoiceOver still reads `SaveLimit`'s
full sentences. Every card is now one shape (a 4:3 cover that is the save's
own picture, else its topic's clay art, else the compass on clay ground; two
title lines; the dot with "Topic › Sub"), so the masonry gave way to a plain
grid, which is what lets the side-quest rail sit after the second row. The
insight card moved to Revisit and You. The source chips fade out before the
view menu instead of being cut mid-word, and the avatar opens You.

**Browse and the topic pages lost their colour blocks.** Browse has one
segmented control, its sort is a menu in the list header, and its scope chips
show only while searching. A topic page opens on its clay art, running up
under the status bar with the back button on the scene, then the title on
paper. A source page drops its dark brand gradient for the platform's own
mark on paper. Text posts (X, Threads) use the same card with the topic's
art as cover. Wherever art is missing, it falls back to the clay ground or
the compass, never paper, an initial or a gradient.

**Revisit, You and the sheets.** The weekly read opens Revisit as one compact
card; You keeps the full one. Every sheet is paper with one shared header and
close button rather than a navigation bar, which is also what fixed the
narrow shared-links column: the navigation container was painting the white
bands. A library past the signed-out limit says "50 borks on this phone",
not "50 of 20". On the Pro sheet each plan still opens the website in one
tap; Yearly is marked with an ink ring rather than pre-selected, because a
select-then-confirm step would change what a tap does. "Delete account"
moved to the foot of You, beside the welcome tour, so the account card holds
only the counts and the backup state.

**The wheel is direction B, everywhere.** Quick File is drawn as B's clay
wheel on the Add sheet, in triage, in the Share Extension, in the topic
picker and on the web. Eight slabs in their topics' tints each carry the
topic's clay object, the topic in small caps and the subtopic in the deep
colour. The lit or chosen slab fills with its deep colour and lifts 5 pt
outward from the centre, so the slabs at six o'clock don't ride into the
hub. There is no bead, no backplate and no gradient: the lit slab is the
cue. The hub is a raised white disc with the topic's art and a check in its
deep colour. The evidence ring stays, 2 pt in the topic's mid: solid when
it's yours or strong, dashed for a thin guess. Geometry is referenced to B's
360 pt artboard, and the hit regions are pinned by
`QuickFileDialGeometryTests`. Seats, detents, VoiceOver, the drag maths, the
dial's web options and the chip order did not change. The refine panel is a
white slab: subtopics in two packed rows that scroll sideways together and
only ever grow at the end, so the panel's height never changes and no chip
moves under a thumb; tags in one row with "+ Tag" first. Done is the coral
pill with its drain, which on the web stays a CSS transition because the
dialog closes on `animationend`. Quick File's text now scales with Dynamic
Type exactly once in both targets (the app's style had been scaling twice),
and the filing-state header uses stroke icons, not emoji. The Share
Extension bundles the two brand faces, in a commit of its own so it can be
reverted, and falls back to SF Rounded if they don't register.

**The web app follows the iPhone.** The web Library draws the same card in a
CSS grid in reading order, with the side quests after the second row; the
arrow keys move by one across and by a row down. From 1100 px the rail beside
the feed is slim rows and topic chips. All colour comes from `Palette`, with
unfiled as `Palette.of(null)`; no HSL remains, and no initial is drawn under
art, which is what showed through as the stray "F" on the topic banner. Art
that fails to load becomes the compass, once. Browse's sort became a native
menu at the right of the list header. Done moves into the refine slab only
while it is showing, because the same button is needed before anything is
filed.

**The written pages share the tokens.** The guides, /pro, /app, /lifetime,
privacy, terms, 404, press and /get take their colours from `tokens.css`
alone: flat cards with a hairline and the coral pill as the main action. The
written-page header keeps "Get the app" on its first line at every width, and
on a phone its links move to a second row that scrolls sideways. Content,
analytics and prices were left alone: Lifetime is still $30 on /lifetime and
in the FAQ, and $199.99 on /pro, until the owner decides.

**Second pass (1.4).** The side-quest sheets use the shared clay sheet: the
title in the header, Cancel or ✕, a coral Create or Done, and delete, rename
and share as quiet circles. The three alternative accents became plum, dusty
blue and sage, with white on base at 4.5:1 or better; their keys are
unchanged, so a saved choice still resolves, and coral is still the default.
Custom topics are installed when the app starts, so the first frame of cards
names them ("Trail running › Races", not "Races"). The store screenshots
follow the listing's order on clay grounds in the brand fonts, and the
website's own screenshots show 1.4.

## Typing a tag under the wheel, and a wheel that fits (design/quiet-clay, 1.4 build 21)

The owner, on 1.4 (20): "you can type in a tag but there's no way to press
Enter. You either have to exit out." Reproduced with a UI test
(`UITests/QuickFileTagEntryTests.swift`): in the Add sheet the tag field lived
inside the details ScrollView, and with the first typed character the scroll
position jumped and left the field behind the keyboard. Return did add the
tag, but neither the field nor the new chip could be seen, and the return key
was drawn as a blue tick (`.submitLabel(.done)`), which doesn't read as Enter.
The share sheet's wheel never had the problem: its panel sits in a fixed
layout above the keys.

- **While a tag is typed, the field is not in a ScrollView.** Tapping "+ Tag"
  in the Add sheet drops the scroll content to the saved row and docks a
  second `QuickFileRefinePanel` (`startsTyping`) in the bottom inset above the
  pinned Done, which rides on the keyboard, as the share sheet's layout
  already did. When the field loses focus the resting layout returns. Keyboard
  avoidance inside a ScrollView is not stable once text changes, so nothing
  that takes typing under the wheel may depend on it.
- **Two plain ways to add.** The field has a normal return key
  (`.submitLabel(.return)`) and, once there is text, a round accent + inside
  its capsule ("Add tag"). Both add the tag and stay in the field for the next
  one; return on an empty field closes it. Done still keeps whatever is in the
  field (`finishChosen` commits the draft). Same field in both hosts.
- **The Add sheet's wheel is sized by height too.** It was sized by width
  only, so on 390- and 402-point-wide phones the tag row sat under the pinned
  Done and "+ Tag" could not be seen without scrolling. `dialDiameter(size,
  below:)` now follows `QuickFileShareView.diameter`: at most 360 pt, never
  under 232, measured from the sheet's resting size (outside the inset,
  ignoring the keyboard) so the wheel never resizes. The 440-wide phone keeps
  its 360 pt wheel; a 402-wide phone gets about 283 and a 390-wide one about
  256. A smaller wheel was chosen over a tag row nobody can find.
- The UI test types on the real on-screen keyboard at three sizes and checks
  that the field and each new chip stay above the keys. It runs locally, not
  in CI, like the other UI tests.

## Fitness is sage, and Lifetime is $109 (design/quiet-clay, 1.4 build 22)

Two owner calls on 25 Nov 2026, both delegated ("you decide and go with it").

- **Fitness moves from teal (hue 152) to sage (hue 96)**, the recipe's Sage
  reference row exactly (#E3EADB / #8FA37E / #3F5237), on iOS, the web, the
  store screenshots and the website images; the store's dial panel ground
  follows it. Why sage: it is the colour in the approved artboards; its warm
  grey-green sits more quietly on the paper than the cool mint tint did; and
  Fitness and Nutrition, which stand side by side in most libraries and in
  every store screenshot, stop being the same colour (they were 0.4 apart in
  OKLab terms, i.e. identical). The cost is that Fitness now shares its
  colour with Garden and is close to Outdoors. Sage and teal are only about 5
  apart themselves, so no choice in the green arc separates Fitness from every
  neighbour; with fifty topics on one circle, families share a colour by
  design. No other topic changed.
- **Lifetime is $109 everywhere it is written**: the app's Pro sheet, /pro,
  /lifetime, /app, the FAQ and the llms files. It was $199.99 on /pro and in
  the app and $30 on /lifetime and the FAQ. Monthly $9.99 and Yearly $99.99
  are unchanged, which leaves Lifetime only $9 above a year; the owner has
  been told that this will pull demand-test taps away from Yearly. Still a
  demand test: nothing is on sale. People who joined the /lifetime list before
  this change were told the price "stays $30 for you"; honouring that is the
  owner's call when a checkout exists.

## Live covers: creators' thumbnails only as motion (web/live-covers, on trial)

The owner, 25 Nov 2026, about the real creators' thumbnails in the
screenshots: "every 3 or 4 seconds … a subtle smooth transition from neutral
to the creator thumbnail, back to the neutral one. They should all do it, not
at the exact same time."

- Each screen whose capture shows creators' thumbnails is shot twice from the
  same store, the second time with the DEBUG-only `-neutralCovers` launch
  argument, which makes `CoverImage` draw the topic's clay instead of the
  picture. The website publishes the neutral shot under the old file names, so
  the indexed, static, no-JS, reduced-motion and Save-Data versions show no
  third-party faces, and neither do the press downloads.
- On the /app/ Library phone, `docs/live-covers.js` lays one clipped copy of
  `/img/library-live.webp` (the thumbnail shot) over each cover and
  cross-fades it: 1 s eased fades, each cover changing every 3.6 s, staggered
  so no two fade together, paused off screen or by a tap, off with
  `?covers=off`. The sheet is fetched after load.
- Cover rectangles are found by diffing each pair, never measured by hand:
  `Scripts/make_web_screenshots.py` fails unless a pair differs only in 4:3
  card covers or square row covers, and it rewrites the clip table itself.
  `Scripts/refresh_screenshots.sh` reruns the captures, the store panels and
  the website images in one go.
- App Store screenshots can't animate, so the owner chose the neutral set for
  the store ("so that we don't risk Apple blocking it"): `Marketing/screenshots*`
  are composed with `NEUTRAL=1`, and `Scripts/refresh_screenshots.sh` keeps it
  that way. The owner approved the moving covers for the website the same day.
- Rejected: a live HTML mock of the Library (a second UI that drifts with
  every design change) and per-cover cropped tiles (they shimmer against the
  base image while fading).

## Yearly is $69.99 (design/quiet-clay, 1.4 build 23)

The owner, 25 Nov 2026: "Let's change the yearly price to $69.99." With
Lifetime at $109, Yearly at $99.99 was too close to it for the demand test to
say anything about Yearly. $69.99 is about seven months of Monthly ($9.99), so
the badge reads "5 months free" and the /pro note "$5.83 a month, billed
yearly". Monthly $9.99 and Lifetime $109 are unchanged. Still a demand test:
nothing is sold.


## One filing screen, and nothing closes by itself (feat/filing-screen, 1.5)

The owner, 13 Dec 2026, after an audit that found 18 flaws in how a save gets
its topic, subtopic, tags, title and note: "The functionality is 60-80% there…
that 20% makes people never want to ever use the app", then "I agree that we
should fix it and rebuild the filing screen." The audit and the annotated
walk-through are in `release/filing-guide/` (git-ignored); the design the
builders worked from is `release/filing-rebuild/DESIGN.md`.

- **One screen, in three places.** After a save from +, from "Edit" on any
  save, and in the share sheet, the same arrangement shows everything at once:
  the saved row, a status line, the wheel, a readout ("Fitness › Mobility"),
  Subtopics, Tags, Title, Note, Side quest, and one pinned Done. Nothing is
  folded away behind a row, a switch or a second step. `FilingScreen` hosts it
  in the app; the extension rebuilds it from the same `Core/` parts because
  `FilingScreen` uses app-only types.
- **What the screen shows is what is saved.** `FilingState` writes each change
  as it happens through a `FilingWriter` (a `Bookmark` in the app, the inbox
  draft in the extension). Done only confirms: it marks the filing as the
  person's. A swipe leaves an untouched guess marked automatic.
- **No countdown anywhere.** The six-second ring on Done, the share sheet's
  idle clock, its 60-second cap and "Not now" are gone. The owner: "There's a
  countdown timer… Get rid of that." A share now costs one tap on Done; saving
  itself is still instant and never waits for filing.
- **The wheel spins.** The ring follows the finger and coasts; the top seat is
  the selection. Seven slabs are a window onto one list: the guess (or "Not
  filed yet"), then the topics filed to most recently, then every other topic
  A to Z. "All topics" keeps a fixed seat and opens the searchable list. Slabs
  name the topic only; the subtopic lives in its own section.
- **Subtopics and Tags are titled sections** with a count, a magnifying glass
  that opens a search in place, and an arrow that expands the row to show
  everything A to Z. Likely ones come first (at most three, marked ✨), then
  the alphabet. The row's order is frozen while it is on screen, and it nudges
  15 pt once on appearing so it reads as scrollable.
- **Honest tags.** A tag is switched on automatically only when it comes from
  the post itself or from the topic now selected, and it is marked ✨. Change
  the topic and that topic's untouched automatic tags switch off. `TagLedger`
  keeps where each tag came from. This is the fix for a prompting post saved
  under Fitness still carrying `#prompting`.
- **Adding a tag says what happened**: "Added #name", "#name is one of your
  tags. Switched on.", or "#name is already on this save." "+ Tag" and the tag
  search are one field. A half-typed tag is kept when Done is tapped.
- **Typing happens above the keyboard.** All four fields (subtopic search, tag
  field, Title, Note) are drawn in the dock over Done while being typed in,
  never inside the scrolling page, which is what hid the tag field in 1.4.
- **Done always gives a toast with Undo**, and Undo restores everything the
  screen changed, title and note included.
- **Edit later is the same screen.** The detail sheet no longer has its own
  title, note, tag and topic editors, and a tap on a tag no longer deletes it:
  every one of those taps, the Edit button, and "Edit…" in the press-and-hold
  menu open "Edit save".
- **The wheel gives up size before the page gives up content**: 286 pt on a
  440-wide phone, 232 pt on smaller ones, so Title stays above Done and the
  Note box starts to show.
- **The share sheet cannot add a subtopic.** The extension has no database to
  create one in, so a typed name would reach the app as a subtopic its topic
  does not list. Adding one is offered in the app only.
- **Late answers never move what was touched.** A page read or a model answer
  that arrives after the screen opens re-deals an untouched wheel; after any
  change it shows as an "AI suggests …" chip to accept or ignore.
- Not in this round: the website's wheel, renaming / merging / deleting tags,
  tags in "Sort your borks", and cleaning up page titles.
- Rejected: keeping the countdown on the share sheet only (the one place a
  self-closing sheet lost people's typing most often), and a second "details"
  step after the wheel (the audit's main finding was that people never found
  what was behind it).

## The web says what a bookmark is: words, one sheet, "bookmark" (web/upscale)

The owner, 16 Dec 2026, after trying the desktop site: "There's nothing you can
tell… it's not reading anything from the post… We need a bit of a summary about
what this is… the card should look a lot better than this… I don't know how to
add tags… I can't tell if it's selected or not… all tags in existence should be
available for all content… I also don't think people know what a side quest
is… It still says 'bork a link.' … Should say 'bookmark a link'." Their
screenshots showed five X posts in a row, each with the same clay orb and a cut
title. The plans and the design are in `release/web-upscale/` (git-ignored).

- **A card shows the post.** `PostContent.face(row)` picks one of four faces:
  picture, video, **words** (no picture: the post's own words and author on the
  topic's tint, set larger when the post is short) or bare (nothing read yet:
  the topic's clay art). The bold line on a card is the most informative text
  there is: the person's own title, a real page title, or the post's words;
  never "Name on X". `SaveCard` draws every card in the Library, on topic
  pages, in search, Revisit and triage.
- **Clay art means a topic, and only a topic.** It is a 20 px medallion on
  every card's filing line, the topic hero and tiles, and the cover only of a
  bookmark with neither picture nor words. It no longer stands in for a post
  that has words. This is the consistency the owner asked for.
- **Old bookmarks get read.** `Enrichment.due` now also takes X and Threads
  posts below `enrichment_version` 3 and anything lacking words or a picture.
  The browser asks X's public embed service for a post's text (`dnt`, no
  cookies; one line added to the privacy page), then the existing `preview`
  function for the picture. The background queue may spend 150 `preview`
  calls a day so it can never use up the 500 a person's new links need.
- **One sheet for a bookmark** (`SaveSheet`): the post on the left (cover,
  author, dates, its words, then the person's own title and note), filing on
  the right, one Done. Opening a bookmark and adding one use the same sheet.
  The old edit dialog showed none of the post and deleted a tag on a click.
- **Filing on the web follows the iPhone's 1.5 rules** (`FilingPanel`, with
  `TagLedger` and `FilingOrder` ported from Swift and pinned by a shared
  fixture, `Scripts/fixtures/filing_sections_cases.json`): titled Subtopics
  and Tags sections; one always-visible tag field with an Add button and the
  three messages; every tag in the library reachable and searchable; on is a
  filled chip with a ✓; a touch chooses and only Done finishes; nothing closes
  by itself (the six-second drain is gone); "Your pick" until Done.
- **Creating a bookmark is prominent**: one coral "Bookmark a link" button in
  the bar and a paste bar across the top of the Library. After a paste the
  sheet shows the post being read, then what it says.
- **Side quests explain themselves**: one line wherever one is offered ("A
  side quest is a goal you're collecting bookmarks for, like “Run a faster
  10k”."), an ⓘ with the three steps, and suggestions set apart from quests
  that exist.
- **The word is "bookmark".** This reverses the earlier "a saved link is a
  bork" (`Core/Copy.swift`), on the owner's word. The brand, "Bookmark Bay",
  stored keys and event names keep theirs. `TopicShare`'s shared-text line
  still says "borks" on both sides until both are changed together.
- **A summary is the post's own words** (the lead on a card, the text in the
  sheet). An AI-written line exists only if the optional server step is
  deployed (`categorize.about`), and is always marked ✨.
- Optional, for the owner to deploy (`release/web-upscale/OWNER-SERVER-STEPS.md`):
  `preview` reads X properly (full long text, posters, avatars, quoted
  article), migration `0021` (`posted_at`, `avatar_url`, `summary`; a longer
  text may replace a cut one), `categorize.about`. Nothing above needs it.
- Not this round: the physically spinning wheel on the web, "More from this
  creator", renaming / merging / deleting tags, the long-tail SEO pages'
  wording.

## A touch chooses; only a button that says so finishes (fix/filing-save-on-done, 1.5 build 26)

The owner, 16 Dec 2026, on 1.5 (25) on their phone: "If I create a new topic or
subtopic, as soon as I touch the subtopic, it saves. That's a major problem…
You should be able to add topics and subtopics and tags and titles and all of
that and then only click Done. It shouldn't automatically do that."

Walking the same steps showed three things. In "Pick a topic", touching a
subtopic closed the list at once. The screen underneath then said "Filed by
you", though Done had not been pressed. And the subtopics just made in the list
were missing from the Subtopics row ("0, None yet"), because the screen's
catalog was a snapshot taken when it opened.

- **"Pick a topic" never closes on a touch.** A touch on a subtopic or on
  "Just Fitness" marks it and the list stays; a second touch on the marked
  subtopic clears it. New topics and subtopics are created, marked, and the
  list stays. One pinned coral button finishes: "Use Sports › Cycling". With
  nothing chosen it reads "Keep Fitness › Mobility" (closes, changes nothing)
  or is disabled. Cancel and a swipe down change nothing: the sheet holds the
  choice itself and writes the caller's bindings only on that button. The
  small top-right Done is gone, so there is no second "Done" under the filing
  screen's.
- **The share sheet's list follows the same rule**, with the same button.
- **The filing screen learns what the list made.** When the list closes,
  `FilingHost.refresh` reads the live topics and subtopics from the store and
  hands `FilingState` a new catalog, and the selected subtopic is always in the
  Subtopics row, in every mode.
- **The status line says "Your pick" until Done.** "Filed by you" is kept for
  a save the person filed earlier and has not changed on this screen.
- Unchanged, on purpose: each change is still written as it is made, so a
  crash or a swipe loses nothing, and a swipe still gives a toast with Undo.
  The owner was told and can ask for a swipe to discard instead.
- "Sort your borks" keeps its one tap per card; it is a different job.

## A bookmark shows what it says, on the phone too (ios/post-words, 1.5 build 27)

The owner reviewed the desktop site on 16 Dec 2026 (see "The web says what a
bookmark is") and said of the phone: "if it translates to mobile, do that."

- X posts keep their picture and date: `LinkPreview` merges X's oEmbed (words,
  name, handle) with the page's Open Graph picture and time instead of
  returning oEmbed alone. X and Threads saves are re-read once
  (`EnrichmentPolicy.version(for:)` is 3 for them). An avatar is never drawn
  as a post's picture.
- Cards use the same four faces as the web (`Core/PostContent.swift`): a text
  post shows its words and author on the topic's tint; the clay art is a
  medallion on the filing line and the cover only of a save with nothing read.
- The detail sheet shows the post's words, author and posted date.
- A tag that is on carries a ✓, like a selected subtopic.
- "SIDE QUEST" is followed by one line saying what one is.
- The word is "bookmark" (its own commit, so it can be reverted alone). The
  Shortcut phrase is now "Bookmark a link with bookmarker".

## Typing in one field never locks you in, and the button says Bookmark (ios/post-words, 1.5 build 28)

The owner, 17 Dec 2026, on build 27 with the tag field open: "You can't change
your subtopic, go search for more, change the title, or anything. You've only
got the Done option and if you press Done, that completes and saves the
bookmark… wherever you are, you should be able to just continue editing the
other parts as well. I hate that it locks you in… Also it shouldn't say Done,
it should say Bookmark." And of cards: "If you've got a wall of text, I'd
rather we keep half the wall of text and in the other half we put the clay
drawing."

- **The page stays while you type.** `FilingDock` no longer swaps the screen
  for a one-line readout. Subtopics, Tags, Title, Note and Side quest stay in
  the scroll view and stay live: a chip can be tapped and another field opened
  without closing the keyboard. Only the wheel folds away; a readout line
  stands in for it. The field being typed in is still drawn in the bottom
  inset, on the keyboard, which is why the dock exists (1.4's field behind the
  keyboard).
- **The final button is not on screen while the keyboard is up**, and every
  docked field has the same "Close keyboard" control. On an iPhone "Done" over
  a keyboard means "finish typing"; ours finished the bookmark.
- **The final button says "Bookmark"** for a new bookmark (Add sheet, share
  sheet). "Edit save" keeps "Done".
- **No picture: half the topic's clay drawing, half the post's words.** This
  replaces 27's all-words card, on the owner's word. A words card whose title
  would only repeat the author shows no title line and gives the room to the
  words.
- **Two faults found by wiping the simulator before testing.** A title with a
  line break (every text post's stored `Name on X: "…"`) made the title field
  rewrite the title and close the moment it opened: any line break was read as
  Return. And typing a new title for such a post dropped the post's words,
  which lived only in that title. A title the app made from the post is now
  never offered as the person's own: the field opens empty ("Add your own
  title"), and the words are kept in the post's text. A topic made while the
  search keyboard was up was left behind the keyboard; the list now drops the
  keyboard and scrolls to it.

## When the AI goes down, the owner is told (fix/ai-failure-alert)

The OpenRouter key expired on 6 December 2026 and every AI feature fell back
quietly for three weeks. Falling back is still right for the person saving a
link. Now a failure that won't mend itself also emails the owner, from the two
places that call a model, through `notify` (`_shared/ai-alert.mjs`):
- the key is refused or missing, credit has run out, the model is gone, the
  request is rejected, or an answer is cut off by our own token limit;
- at most one email a day for each cause (a Resend idempotency key);
- rate limits and server errors (429, 5xx) pass by themselves and don't email;
- the email holds the feature, cause and status, never a link or a person.

**The model is Claude Sonnet 5.6**, at the same price as Sonnet 5. It always
thinks first and that counts towards `max_tokens`, so requests ask for low
effort and get 2,000 tokens of room on top of the answer. `temperature` is
gone, because the model doesn't take it.

**Topic drawings use `openai/gpt-image-2.6-flare`.** They had a second fault:
OpenRouter had dropped `gpt-image-1`, and drawings were failing with 404 on
4 December, two days before the key expired. Same master image and prompt; the
first few drawings need the owner's eye.

**PostHog sees the cost of AI calls, never their content.** OpenRouter's
broadcast sends each call to the shared PostHog project as `$ai_generation`.
The destination must stay in Privacy Mode (no input, no output) and be limited
to the bookmarker key, because docs/privacy.html promises both the first and
that no person is attached. Chat calls carry `trace_name` (the feature) and
`metadata_app = bookmarker`.

## TikToks are read from TikTok's page (feat/tiktok-names)

By 27 December 2026 TikTok's oEmbed had stopped giving the caption, creator and
cover: only a player to embed. Every TikTok kept a name made from its link code
("@ZS1abc on TikTok"), had no words to sort by, and stayed unfiled.
- The public page still holds the post as JSON, about 400 KB in, so TikTok links
  alone get a 1 MB read (`_shared/tiktok-post.mjs`, `parseTikTokPage`). Same
  honest User-Agent, no sign-in. It is undocumented and can change; then the
  address a share link lands on still names the creator.
- The post is used only when its id is the one in the address, and TikTok's page
  title ("TikTok - Make Your Day") is never a save's name.
- On the web, a save with no topic that gains words in the background is now sent
  to the categoriser once, as the phone already did. It stays a guess.
- No new "pick a topic" prompt: the sort card already asks about what is left.
- Migration 0023 edits one line of the installed function, because the live
  database runs 0016's version: 0021 is still an optional, unapplied step.

## A side quest is something that ends (feat/1.5.1-find-and-file)

People did not know when to make a side quest and when to make a topic. "A goal
you're collecting for" did not help, because "eat healthier" is a goal and is
really a topic. The test is now whether it ends: a teething baby, a house move,
a 10k. Every place that offers a side quest says so, in the same words on both
the phone and the web, and every ready-made example is something that finishes.
The New subtopic box also opens empty: the text in the topic search is how a
person found the topic, not a name for something under it.

## The Tags row is short; the library is one tap away (feat/1.5.1-tags)

The row listed every tag in the library after the likely ones, so a real
library made a row hundreds of chips long and "Show all" a wall of them.
- The row is now `FilingOrder.shortTagRail`: every tag that is on, the ones
  about this post, then recent ones in this topic, up to ten that are off.
  Anything already shown stays, so a chip never goes from under a finger.
- Typing completes from the whole library, and offers "Add" only when the tag
  isn't there.
- The chevron opens "All tags" (`TagLibraryList`): A–Z with a letter strip and
  a search, over the screen rather than as a sheet, so the share sheet has it
  too. Its button says "Done with tags": "Bookmark" there read as if looking
  for a tag would save something.
- The share sheet knows the 1,500 most-used tags (`FilingSnapshot`), as before.
- The web has the same rule from the same fixture, and its "All tags" link now
  shows on phones too.

## Search understands dates, combinations and what matters most (feat/1.5.1-search)

People could not find things again: a month matched nothing, results came
newest first however weak the match, and tapping the Library's search landed on
Browse with its Topics / Sources / Side quests controls, as if it had missed.
- **Every word has to fit, and a word can be a date.** "recipes december",
  "12 dec", "teething last week". The date is the day it was saved or the
  note's date. A date word also still means itself ("march"), and a short month
  needs a number beside it, or "mar" on the way to "marketing" would be March.
- **Dates are not in `searchBlob`.** It is stored, so that would need a
  migration and would freeze a time zone.
- **Best match first:** a topic, subtopic or tag of that name, then the title,
  then parts of either, then the note; newest first among equals.
- **Search is its own state of Browse**, titled Search, from the tap until
  Cancel, with examples from the person's own library before they type. Cancel
  goes back to the Library when that is where it started.
- Both platforms answer to `Scripts/fixtures/search_cases.json`. English month
  names only, for now.

## The tour ends in a first save (feat/1.5.1-onboarding)

Four pages, in the order the app is used: what it is, how to save (Share, then
bookmarker), how to find it again, and "Save your first one now". The last page
used to ask for a colour and interests, then drop people into an empty Library.
The colour is in You. Interests only reordered Browse; people who chose some
keep them, and nobody is asked any more. "Paste a link" opens the Add sheet once
the tour is gone, and "I'll do it later" opens the Library. The clipboard is not
read by itself, because iOS would put up a permission prompt nobody asked for.

## The iPhone app counts what is used (feat/app-analytics)

The owner, 31 December 2026: "I would like more analytics so we can see what
people are doing on the app." Until now the app sent nothing, and the privacy
page, the App Store description and the privacy label said so. All three change
with the first version that carries this.

- **No SDK.** `Core/UsageEvent` (what), `Core/Usage` (the queue and the
  switch) and `App/UsageUpload` (PostHog's public batch endpoint, `URLSession`).
  An SDK collects device details and builds profiles unless told not to, and
  would be the app's first third-party code.
- **Content can't be in an event, by type.** Events are built only by the
  factories in `UsageEvent`, and none takes free text: a yes/no, a range, or a
  case of a closed list. Topics people made are "custom".
- **Seven built-in topics are sent as "private"** (health, mental health,
  pregnancy and baby, beliefs, relationships, news and politics, money). Next
  to an install number they are a fact about a person, of the kind Apple calls
  Sensitive Info. The cost: we can't see how well those seven are guessed.
- **A random install number, and no more.** Turning the switch off deletes it.
  Never an account id, so the phone and the website cannot be joined up, and we
  accept that one person on both counts twice. No person profile, no
  geolocation, and `$ip` is sent as 0.0.0.0, because PostHog records the
  sender's address when an event names none.
- **On unless turned off**, with a switch in You › Privacy.
- **The share sheet writes, the app sends.** The extension lives for seconds
  under a memory cap, so it leaves each event as a small file in the App Group,
  as it does a save. Someone who shares and never opens the app is therefore
  invisible until they do; the events keep their own times.
- **`bork_added` for a share comes from the inbox drain**, at the time it was
  shared, because only the app knows whether it was new, first or over the
  limit. Which app was shared from is the link's platform: iOS does not tell
  an extension who opened it.
- **The queue holds 500**, oldest dropped first. A batch refused outright (4xx)
  is dropped, or it would block the rest for good.
- **Never from a debug build or a simulator.** TestFlight and App Review do
  send, marked `channel: test`.
- **Names are the website's where the action is the same**, including "bork"
  ones, and every event has `app: bookmarker-ios` because the project is
  shared. Counts use new names (`library_range`): the website sends numbers,
  and PostHog gives a property one type. A tap on a plan is `pro_plan_tapped`,
  not `pro_plan_chosen`, which bookmarker.lol/pro sends for the same tap.

Supersedes "The app sends nothing; the website counts" under bookmarker Pro.
