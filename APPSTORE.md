# App Store Connect — copy-paste

Every field below is filled in and ready. Nothing here claims a feature that
isn't in the build — a reviewer opens the app and checks, and an unbackable
claim is the most common avoidable rejection.

---

## The version after 1.5.1: usage data, do these together

That version is the first to send usage data (DECISIONS.md, "The iPhone app
counts what is used"). None of this applies to 1.5.1, which sends nothing.

1. **The website first.** `docs/privacy.html` must be live before the build is
   submitted. It is once the pull request is merged.
2. **App Privacy**: change it as written under "App Privacy" below. The label is
   per app, not per version: publish it when that version goes live, and no
   later than that. Publishing early only over-declares.
3. **Description**: the line `No ads. No tracking. No analytics.` must go. The
   new ending of that paragraph is in "Description" below.
4. **App Review notes**: add PostHog to EXTERNAL SERVICES, as below.
5. **What's New**: say it plainly, because earlier versions promised the
   opposite:
```
- The app now counts which features get used, so we know what to fix. It never sends what you save, write or search for, or who you are. To turn it off: You, then Share usage data.
```

---

## 1.5.1: paste these into the new version

Name stays `Bookmarker: Save Links & Reels`.

**Subtitle** (29/30)
```
Bookmark & search saved posts
```

**Keywords** (94/100)
```
instagram,tiktok,youtube,twitter,organizer,collection,favorites,read,later,import,video,shorts
```
*("bookmark" and "search" now sit in the subtitle. "video" replaces "videos",
which left the subtitle; "ai" and "folder" went to make room.)*

**Description**: one change. Replace the heading `SAVE FROM ANYWHERE, IN ONE TAP`
and its first two sentences with:
```
SAVE FROM ANYWHERE, IN TWO TAPS
Tap Share in Instagram, X, TikTok, YouTube or any other app and pick bookmarker, then press Bookmark.
```
*(1.5's share sheet waits for you to press Bookmark, and the promotional text
already says two taps.)*

**What's New in 1.5.1**
```
Finding things again is much easier.

- Search by topic, tag, any word or date, and mix them: try "recipes december" or "last week". The best matches come first.
- Tags: you now see the ten or so that fit, with autocomplete as you type and a full A to Z list.
- TikToks keep their real caption, creator and picture, so they sort themselves properly.
- Side quests are explained: use one for something with an end, like a teething baby, a house move or a 10k.
- A new first-run guide that ends with your first save.
- "Sign in" always opens Sign in, and you can send yourself a new code.
```

**Also due:** App Information, Age Rating: answer **No** to Shared Location and
to Dating and Relationships, before 15 Jan 2027.

---

## App Information

**Metadata that only moves with a build.** Name, Subtitle and Keywords are
*version* metadata: you can type them in any time, but they go live only when a
new version is approved. The values below ship with **1.0.1** — paste them into
the 1.0.1 record before you submit, not into the live 1.0 one. Promotional Text
and the URLs are the exceptions and can be changed on a live version any day.
Until 1.0.1 is approved the store keeps showing the 1.0 subtitle,
`All your links, organized well`.

**Name** (30 char max)
```
Bookmarker: Save Links & Reels
```
*(30/30. The searchable half of the listing: "Bookmarker" is the brand,
"Save Links & Reels" is what someone actually types. In-app and in prose the
product stays lowercase **bookmarker** — the App Store name is the only place it
carries a capital, because Apple title-cases the display anyway.)*

**Subtitle** (30 char max — this is the line under the name in search)
```
Organize saved posts & videos
```
*(29/30. Live 1.0 subtitle, until this one is approved: `All your links, organized well`.)*

**Category** · Primary: `Productivity` · Secondary: `Utilities`

**Support URL**
```
https://bookmarker.lol/
```

**Marketing URL**
```
https://bookmarker.lol/
```

**Privacy Policy URL**
```
https://bookmarker.lol/privacy
```
*(If HTTPS on bookmarker.lol isn't live yet when you fill this in, use
`https://jpwilson.github.io/borkmarkr/` and `…/privacy.html` — they keep
working and redirect once the domain is up. All three URLs can be edited
any time without a new build.)*

---

## Promotional Text (170 char max — editable any time without a new build)

```
Import your Instagram, TikTok, X and YouTube saves and finally search them. Also on the web at bookmarker.lol.
```
*(110/170. Leads with the import, because that is the moment the app clicks, and
names the web app — which 1.0's promo text never mentioned.)*

---

## What's New in 1.5 (4,000 char max — release notes, per version)

```
Filing a bookmark is one screen now, and every bookmark shows what it says.

ONE SCREEN, NOTHING HIDDEN
After you save a link, one screen shows it all: the wheel of topics, Subtopics, Tags, Title, Note and Side quest. Nothing is tucked away and nothing closes by itself. Press Bookmark when you are finished.

A WHEEL YOU CAN SPIN
The wheel turns under your finger. It starts on our best guess, then your recent topics, then every topic A to Z.

TAGS YOU CAN FIND
Type a tag and press Return to add it. A tag that is on carries a tick. Every tag you have used is there to search.

CHANGE YOUR MIND LATER
Open any bookmark and tap Edit to change its topic, tags, title or note on the same screen. Undo puts everything back.

SEE WHAT YOU SAVED
A text post shows its own words and who wrote it, on its card and when you open it. Posts from X get their picture and date.

THE SHARE SHEET, TOO
Sharing from another app opens the same screen, and it waits for you.

ON THE WEB
bookmarker.lol has the same cards and the same filing, and a paste bar at the top of your library.

Ideas or bugs: the Help tab at bookmarker.lol reaches us.
```
*(1,129/4,000. Every line is in 1.5 (28). One screen: `FilingScreen` (the
Add sheet), `QuickFileShareView` (the share sheet) and "Edit save" draw the
wheel, Subtopics, Tags, Title, Note and Side quest; the one final button
(`FilingDoneBar`) says "Bookmark" for a new bookmark (`QuickFileCopy.bookmark`)
and "Done" in Edit save, and there is no timer on any of them. The wheel's
list is the guess, your recent topics, then every other topic A–Z
(`QuickFileWheel`, `QuickFileWheelList`). Return adds a tag
(`FilingOrder.tagEntry`); an on tag draws a ✓; the Tags search covers every
tag in the library (`FilingOrder.tagLibrary`). Edit is on the bookmark's
detail sheet and its toast's Undo restores everything Edit save changed. Text
posts: `SaveCard` and the detail sheet show the post's words and author, and a
post with no picture is half the topic's clay drawing, half its words; X posts
keep their picture and date (`PostContent.postedAt`). "It waits for you" holds
with "Ask where it goes after sharing" on, the default; turned off, the share
sheet keeps 1.4's one-tap exit. The web (docs/) has the same cards, the
"Bookmark" button and the Library's paste bar.)*

---

## What's New in 1.4 (4,000 char max — release notes, per version)

```
A calmer bookmarker, and every save filed in one tap.

A NEW LOOK
The Library puts your saves first, in a quieter grid of covers. Every topic has its own soft clay colour, and the tab bar stays put at the bottom of every screen.

ONE TAP TO FILE
Save a link with + or from any app's Share button and a dial comes up: the likeliest topics, with our best guess in the middle. One tap files it. Then pick a subtopic or add tags if you like, and press Done.

THE AI READS THE CAPTION
Signed in, the AI reads the post's caption and suggests a topic and subtopic. Your own habits count too: file a creator's posts somewhere and the next one goes there by itself.

SORT YOUR BORKS
Anything not filed yet, and any guess worth a second look, waits in Sort your borks: one card at a time, one tap each.

UNDO MEANS UNDO
Saved something by mistake? The Undo after saving now takes the whole save back, not just the topic.

THE WEB LIBRARY, REBUILT
bookmarker.lol now looks and works like the app: covers, topic colours, the same dial when you add a link, and keyboard shortcuts.

Ideas, bugs, or a format you want imported: the Help tab at bookmarker.lol reaches us.
```
*(1,155/4,000. 1.3 was never submitted, so 1.4 carries its notes: these cover
everything since 1.2, the version on the store, and the 1.3 block below is kept
only as history. Every line is in 1.4 (19). "Signed in" because the AI needs an
account and answers within the 200-a-day quota; it reaches the dial while the
sheet is still up when it can, otherwise when the app next opens, so nothing
here promises "instantly". The Pro preview stays out for the same reason as in
1.3: nothing is on sale.)*

---

## What's New in 1.3 (4,000 char max — release notes, per version)

```
Every save now files itself in one more tap — or none at all.

ONE TAP TO FILE
Save a link with + or from any app's Share button and a dial comes up: the seven likeliest topics, with our best guess in the middle. Tap a topic to file it, then narrow it to a subtopic or add tags if you like, and press Done. Or just leave it, and it's filed under the guess.

THE AI READS THE POST
Signed in, every save gets a second opinion from the AI. It reads the caption, picks a topic and a subtopic, and moves the dial when it answers — you only tap if it's wrong. Your own habits count too: file a creator's posts somewhere and the next one goes there by itself.

SORT YOUR BORKS
Anything not filed yet, and any guess worth a second look, waits in Sort your borks: one card at a time, one tap each.

UNDO MEANS UNDO
Saved something by mistake? The Undo after saving now takes the whole save back, not just the topic.

THE WEB LIBRARY, REBUILT
bookmarker.lol now looks and works like the app: covers, topic colours, the same dial when you add a link, and keyboard shortcuts.

Ideas, bugs, or a format you want imported: the Help tab at bookmarker.lol reaches us.
```
*(Every line is in 1.3. "Signed in" because the AI needs an account, and it
answers within the 200-a-day quota; on a share, the answer reaches the dial
while the sheet is still up when bookmarker can ask from the share sheet, and
otherwise when the app next opens, so the notes promise "when it answers", not
"instantly". The Pro preview on the You tab is left out on purpose: Pro isn't
on sale, and listing it here would invite a reviewer to look for an in-app
purchase that doesn't exist.)*

---

## What's New in 1.1 (4,000 char max — release notes, per version)

```
Saving from other apps works again, you can share a handful of borks as one link, filing reads the whole post before it decides, and side quests explain themselves. Plus search where you were already looking, a Revisit tab, and topics of your own.

SAVING FROM OTHER APPS WORKS AGAIN
The share sheet used to open blank and never close. Now it saves in under a second, tells you it did, and gets out of the way. The You tab has a guide to putting bookmarker first in your share sheet (More → Edit → add to Favorites → drag it to the front); on X, tap Share, then Share via….

SHARE A HANDFUL OF BORKS AS ONE LINK
Pick any mix in your Library — three from Instagram, four from YouTube, one from X — or a whole topic, give it a name, and send the link. Whoever opens it sees just those, on a page that lets them save the lot in one tap, no account needed. Links can close themselves after a day or ten, and you can copy, turn off or delete any of them from Links you've shared. Tap a link a friend sends and save all of it.

FILING THAT READS THE POST, NOT THE HOOK
bookmarker now looks at the caption, the hashtags and who posted it before deciding where a save goes — and tells you how sure it is. "Sorted for you" only when it really is; "Our best guess — tap to change" when it isn't. Links shared from Instagram get filed once the page has been read, not left as "Not filed yet".

SIDE QUESTS THAT EXPLAIN THEMSELVES
A quest wears its topic's art — a Health quest gets the Health scene, not a map — and THE THREAD is written for you: what you're after, what the pile says, and three next steps you can add with a tap. "From this topic" pulls from nearby topics too, and a short guide walks you through naming a goal, pulling in borks and ticking things off.

YOUR OWN TOPICS, IMPOSSIBLE TO MISS
Fifty topics and six hundred subtopics still won't have the one you need. The picker opens with "Make your own topic", keeps a New topic button in reach however far you scroll, and turns a search that finds nothing into "Add topic" in one tap. Browse puts New topic first. Signed in, your topic gets a clay scene drawn for it. Subtopics are A–Z, your own sorted in among the built-in ones.

SEARCH IS AT THE TOP OF BROWSE
Type and the results replace the grid; clear it and your topics come back. Chips for Topics, Subtopics and Tags narrow it.

REVISIT
A new tab that answers one question: what should I look at again? What you saved this week, the ones you keep opening, things from a month ago, side quests with steps left — and SAVED, NEVER OPENED: everything you borked more than a week ago and have never once been back to. This one says the number out loud.

SORT BROWSE THE WAY YOU'RE LOOKING
Topics, Sources and Side quests each get Most borks, Most recent and A–Z, and each remembers its choice. A topic opens on a banner of its own clay scene.

PASTE, AND ALREADY IN YOUR LIBRARY
The paste card only turns up when there is actually a link on your clipboard, and it takes links copied as links — "Copy link" in Instagram and X now works. Paste something you already saved and the sheet says so, with where it is filed and when.

SHARING A TOPIC IS WORTH SENDING NOW
The ten most recent, titles only, with short tappable links — or a picture built for a story or a group chat.

20 SAVES WITHOUT AN ACCOUNT
Your first twenty borks work with no account. Past twenty, saving asks you to sign up: it's free, an email and a six-digit code, and the library is unlimited, backed up, and on the web. Share in at the limit and it's still saved, marked "Waiting" until you sign up or make room. Your borks are always private: never sold, never visible to anyone else unless you choose to share a collection. And the letter on your library is yours — or a plain silhouette until you sign in — not ours.

Ideas, bugs, or a format you want imported: the Help tab at bookmarker.lol reaches us.
```
*(1.1 ships as build 13, which folds in three fixes made after build 12 was
uploaded: the paste card, the "Already in your library" card and the topic
picker's order. There is no separate 1.1.1 — it is one submission, so these are
release notes for one version. Every line is in the build, and every line is
new since 1.0.1 — the version currently on the store. The "Only on this phone" and "Subtopics are now A–Z"
sections are the 1.0.2 notes below, which were written but never shipped; 1.1
is the first build that carries them to anyone. 1.0.1's own two items — the
full-library sync fix and the Rate/Share rows on You — are deliberately **not**
repeated here: they are already live, and listing a shipped fix as new is the
kind of small dishonesty that costs more than the line is worth.*

*Revisit computes from what is already on the device — `openCount` and
`lastOpenedAt` have been recorded since 1.0, so the tab has a history to show
on the day someone updates. Nothing is sent anywhere; see the `Revisit` note in
DECISIONS.md. Custom topic art needs a session, which is why that line says
"signed in": `TopicArt.fetchOutcome` returns nothing without one.)*

## What's New in 1.0.2 (4,000 char max — release notes, per version)

```
Two fixes, both about knowing where you are.

ONLY ON THIS PHONE
bookmarker works signed out and always will — saving is never gated behind an account. But nothing in the app said that a library saved that way lives on this phone and nowhere else, so people had no way to know they weren't backed up. Once you have a few borks the Library now says so plainly, with a Sign up button next to it, and the You tab leads with "Not signed in" instead of burying it. Signing up backs your borks up and puts them on the web at bookmarker.lol. Nothing else changes, and nothing gets locked.

SUBTOPICS ARE NOW A–Z
The subtopics under a topic — Fitness, Recipes, Cars — are in alphabetical order, with the ones you added yourself sorted in among the built-in ones rather than pushed to the end. Finding "Yoga" in a topic with forty subtopics no longer means reading all forty. Same order as the web app.

Ideas, bugs, or a format you want imported: the Help tab at bookmarker.lol reaches us.
```
*(Both lines are in the build. The nudge is a banner and a sheet at 5, 25 and
100 borks — never a modal on launch, and it goes away for good when you sign
in; see the `SignInNudge` note in DECISIONS.md.)*

---

## What's New in 1.0.1 (4,000 char max — release notes, per version)

```
Sync fixes, and two things the first version should have had.

SAVES THAT WOULDN'T SHOW UP ON THE OTHER DEVICE
If you use bookmarker on your phone and at bookmarker.lol, a bork saved in one place could stay invisible in the other — the phone was asking the server only for what changed since it last looked, and a save could arrive carrying a timestamp that had already gone by. The app now reads your whole library on every sync. Nothing was ever lost: it just wasn't being asked for, and it turns up on the next sync after you update.

RATE AND SHARE
Two new rows on the You tab. Rate bookmarker on the App Store, or send someone the link. If the app has found you something you'd forgotten you saved, a rating is genuinely how anybody else finds it.

SMALLER THINGS
The app now asks for a rating only after something has actually worked — an import finishing, or an old save turning up through Search — and never on launch, and at most once per version.

Ideas, bugs, or a format you want imported: the Help tab at bookmarker.lol reaches us.
```
*(Honest by construction: every line above is in the build. Nothing here claims
the friend feed, notifications, or anything else that isn't written yet.)*

---

## Description

```
You've saved thousands of things. The reel that finally explained mobility work. A thread on sleep supplements. A recipe you meant to cook, a car you meant to research, a place you meant to go. You know you saved them. You just can't find a single one.

That's because every app keeps your saves in its own pile — untitled, unsorted, unsearchable, and locked inside that app. Instagram doesn't know about YouTube. YouTube doesn't know about X. Your "saved" folders are where good things go to disappear.

bookmarker is the library that sits above all of them.

SAVE FROM ANYWHERE, IN ONE TAP
Tap Share in Instagram, X, TikTok, YouTube or any other app and pick bookmarker. Done. The title, the account and a thumbnail come along automatically. Or paste a link straight in.

IT FILES ITSELF
Every save lands in a topic and subtopic — Fitness › Mobility, Recipes › Meal prep, Cars › Detailing. Fifty topics, over six hundred subtopics, and room to add your own. It's a suggestion, not a sentence: change anything it gets wrong, or just search.

FIND IT AGAIN IN SECONDS
Search titles, tags, notes, people and links. A Related strip surfaces the saves that match what you meant, not just the words you typed. Browse by topic to see everything about running, from every app. Or by app, to see everything you kept from TikTok.

REMEMBER WHY YOU SAVED IT
Add a dated note to anything. bookmarker also keeps count of how many times you've gone back to it, so you can see what you actually use.

SIDE QUESTS
Training for a marathon? Choosing a car? Planning a trip? Group the saves that help, give the quest a name, and add a daily habit if it needs one. Your saves stop being a pile and start being a plan.

BRING THE THOUSANDS YOU ALREADY HAVE
Import your browser bookmarks, or your data export from X, Instagram, TikTok or YouTube. Years of saves become a sorted, searchable library in one step. That's the moment it clicks.

YOURS, AND ONLY YOURS
bookmarker stores links, not content — opening a save takes you to the original post, in the app it came from. Everything works offline and lives on your phone. No account needed for your first 20 saves; after that, sign up with just an email and no password for unlimited saves, backed up and on the web. Your bookmarks are always private — never sold, never visible to anyone else unless you choose to share a collection. No ads, and no tracking you across other apps. The app counts which features get used, never what you save, and you can turn that off.

Your saves were never the problem. Finding them was.
```

---

## Keywords (100 char max, comma separated, no spaces)

```
instagram,tiktok,youtube,shorts,manager,organizer,collections,library,read later,folders,import,tags
```
*(100/100. Words already in the app **Name** and **Subtitle** are indexed anyway,
so "bookmark", "save", "links", "reels", "posts", "videos" and "organize" are
deliberately not repeated here — repeating them wastes characters that source
names and intent words ("import", "read later", "collections") can use. Like the
name and subtitle, this only takes effect with 1.0.1.)*

---

## App Review Information

**Sign-in required?** → **Yes.** Apple's first review (28 Aug 2026, Guideline
2.1 "Information Needed") asked for a demo login, and from 1.1 there is a real
reason for one: a signed-out library holds twenty bookmarks, and an account makes
it unlimited. Everything a reviewer needs to test is reachable without signing
in — twenty saves can be tried before sign-in — but the demo account
exists and works.

- User name: `review@bookmarker.lol`
- Password: whatever you set when you created that user in Supabase
  (Authentication → Users → Add user → *Create new user*, email +
  password, **Auto Confirm User on**). Keep it in ASC and Supabase only.

The app recognises that one address (`Supabase.passwordAccounts`) and asks for
a password instead of emailing a code. Every other account stays on codes.
If a reviewer taps "Delete account" the user is gone — re-create it before the
next submission.

**Contact phone**: currently the Porkbun registrant number; swap if you'd
rather Apple call a different one.

**Notes** (paste the block below; keep it under 4,000 characters)
```
DEMO ACCOUNT
Use the sign-in details above (review@bookmarker.lol). You tab → Sign in → enter the email → the app asks for the password. This is the one address that uses a password: every other user receives a six-digit code by email, and a review address can't receive mail. Every feature can be tested signed out; tapping "Not now" works. The one thing an account changes is the number of saves: a signed-out library holds 20 bookmarks (free, no trial, no purchase), and signing up makes it unlimited and backs it up. There is no paid tier and nothing in the app costs money. The You tab's "bookmarker Pro" row (signed in), and a sheet that comes up once when a library reaches 100, 250 and 500 saves, are an interest check: no in-app purchases are configured and nothing is sold in the app or on the web. Each plan opens bookmarker.lol/pro in Safari, which says Pro isn't on sale yet and offers an optional email list; nothing limits saving. New in 1.5: after a save, one screen shows a wheel of topics, subtopics, tags, title and note; nothing closes by itself, and Bookmark finishes.

WHAT THE APP IS, AND FOR WHOM
bookmarker is a personal bookmark manager for people who save reels, threads, videos and articles across several apps and can't find them again. Users save links they chose — via the Share sheet or by pasting — into one library. Each save is filed under a topic, tagged, searchable, and can carry a note. "Side quests" group saves into a small to-do (recipes to cook, places to visit). Audience: general, rated 4+; typical users are adults who save a lot on social apps.

The app does NOT display, embed, host, reproduce or scrape platform content. It stores the URL plus the title and thumbnail from the page's own Open Graph metadata, and opening a save calls openURL to hand off to the original app or site. There is no feed, no content visible to other users, and no login to any third-party service.

HOW TO TEST
1. Tap + → paste any link (e.g. https://www.youtube.com/watch?v=dQw4w9WgXcQ). It saves and the filing screen opens: spin the wheel to change the topic if you like, then tap Bookmark.
2. Library shows the save. Tap it → "Watch on YouTube" (or "Open in …" / "Open original") hands off to the source.
3. Search: the field at the top of the Library or Browse; type a word from the title. Browse tab: topics.
4. Share extension (optional): Safari → Share → "bookmarker".
5. Account: You tab → Sign in → demo account → "Backed up" appears on the You card. (Sign up is the same flow for a new address: it creates the account from the emailed code.) "Sign out" and "Delete account" are on the same card. Delete account asks for confirmation, deletes the account and all server-side data, and signs out.

EXTERNAL SERVICES
- Supabase (auth, Postgres, Edge Functions): email-code sign-in and optional backup/sync of the user's own bookmarks.
- Resend: delivers the sign-in code emails from hello@bookmarker.lol.
- OpenRouter → Anthropic Claude: for a signed-in user's saves, the link's URL, title and the post's public caption/description (author, hashtags) are sent from our server to suggest a topic and subtopic; "Highlights" summarises up to 40 recent titles/topics. Signed-out users get on-device filing only. No API key ships in the app; calls are server-side and capped per user per day.
- Link previews are fetched directly from the saved page (its Open Graph tags).
- PostHog (versions after 1.5.1): counts of which features are used, sent over HTTPS with no SDK. No content, no account details, a random per-install number, no advertising identifier. Off switch: You → Share usage data.
- Website and privacy policy: https://bookmarker.lol (GitHub Pages).

DEVICES TESTED
iPhone 17 Pro Max on iOS 27.2 (physical device); iPhone 17 Pro Max, 17 Pro and 16e simulators, Xcode 27.2.

REGIONS
Identical features and content in every region. Not a regulated industry. No protected third-party material: users save links to content they chose, and the app links out to it.

PERMISSIONS
None requested — no location, contacts, camera, photos, tracking or notifications. The only system UI is the iOS Share sheet.
```

**Contact** — your name, phone, and `jeanpaulwilson@gmail.com`

---

## App Privacy ("nutrition label")

**Do you collect data from this app?** → **Yes**

**Contact Info → Email Address**
- Collected: Yes
- Linked to the user: **Yes**
- Used for tracking: **No**
- Purpose: **App Functionality** only

**User Content → Other User Content** (the links people save)
- Collected: Yes
- Linked to the user: **Yes**
- Used for tracking: **No**
- Purpose: **App Functionality** only

**Usage Data → Product Interaction** (from the version after 1.5.1)
- Collected: Yes
- Purpose: **Analytics** only
- Linked to the user: **No**
- Used for tracking: **No**

**Identifiers → Device ID** (from the version after 1.5.1)
- Collected: Yes
- Purpose: **Analytics** only
- Linked to the user: **No**
- Used for tracking: **No**

*(The clicks: App Privacy → Edit next to Data Types → tick **Product
Interaction** under Usage Data and **Device ID** under Identifiers → Save. Then,
for each: "Analytics" → Next → "No, … not linked to the user's identity" → "No,
… not used for tracking" → Save. Then **Publish**.)*

Why those two. Product Interaction is Apple's name for taps and launches. The
random install number is ours and not the phone's, so "Device ID" is the
cautious reading: Apple's definition is "the device's advertising identifier,
or other device-level ID", and it has no type for an install number. "Not
linked" is true only while nobody joins that number to an account, so the app
must never send an account id or email with these events, and PostHog's
`identify` must never be called for it.

Still **No**: Search History (that a search happened is sent, never the words),
Browsing History, and Sensitive Info (topics such as health or beliefs go out
only as "private").

### Automatic filing & highlights — already covered above

The AI features send a signed-in user's link URL/title (filing) or recent
titles, topics and tags (highlights) to a language model via our own server.
The model is Anthropic's Claude, reached through OpenRouter. That's **User
Content, used for App Functionality**, which is exactly what's already ticked —
OpenRouter and Anthropic are service providers acting on our behalf, not
parties we share data *with* in Apple's sense, and none of it is used for
tracking or advertising. So there is nothing extra to tick here.

It does need to be in the privacy policy, and it is: see "Automatic filing" and
"Library highlights" at `docs/privacy.html`.

### Sharing — what to declare, and when

**Today: nothing extra.** The only sharing in the build is iOS's own share
sheet — you tap Share and *you* send a link or a plain-text list somewhere.
That's the user acting through the system, not the app collecting or
transmitting anything, and Apple doesn't ask you to declare it.

**When the friend feed ships, this changes** and both this label and the
privacy policy must be updated on the same day:
- User Content stays *Linked to the user*, but you must also tick that it is
  **shared with other users**.
- The policy needs a paragraph: which links become visible, to whom, that it
  only ever happens when the owner explicitly grants access, and how to revoke.

Worth being precise about what's shared even then: **the link and its title,
not the post**. Someone opening a shared collection gets a list of links that
take them to Instagram or YouTube. No content of anyone's is copied, stored or
republished — which is exactly why this stays a low-risk feature.

**Everything else** → Not Collected. Specifically say **No** to:
User ID, Advertising Data, Other Usage Data, Diagnostics, Location, Contacts,
Browsing History, Search History, Purchases, Financial Info, Health, Sensitive Info.

**Tracking** → **No**, the app does not track users. (There is no ad SDK, no
analytics SDK, and no third-party SDK of any kind — the app uses only Apple
frameworks. Counting our own app's use is not tracking in Apple's sense: that
means joining it to other companies' data, or passing it to a data broker.)

---

## Age Rating

All content questions → **None**. Expected rating **4+**.

The questionnaire asks about *unrestricted web access*. Answer **No**: it means
browsing the web *inside* the app (a web view), and bookmarker has none — it
hands every link to iOS with `openURL`. Answering Yes is what pushes the rating
to 16+ under Apple's 2025 scheme. Set 2026-08-27: 4+.

**Digital Services Act (EU):** App Information → App Store Regulations &
Permits → Digital Services Act → Set Up. Apple needs a trader/non-trader
declaration before the app can be sold in the EU. It's an account-level legal
statement, so JP does it himself.

---

## Before you submit — the things only you can do

Supabase project: **bookmarker** (`pcjuxnhqxyfvgagnblzv`) in the
**JPGauntletProjects** organization — not the org that holds EVLineup/OFS.
Dashboard: https://supabase.com/dashboard/project/pcjuxnhqxyfvgagnblzv

**Order:** 3 (SMTP — Supabase locks template editing until custom SMTP is on)
→ 1 → 2 → App Store Connect → Archive → Submit with *manual release*. 4 is
optional. Templates: run `python3 Scripts/gen_email_templates.py` and paste
from `supabase/templates/`, or use the copy page linked in the README of that
folder.

**1. Email templates — REQUIRED (2 minutes)**

The app asks for a six-digit code, but Supabase's default templates send a
*link*. A real user gets an email they can't use. Fix:
Authentication → Emails → Templates. Replace the body of BOTH
**Confirm sign up** and **Magic Link** with `supabase/templates/confirm-signup.html`
and `supabase/templates/magic-link.html` (generated by
`Scripts/gen_email_templates.py`; the other four templates are there too).
Subject for both: `Your bookmarker code`

**2. Site URL (1 minute)**

Authentication → URL Configuration → Site URL:
```
https://bookmarker.lol
```
The default is `http://localhost:3000` and it leaks into any link Supabase
generates.

**3. Custom SMTP — REQUIRED before *release*, not before *submission***

Supabase's built-in mailer is dev-only: it refuses to deliver to addresses
outside your Supabase team and is capped at a couple of emails per hour. The
reviewer never hits this (the review notes say no account is needed), but the first
real user would. Needs a domain you own:

1. Domain: **bookmarker.lol** (bought 25 Aug 2026 at Porkbun; bkmrkr.lol
   forwards to it).
2. Resend (resend.com, free tier 3,000 emails/month) → Domains → add
   `bookmarker.lol` → add the DNS records it shows at Porkbun → "Verified".
3. Resend → API Keys → create one (sending only).
4. Supabase → Authentication → SMTP Settings → enable custom SMTP:
   - Sender email: `hello@bookmarker.lol` · Sender name: `bookmarker`
   - Host: `smtp.resend.com` · Port: `465` · Username: `resend`
   - Password: the Resend API key
5. Authentication → Rate Limits → raise "emails per hour" from 30 to
   something sane for launch (e.g. 300).
6. Sign out in the app and sign in with an address that is NOT your Supabase
   login to prove it end-to-end.

In App Store Connect choose **"Manually release this version"** so approval
doesn't put the app live before this is done.

**4. OpenRouter API key** (optional — the app ships fine without it)

All three AI functions (categorize, insights, name-quest) are dark until the
key is set. Edge Functions → Secrets, or:
```
supabase secrets set OPENROUTER_API_KEY=sk-or-...
```
Get the key at openrouter.ai. It never leaves the server — do not put it in
`Config.xcconfig`, the app, or the repo. Until it's set, every save falls back
to on-device filing, which is what signed-out users get anyway.

**5. Review sign-in** — nothing to configure. Supabase has no test codes for
email (only for SMS), so the review notes simply say no account is required,
which is true: every feature works signed out and the reviewer can tap
"Not now".

**6. Submission day**

The free tier auto-pauses the project after about a week idle. Before you
archive, open the dashboard and confirm the project says ACTIVE (it does as of
25 Aug 2026); if paused, Restore and wait ~2 minutes.

---

## Screenshots

App Store Connect has one slot per iPhone display class (Previews and
Screenshots → **View All Sizes in Media Manager**). Each takes its own folder,
ready to upload as-is: no resizing.

| App Store Connect slot | Set | Pixels | Folder | Needed? |
|---|---|---|---|---|
| iPhone with Dynamic Island (large display) | 6.9" | 1320 × 2868 | `Marketing/screenshots/` | yes |
| iPhone with Dynamic Island (medium display) | 6.1"/6.3" | 1206 × 2622 | `Marketing/screenshots-6.3/` | **yes, required** |
| iPhone with Face ID (large display) | 6.5" | 1284 × 2778 | `Marketing/screenshots-6.5/` | optional |

**File names say the size**, so a set can't land in the wrong slot unnoticed:
the 6.9" files are plain (`01-library.png` — the website and docs refer to
them), the others carry it (`01-library-6.3in.png`, `01-library-6.5in.png`).
The 6.3" and 6.5" sets are the 6.9" panels scaled to cover the smaller canvas
and trimmed evenly by a few pixels; `make_screenshots.py` writes all three.

1.5 (like 1.4) is a set of five, in this order — `01-library.png`, `02-dial.png`,
`03-scoped.png`, `04-import.png`, `05-topic.png` (with the size suffix in the
other two folders): the Library, the 1.5 filing screen (wheel, Subtopics, Tags, Bookmark), a scoped search
showing results, Import, and a topic page opened on its art. That
is the order and the captions the ASO proposal at the end of this file suggests;
its fifth frame (the web library) isn't a simulator capture, so the topic page
stands in. The panels are 1.4's clay grounds with ink type in the app's own
fonts.

They are *designed* screenshots — a real capture of the app inside a phone
frame on a coloured panel with a headline — which is what nearly every top
listing does and is allowed, because the UI shown is genuine. Apple's rule is
that the screenshots show the app as it actually is; it is not that they must
be raw captures.

**To regenerate after a UI change**, run `bash Scripts/refresh_screenshots.sh`.
It builds for the iPhone 17 Pro Max simulator, seeds demo data, sets 9:41 and
captures to `Marketing/captures/`, composes these panels (needs Pillow), and
rebuilds the website's screenshots in `docs/img/`. Screens that show creators'
thumbnails are also captured as `-neutral` twins with clay covers. The store
panels use those (`NEUTRAL=1`), so no creator's thumbnail is in the listing;
the website shows the thumbnails only as motion over the clay covers.

The captures use a DEBUG-only seed (`-seed` launch argument), so nothing
personal is ever on screen. The panel headlines live at the top of
`make_screenshots.py` if you want different copy; a headline too wide for the
panel now fails the script instead of running off the right edge.

Two things worth knowing before you re-run them:

- Every capture passes `-signedIn`, and the seed runs signed in. The seed is
  50 bookmarks, past the signed-out limit of 20, so **signed out** each screen
  carries "50 bookmarks on this phone — sign up to keep saving." True, and not the
  first frame a store listing wants.
- `shoot` sets the starting tab with `simctl spawn … defaults write`, which
  writes the simulator's *global* preferences, not the app's sandboxed ones.
  That works only because the app never writes its own `startingTab` — with one
  exception: a stored value of `search` (from a 1.0.x phone) is migrated to
  `browse` and written back into the container, and from then on the container
  value shadows the global one and every capture comes out on the same screen.
  If the captures all look identical, uninstall the app and start again.
- Every seeded card carries a real cover (`DebugSeed.Cover`), and the seeded
  custom topic carries real art. `CoverImage`'s gradient and Browse's blank
  paper tile are correct, deliberate fallbacks in the app, and both photograph
  as missing images. The covers are fetched over the network at capture time,
  so the simulator has to be online, and `shoot` waits `SETTLE` seconds
  (default 3) after the screen is up for them to land. If a cover comes out
  half faded, raise it: `SETTLE=6 bash Scripts/capture_screenshots.sh`.

Two things that are supposed to look like that:
- The X and Threads cards have no cover. A text post has none in the real app
  either — it renders as the post itself, with the handle and the platform
  mark — so leave them alone.
- "Trail running" is the one topic tile that isn't bundled clay art. It is a
  topic the seeded user invented, and it carries the scene the `topic-art`
  function draws for a topic like it.

Three practical notes:
- Apple accepts as few as one, but 3–5 is normal. You can reorder them later.
- Upload in the numbered order — the first screenshot is most of the decision.
- If you change the Library layout, re-run both scripts before submitting; a
  screenshot that doesn't match the build is a legitimate rejection reason.

---

## PROPOSAL — ASO for 1.3 (not yet applied; owner to decide)

> **1.5:** the Subtitle and Keywords below are unchanged (they went in with
> 1.4); the Promotional Text and the description lines are rewritten for 1.5's
> filing screen, and every line below is true of 1.5 (28).
>
> **Applies to the 1.4 submission.** 1.3 was never submitted, so paste the
> Subtitle and Keywords below into the **1.4** record, and use the 1.4 promo
> text on the day 1.4 is approved. Every line below is also true of 1.4 (19).

> Drafted 6 Nov 2026 on `growth/seo-quick-wins`. Nothing above this block has
> been changed. Every line is true of build 17 (1.3). Subtitle and Keywords
> only go live with a new version, so paste them into the **1.3** record
> before submitting; Promotional Text can change any day.

**Why change anything.** The live subtitle and keywords never say *bookmark*
or *search*, the two words closest to what people type ("bookmark manager",
"search saved posts", "save instagram posts"). "Bookmarker" is not guaranteed
to match "bookmark" in App Store search, so the earlier note that "bookmark" is
covered by the name is not safe to rely on. And 1.3's one-tap filing appears
nowhere in the copy a browser sees before tapping "more".

**Subtitle** (30 max)
```
Bookmark & search saved posts
```
*(29/30. Adds "bookmark" and "search"; keeps "saved posts". "Organize" moves
to the keyword field as "organizer". Fallback if you would rather keep
"organize" visible: `Organize & search saved posts` (29), and then swap
"organizer" for "bookmark" in the keywords.)*

**Keywords** (100 max, comma separated, no spaces, nothing from the name or subtitle)
```
instagram,tiktok,youtube,twitter,organizer,collection,favorites,read,later,import,ai,folder,shorts
```
*(98/100. Dropped from the live field: "manager" (weak alone, and "bookmark
manager" now forms from subtitle + this), "library", "tags" and the space in
"read later" (Apple combines single words across fields, so "read,later" still
forms "read later"). Added: "favorites" (TikTok's own word for saves),
"collection" (Instagram's), "twitter" (still what most people type), "ai".
Platform names were already in the approved 1.0.1 field; if a reviewer ever
objects to them under guideline 2.3.7, replace them with
`social,feed,clips,saver` rather than arguing.)*

**Promotional Text** (170 max — can be changed today, no build needed)
```
New in 1.5: file a bookmark on one screen with a wheel of topics, and see a post's words on its card. Import your Instagram, TikTok, X and YouTube saves and search them.
```
*(169/170. Was, for 1.4 (166): `New in 1.4: every save files itself in one tap,
and the AI reads the caption to pick the topic. Import your Instagram, TikTok, X
and YouTube saves and search the lot.` "One tap" stopped being true with 1.5's
filing screen. Swap this in on the day 1.5 is approved, not before — until then
the live build has the 1.4 dial.)*

**Description — new first lines** (the only part most people read before "more")
```
Save any post from Instagram, TikTok, X or YouTube in one tap, then find it again in seconds.

bookmarker files every save into a topic for you: spin the wheel, or leave our best guess. Sign in and the AI reads the caption too. Import the thousands you've already saved, search them all, and open any one straight back in its app. Free on iPhone and at bookmarker.lol.
```
Then keep the existing description from "You've saved thousands of things."
onward, with the **IT FILES ITSELF** section replaced by:
```
IT FILES ITSELF, ON ONE SCREEN
The moment you save, one screen shows a wheel of topics that starts on our best guess, with Subtopics, Tags, Title and Note under it. Spin to pick another, or just leave it. Signed in, the AI reads the caption and suggests a topic and subtopic, and it learns where you file each creator. Anything still unfiled waits in Sort your bookmarks, one card at a time. Fifty topics, over six hundred subtopics, and room for your own.
```
*(Rewritten for 1.5: the filing screen's wheel replaced the dial, and the
triage screen is "Sort your bookmarks". Originally: every claim is in 1.3: Quick File dial, AI on every hand-made save when
signed in, creator memory (`FilingMemory`), Sort your borks.)*

**Screenshots (conversion, not ranking).** The first two screenshots are what
a searcher sees in the results list. Suggested order and captions:
1. "Every save. One library." — Library with Instagram, TikTok, X and YouTube cards.
2. "Filed on one screen." — the 1.5 filing screen: the wheel, Subtopics, Tags and the Bookmark button.
3. "Find anything you saved." — Search with a result.
4. "Bring the thousands you already have." — Import.
5. "Also at bookmarker.lol." — the web library.

**Campaign links.** To see which channel sends installs, generate links in
App Store Connect → App Analytics → Acquisition → Campaigns (it adds your
`pt=` provider token) with `ct=` set per channel (`ct=producthunt`,
`ct=reddit`, `ct=tiktok-ad`). The /get smart link currently sends iPhones to
the plain store URL; whether /get should forward `utm_campaign` as `ct` is a
decision for the owner, because it touches /get's redirect.

---

## After 1.4: what App Store Connect now asks for and offers (researched 25 Nov 2026)

Read from Apple's own pages on 25 Nov 2026 (links below). 1.4 (23) was
submitted that day with the 6.9" and 6.3" sets; nothing here blocked it.

### Deadlines

| By | What | For bookmarker |
| --- | --- | --- |
| 12 Jan 2027 (the banner says 15 Jan; Apple's news post says the 12th) | Age rating: two new declarations, **Shared Location** and **Dating and Relationships** | Both **No**. App Information → Age Rating → Edit. Five minutes. |
| 31 Jan 2027 | China mainland: every app available there must complete the **App Compliance** declarations (AI-generation services, and features needing a Security Assessment). A "Yes" needs a CAC-filed model's filing number and a passed assessment with a company seal. | Those filings are out of reach for an app that calls a US model from its own server. Either remove China mainland in Pricing and Availability, or answer "No", which is honest only if the AI features are switched off there. If nothing is done the app stays up everywhere else and becomes unavailable in China mainland. Whether topic suggestion counts as an "AI-generation service" is not addressed by Apple. |
| April 2027 | **iPhone Duo** screenshots become required for apps built with the iOS 27.1 SDK or later (this Mac builds with Xcode 27.2). Outer display 1398 × 2034, inner 2007 × 2853; whether both are needed was not found. | The panels are near-square there, so they need their own layout: run the app in the Duo simulator in both poses, then add a Duo capture and panel to `make_screenshots.py`. Uploading them earns a "made for iPhone Duo" badge. |

### Optional, worth doing

- **Product-page header** (a "creative asset" at the top of the page, for
  people on iOS 27 or later). Image: 21:9, 3840 × 1646 PNG, no alpha, key art
  inside the 1646 × 661 safe area at x 1097, y 493. Video: same frame, 5 to
  30 s, loops, muted by default. No prices, URLs, copyright symbols or other
  platforms' logos (guideline 2.3.14). It can be submitted by itself through
  **Asset Library** and published to a live version with no new build. Nothing
  we have fits (everything is 9:16): a static header from the clay art is two
  to four hours.
- **App previews.** 15 to 30 s, 886 × 1920, H.264, at most 30 fps, up to three
  per size. They must be screen captures of the app itself (guideline 2.3.4),
  so the two ad videos can't be used (animated graphics, 1080 × 1920). The
  outreach folder's `demo/DemoTour.swift` flow can be re-recorded on 1.4 with
  `-neutralCovers`: about a day. Previews ship with a version or a custom
  product page.
- **Search-result asset.** A 3:2 image or video (1920 × 1280 to 3840 × 2560)
  shown in search instead of the first screenshots. Low priority: test it with
  Product Page Optimization before trusting it.
- **Custom Product Pages** (up to 70, each can target keywords): wait until
  there is traffic to send to them.

### Sources

- Screenshot sizes and which slots are required: <https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications>
- Creative assets (header, search): <https://developer.apple.com/help/app-store-connect/reference/app-information/creative-assets-specifications>, <https://developer.apple.com/app-store/asset-best-practices/>
- Asset Library: <https://developer.apple.com/help/app-store-connect/manage-app-information/manage-your-app-store-assets>
- App previews: <https://developer.apple.com/help/app-store-connect/reference/app-information/app-preview-specifications>
- iPhone Duo: <https://developer.apple.com/iphone-duo/prepare/>, <https://developer.apple.com/news/?id=kkphp5qo>
- Age rating: <https://developer.apple.com/news/?id=yxkh08us>
- China mainland compliance: <https://developer.apple.com/help/app-store-connect/manage-compliance-information/view-china-mainland-compliance-information/>

