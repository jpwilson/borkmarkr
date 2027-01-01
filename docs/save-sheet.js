"use strict";
/* The save sheet: one component that opens a bookmark ("open" mode, step C1)
 * and files a new one ("new" mode, step C2). release/web-upscale DESIGN.md §5.
 * The post on the left (its picture, who wrote it, when, its words), the
 * filing on the right (docs/filing-panel.js, mounted section by section), one
 * Done. A touch chooses; only Done finishes; nothing closes by itself. Every
 * change is written as it is made (through host.write), and the closing toast
 * always offers Undo, which puts back every field this sheet changed.
 * Never builds HTML from a post's text: the post is drawn with text nodes and
 * safe anchors only. Pure helpers (linkify, dateLine, readMessage, …) are
 * tested in node by Scripts/test_save_sheet.mjs; the sheet itself by
 * Scripts/walk_save_sheet.mjs (headless Chrome over the fixture).
 *
 * ── API ──────────────────────────────────────────────────────────────────
 *
 *   SaveSheet.use(host)              what the page lends the sheet (below);
 *                                    index.html region `edit` calls it once.
 *   SaveSheet.open(row, { mode: "open", opener })
 *                                    opens the sheet on a row. `opener` is the
 *                                    element focus returns to (default: the
 *                                    focused element). Opening while open
 *                                    closes the first one as a dismiss.
 *   SaveSheet.open(row, { mode: "new", opener, createdHere, reading, retry,
 *                         panel, undo, onRemove, onClose })
 *                                    a link just saved (index.html region `add`).
 *                                    createdHere: this paste made the row (false
 *                                    for "Save again anyway"). reading: a promise
 *                                    of the row once the post is read (null: no
 *                                    read); the left pane shows its reading state
 *                                    until it settles, and after READ_WAIT (8 s)
 *                                    or a read that gave nothing, "X didn't share
 *                                    this post's text" with Open and Try again
 *                                    (retry() → a new promise). A read landing
 *                                    late still fills the pane. panel: extra
 *                                    FilingPanel options (the add flow's ranking,
 *                                    input, guesserTags). undo(): what the
 *                                    toast's Undo does instead of writing the
 *                                    fields back (a new save: remove it).
 *                                    onRemove(id): ⋯ › Remove this bookmark.
 *                                    onClose({ how, line, status, undo }): the
 *                                    sheet closed (the page's own bookkeeping).
 *   SaveSheet.close(how)             "done" (the Done button, ⌘Enter) or a
 *                                    dismiss: "x", "esc", "backdrop" (keep what
 *                                    is shown). "delete" closes with no toast.
 *   SaveSheet.isOpen()               → bool
 *   SaveSheet.current()              → { id, mode, panel, dialog } | null
 *                                    (for the page and the walk)
 *   SaveSheet.read()                 "Read the post again" on the open row.
 *
 * ── The seam: a mode ─────────────────────────────────────────────────────
 *
 *   SaveSheet.defineMode(name, spec) adds a mode; `open` is defined here and
 *   the add flow's `new` is the next one. A spec decides, given ctx (below):
 *     header(ctx)      → the header's line ("Saved from X"; new: "✓ Saved to
 *                        bookmarker")
 *     menu(ctx)        → the ⋯ items: [{ id, label, danger?, run(ctx) }]
 *     panel(ctx)       → options for FilingPanel.create on top of the host's
 *                        (host.panelOptions); at least { mode: "open"|"new" }
 *                        and, new mode, { createdHere }
 *     wheelOpen        → true: the wheel starts unfolded (new mode); false:
 *                        the readout and "Change topic" (open mode)
 *     reading(ctx)     → true: the left pane starts in its reading state
 *                        ("Reading the post on X…", shimmer lines); the mode
 *                        calls ctx.doneReading(row, message?) when the read is in
 *     finish(ctx, how) → the toast line; called once as the sheet closes with
 *                        "done" | "x" | "esc" | "backdrop". Open mode: the
 *                        panel's dismissed() line for every close, so a
 *                        guess the person only looked at, or whose tags or
 *                        note alone changed, stays the app's guess.
 *     toastAlways      → true: Done's toast shows even when nothing changed
 *     toastEvery       → true: every close but a delete toasts (new mode: the
 *                        save itself happened, so the toast always says where)
 *   ctx: { row (as shown now), mode, opts (what open() was given), panel,
 *          sheet (this API), host, setReading(bool), doneReading(row, message),
 *          message(text), rerender() }
 *
 * ── The host (index.html region `edit` builds it) ────────────────────────
 *
 *   row(id) → the stored row now          title(row) → the title the field shows
 *   panelOptions(row, mode) → FilingPanel options: input, ranking, memory,
 *     order, topics, topic, catalog, libraryTags, postTags, guesserTags,
 *     quests, questIDs, fallbackTitle, onNewSubtopic
 *   write(id, patch) the panel's onWrite patch (row columns, plus quest_ids):
 *     written through the app's own write path (commit / commitMission)
 *   topic(id) → { id, name, hue } | null    art(topic) → clay art URL
 *   palette(hue) → { tint, mid, deep }      glyph(platform) → icon HTML (ours)
 *   platformName(p) → "X"                    openLabel(p) → "Open on X"
 *   isBad(url) / rememberBad(url)            pictures that failed
 *   allTopics({ topicID, subtopic }, done)   the topic list; done({topic, sub}|null)
 *   newQuest(done)                           the quest dialog; done(newID|null)
 *   quests() → [{ id, title }]               the side quests now (after a new one)
 *   share(id), remove(id), copy(url) → Promise, opened(id)
 *   readAgain(id) → Promise<{ updated, failed, busy }>
 *   toast(msg, label, fn), track(name, props)
 *   openDialog(d), closeDialog(d)            the page's animated open/close
 *   toastEl() → the page's toast element (moved into the sheet while open,
 *     so a write error shows above the sheet)
 */
const SaveSheet = (() => {
  const PC = () => (typeof PostContent !== "undefined" ? PostContent
    : (typeof require === "function" ? require("./post-content.js").PostContent : null));
  const MON = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  const COMPASS = "/img/quests/compass.jpg";
  const DESKTOP = "(min-width: 900px)";
  const READ_WAIT = 8000;   // DESIGN §5: no answer in 8 s and the pane says so

  const COPY = Object.freeze({
    savedFrom: (p) => `Saved from ${p}`,
    savedNew: "✓ Saved to bookmarker",
    savedWaiting: "✓ Saved, waiting",
    waiting: "Waiting",
    removeNew: "Remove this bookmark",
    didntShare: (p, web) => `${p} didn't share this ${web ? "page's" : "post's"} text. The bookmark is saved.`,
    tryAgain: "Try again",
    share: "Share",
    more: "More actions",
    close: "Close",
    // The finishing button: Words.done in open mode, Words.bookmarkDone in new mode.
    done: () => (typeof Words === "object" && Words && Words.done) || "Done",
    bookmarkDone: () => (typeof Words === "object" && Words && Words.bookmarkDone) || "Bookmark",
    readAgain: "Read the post again",
    copyLink: "Copy link",
    copied: "Link copied.",
    copyFailed: "Couldn't copy. The link is on the Open button.",
    deleteBookmark: "Delete bookmark",
    notRead: "This post hasn't been read yet.",
    readNow: "Read it now",
    reading: (p) => `Reading the post on ${p}…`,
    readingPage: "Reading the page…",
    gotAll: "Got the post's words and picture.",
    gotWords: "Got the post's words.",
    gotPicture: "Got the post's picture.",
    cutX: "X shares only the start of long posts. The rest is on X.",
    noAnswer: (p) => `${p} didn't answer. Your bookmark is unchanged.`,
    busy: "Another read is running. Try again in a moment.",
    truncatedX: "X shares only the start of long posts.",
    truncated: "This is only the start of the post.",
    readRest: (p) => `Read the rest on ${p}\u00a0↗`,
    summaryAI: "✨ Summary by AI",
    quoted: "Quoted",
    showAll: "Show all",
    showLess: "Show less",
    yours: "Yours",
    titlePlaceholder: "Add your own title",
    playVideo: (p) => `Play the video on ${p}`,
    openPicture: (p) => `Open the post on ${p}`,
    posted: (d) => `Posted ${d}`,
    saved: (d) => `Saved ${d}`,
    undone: "Back as it was.",
  });

  /* ── Pure helpers (node-tested) ── */

  /* "28 Nov 2026" (posted: always the year) and "16 Dec" (saved: the year only when not this one). */
  function dayLabel(d, now, alwaysYear) {
    const sameYear = d.getFullYear() === new Date(now).getFullYear();
    return `${d.getDate()} ${MON[d.getMonth()]}${alwaysYear || !sameYear ? " " + d.getFullYear() : ""}`;
  }
  /* "Posted 28 Nov 2026 · Saved 16 Dec", either half alone, or "". */
  function dateLine(row, now = Date.now()) {
    const pc = PC();
    const parts = [];
    const posted = pc ? pc.postedAt(row, now) : null;
    if (posted) parts.push(COPY.posted(dayLabel(posted, now, true)));
    const savedMs = Date.parse(row && row.saved_at || "");
    if (Number.isFinite(savedMs)) parts.push(COPY.saved(dayLabel(new Date(savedMs), now, false)));
    return parts.join(" · ");
  }

  /* A post's text as pieces: { text } and { href, label } for its links. Only
     http(s) links become anchors; the label is the link without its scheme,
     cut at 36 characters. Trailing punctuation stays text. */
  const LINK = /\b(?:https?:\/\/|www\.)[^\s<>"]+/gi;
  function linkify(text) {
    const s = String(text ?? "");
    const out = [];
    let at = 0;
    for (const m of s.matchAll(LINK)) {
      let raw = m[0];
      const trail = /[).,;:!?'"’”…]+$/.exec(raw);
      if (trail) raw = raw.slice(0, -trail[0].length);
      if (!raw) continue;
      const href = /^www\./i.test(raw) ? `https://${raw}` : raw;
      let ok = false;
      try { const u = new URL(href); ok = u.protocol === "https:" || u.protocol === "http:"; } catch { ok = false; }
      if (!ok) continue;
      if (m.index > at) out.push({ text: s.slice(at, m.index) });
      const bare = raw.replace(/^https?:\/\//i, "").replace(/^www\./i, "");
      out.push({ href, label: bare.length > 36 ? bare.slice(0, 35) + "…" : bare });
      at = m.index + raw.length;
    }
    if (at < s.length) out.push({ text: s.slice(at) });
    return out;
  }

  /* What "Read the post again" says, from the row before, the row after and the queue's answer. */
  function readMessage(before, after, status, platformName = "X") {
    const pc = PC();
    if (status && status.busy) return COPY.busy;
    const w0 = pc ? pc.words(before || {}) : "", w1 = pc ? pc.words(after || {}) : "";
    const p0 = pc ? pc.picture(before || {}) : "", p1 = pc ? pc.picture(after || {}) : "";
    const gotWords = !!w1 && w1 !== w0, gotPic = !!p1 && p1 !== p0;
    if (!status || !status.updated || (!gotWords && !gotPic && !w1)) return COPY.noAnswer(platformName);
    if (w1 && pc && pc.isTruncated(w1) && (after.platform === "x")) return COPY.cutX;
    if (w1 && p1) return COPY.gotAll;
    if (w1) return COPY.gotWords;
    if (p1) return COPY.gotPicture;
    return COPY.noAnswer(platformName);
  }

  /* The fields a close wrote, as the row had them when the sheet opened: what Undo writes. */
  function undoPatch(original, touched, questIDs) {
    const out = {};
    for (const k of touched) {
      if (k === "quest_ids") out.quest_ids = (questIDs || []).slice();
      else if (k !== "tags_removed") out[k] = original[k] === undefined ? null : original[k];
    }
    return out;
  }

  /* A monogram for a name, handle or host. */
  const monogram = (s) => (String(s || "").replace(/^@/, "").trim().match(/[\p{L}\p{N}]/u) || ["•"])[0].toUpperCase();

  /* ── The page ── */
  let host = {
    row: () => null, title: (r) => (r && r.title) || "", panelOptions: () => ({}), write: () => {},
    topic: () => null, art: () => COMPASS, palette: () => ({ tint: "#ECE5D8", mid: "#B5A68A", deep: "#5A4E38" }),
    glyph: () => "", platformName: (p) => p || "Web", openLabel: () => "Open page",
    isBad: () => false, rememberBad: () => {}, waiting: () => false,
    allTopics: (_c, done) => done(null), newQuest: (done) => done(null), quests: () => [],
    share: () => {}, remove: () => {}, copy: (u) => navigator.clipboard.writeText(u), opened: () => {},
    readAgain: async () => ({ updated: 0, failed: 1 }),
    toast: () => {}, track: () => {},
    openDialog: (d) => d.showModal(), closeDialog: (d) => d.close(),
    toastEl: () => null,
  };
  function use(h) { host = { ...host, ...(h || {}) }; }

  const MODES = {};
  function defineMode(name, spec) { MODES[name] = { wheelOpen: false, toastAlways: true, toastEvery: false, reading: () => false, doneLabel: () => COPY.done(), ...spec }; }

  const platformOf = (row) => host.platformName(row.platform) || "the web";
  const hostOf = (row) => { const pc = PC(); return (pc && pc.host(row)) || ""; };
  const sourceName = (row) => (row.platform && row.platform !== "web" ? platformOf(row) : hostOf(row) || "the web");

  /* ── Open mode: the detail view ── */
  defineMode("open", {
    header: (ctx) => COPY.savedFrom(sourceName(ctx.row)) + (host.waiting(ctx.row) ? ` · ${COPY.waiting}` : ""),
    menu: (ctx) => [
      ...(ctx.narrow ? [{ id: "share", label: COPY.share, run: (c) => host.share(c.row.id) }] : []),
      { id: "read", label: COPY.readAgain, run: () => read() },
      { id: "copy", label: COPY.copyLink, run: (c) => copyLink(c) },
      { id: "delete", label: COPY.deleteBookmark, danger: true, run: (c) => { const id = c.row.id; close("delete"); host.remove(id); } },
    ],
    panel: () => ({ mode: "open" }),
    doneLabel: () => COPY.done(),
    wheelOpen: false,
    toastAlways: true,
    finish: (ctx) => ctx.panel.dismissed(),
  });

  /* ── New mode: a link just saved (the add flow) ──
     The wheel is open from the start, the post is read in the left pane, and
     every close says where it went with Undo (which removes a new save). Done
     makes the shown topic the person's; ✕, Esc and the backdrop keep an
     untouched guess as the app's guess. */
  defineMode("new", {
    header: (ctx) => (host.waiting(ctx.row) ? COPY.savedWaiting : COPY.savedNew),
    menu: (ctx) => [
      ...(ctx.narrow ? [{ id: "share", label: COPY.share, run: (c) => host.share(c.row.id) }] : []),
      { id: "copy", label: COPY.copyLink, run: (c) => copyLink(c) },
      { id: "remove", label: COPY.removeNew, danger: true, run: (c) => {
        const id = c.row.id, gone = c.opts.onRemove || host.remove;
        close("delete"); gone(id);
      } },
    ],
    panel: (ctx) => ({ mode: "new", createdHere: ctx.opts.createdHere !== false, ...(ctx.opts.panel || {}) }),
    doneLabel: () => COPY.bookmarkDone(),
    wheelOpen: true,
    reading: (ctx) => !!ctx.opts.reading,
    toastAlways: true,
    toastEvery: true,
    finish: (ctx, how) => (how === "done" ? ctx.panel.done() : ctx.panel.dismissed()),
  });

  /* ── State ── */
  let cur = null;

  /* ── DOM helpers: text nodes only ── */
  function el(tag, attrs, ...kids) {
    const n = document.createElement(tag);
    for (const [k, v] of Object.entries(attrs || {})) {
      if (v === null || v === undefined || v === false) continue;
      if (k === "class") n.className = v;
      else if (k === "text") n.textContent = v;
      else if (k.startsWith("on") && typeof v === "function") n.addEventListener(k.slice(2), v);
      else n.setAttribute(k, v === true ? "" : String(v));
    }
    for (const kid of kids.flat()) if (kid !== null && kid !== undefined && kid !== false) n.append(kid instanceof Node ? kid : document.createTextNode(String(kid)));
    return n;
  }
  const safeHref = (u) => { try { const x = new URL(u); return x.protocol === "https:" || x.protocol === "http:" ? x.href : null; } catch { return null; } };
  const extLink = (href, attrs, ...kids) => el("a", { href: safeHref(href), target: "_blank", rel: "noopener noreferrer", ...attrs }, ...kids);
  function badge(platform) {
    const b = el("span", { class: "pbadge ss-badge", "data-p": platform || "web", "aria-hidden": "true" });
    b.innerHTML = host.glyph(platform || "web");   // our own icon markup, never post text
    return b;
  }

  /* ── Build ── */
  function build(c) {
    const row = c.row;
    const d = el("dialog", { class: "ss", "aria-labelledby": "ss-h", "data-mode": c.mode, "data-id": row.id });
    const head = el("header", { class: "ss-head" });
    const h = el("h2", { id: "ss-h", class: "ss-h", tabindex: "-1" });
    const open = extLink(row.url, { class: "ss-btn ss-open" });
    const share = el("button", { type: "button", class: "ss-btn ss-share", text: COPY.share });
    const moreBtn = el("button", { type: "button", class: "ss-btn ss-icon ss-more", "aria-label": COPY.more, "aria-haspopup": "menu", "aria-expanded": "false" }, "⋯");
    const menu = el("div", { class: "ss-menu", role: "menu", hidden: true, "aria-label": COPY.more });
    const x = el("button", { type: "button", class: "ss-btn ss-icon ss-x", "aria-label": COPY.close }, "✕");
    head.append(el("span", { class: "ss-badge-slot" }), h, el("span", { class: "ss-sp" }), open, share,
      el("span", { class: "ss-menuwrap" }, moreBtn, menu), x);

    const left = el("div", { class: "ss-left" });
    const top = el("div", { class: "ss-top" });
    const text = el("div", { class: "ss-text" });
    // The person's own fields come after the post: "YOURS", Title, Note.
    const titleSlot = el("div", { class: "ss-slot ss-title-slot" });
    const noteSlot = el("div", { class: "ss-slot ss-note-slot" });
    const yours = el("div", { class: "ss-yours" }, el("p", { class: "ss-yours-h", "aria-hidden": "true", text: COPY.yours }), titleSlot, noteSlot);
    left.append(top, text, yours);

    // The filing: the topic (status, wheel, readout) as one block, then
    // Subtopics, Tags and, on a desktop, Side quest. From 1100 px with the
    // wheel showing, save-sheet.css sets the topic block beside the rest.
    const right = el("div", { class: "ss-right" });
    const filing = el("div", { class: "ss-filing" });
    const topicBox = el("div", { class: "ss-ftopic" });
    const slots = {};
    // The wheel sits above the readout when it is open from the start (new mode).
    const order = c.spec.wheelOpen ? ["status", "wheel", "readout"] : ["status", "readout", "wheel"];
    for (const name of order) topicBox.append(slots[name] = el("div", { class: `ss-slot ss-${name}-slot` }));
    filing.append(topicBox);
    for (const name of ["subtopics", "tags"]) filing.append(slots[name] = el("div", { class: `ss-slot ss-${name}-slot` }));
    const questSlot = el("div", { class: "ss-slot ss-quest-slot" });
    right.append(filing, questSlot);

    const body = el("div", { class: "ss-body" }, left, right);
    const msg = el("p", { class: "ss-msg", role: "status", "aria-live": "polite" });
    const done = el("button", { type: "button", class: "ss-done", text: c.spec.doneLabel() });
    const foot = el("footer", { class: "ss-foot" }, msg, done);
    d.append(head, body, foot);

    c.dlg = d;
    c.els = { head, h, open, share, moreBtn, menu, x, left, top, titleSlot, text, noteSlot, yours, right, filing, slots, questSlot, body, msg, done, foot };
  }

  /* ── The header ── */
  function paintHead(c) {
    const { h, open, share } = c.els;
    const slot = c.els.head.querySelector(".ss-badge-slot");
    slot.replaceChildren(badge(c.row.platform));
    h.textContent = c.spec.header(ctxOf(c));
    const href = safeHref(c.row.url);
    open.hidden = !href;
    if (href) open.href = href;
    open.textContent = `${host.openLabel(c.row.platform)} ↗`;
    share.hidden = false;
  }

  /* ── The left pane: the post ── */
  function authorRow(row) {
    const pc = PC();
    const a = pc ? pc.author(row) : { name: "", handle: "", avatar: "" };
    const name = a.name || (a.handle ? "" : hostOf(row)) || "";
    const t = host.topic(row.category_id);
    const pal = host.palette(t ? t.hue : null);
    const av = el("span", { class: "ss-av", "aria-hidden": "true", style: `--pt:${pal.tint};--pd:${pal.deep}` }, el("i", { text: monogram(a.name || a.handle || name) }));
    const avatarURL = a.avatar && !host.isBad(a.avatar) ? a.avatar : "";
    if (avatarURL) {
      const img = el("img", { src: avatarURL, alt: "", decoding: "async" });
      img.addEventListener("error", () => { host.rememberBad(avatarURL); img.remove(); });
      av.append(img);
    }
    const who = el("span", { class: "ss-who" });
    if (name) who.append(el("b", { class: "ss-name", text: name }));
    if (a.handle) who.append(el("span", { class: "ss-handle", text: `@${a.handle}` }));
    const date = dateLine(row);
    const meta = el("span", { class: "ss-when", text: date });
    if (!name && !a.handle && !date) return null;
    return el("div", { class: "ss-author ph-no-capture" }, av, el("span", { class: "ss-byline" }, who, date ? meta : null));
  }

  function cover(c, face) {
    const row = c.row, pc = PC();
    const src = pc.picture(row, { isBad: host.isBad });
    if (!src) return null;
    const p = platformOf(row);
    const label = face === "video" ? COPY.playVideo(p) : COPY.openPicture(p);
    const img = el("img", { src, alt: "", decoding: "async" });
    img.addEventListener("error", () => { host.rememberBad(src); renderLeft(c); });
    img.addEventListener("load", () => {
      const r = img.naturalWidth / Math.max(1, img.naturalHeight);
      if (r && r < 1) a.classList.add("is-tall");
    });
    const a = extLink(row.url, { class: `ss-cover${face === "video" ? " is-video" : ""}`, "aria-label": label }, img);
    a.addEventListener("click", () => host.opened(row.id));
    if (face === "video") {
      a.append(el("span", { class: "sc-play ss-play", "aria-hidden": "true" }));
      const s = Number(row.duration_seconds);
      if (s > 0) a.append(el("span", { class: "dur-chip ss-dur", text: `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, "0")}` }));
    }
    return a;
  }

  /* The words set by length, as the cards are: a short post fills the pane. */
  const wordsSize = (words) => (words.length <= 120 ? "is-short" : words.length <= 320 ? "is-mid" : "is-long");
  function wordsBlock(row, words) {
    const box = el("div", { class: `ss-words ph-no-capture ${wordsSize(words)}` });
    // Paragraphs (a blank line) half a line apart; a single line break stays one.
    for (const para of words.split(/\n\s*\n/)) {
      const p = el("p", { class: "ss-para" });
      for (const piece of linkify(para)) {
        if (piece.href) p.append(extLink(piece.href, { class: "ss-link" }, piece.label));
        else p.append(document.createTextNode(piece.text));
      }
      box.append(p);
    }
    return box;
  }

  /* The band's art: the topic the sheet shows now (the panel's), else the row's. */
  function bandArt(c) {
    let id = c.row.category_id;
    try { if (c.panel) id = c.panel.values().category_id; } catch { /* the row's */ }
    return host.art(host.topic(id)) || COMPASS;
  }
  function paintBand(c) {
    const img = c.els && c.els.top.querySelector(".ss-band img");
    const src = img && bandArt(c);
    if (img && img.getAttribute("src") !== src) img.src = src;
  }

  function renderLeft(c) {
    const row = c.row, pc = PC();
    const { top, text } = c.els;
    top.replaceChildren(); text.replaceChildren();
    if (c.reading) {
      const p = platformOf(row), social = !!row.platform && row.platform !== "web";
      top.append(el("div", { class: "ss-reading", role: "status", "aria-live": "polite" },
        el("div", { class: "ss-reading-h" }, badge(row.platform), el("span", { class: "ss-host", text: hostOf(row) })),
        el("p", { class: "ss-reading-line", text: social ? COPY.reading(p) : COPY.readingPage }),
        el("span", { class: "ss-shim", style: "width:92%" }), el("span", { class: "ss-shim", style: "width:78%" }), el("span", { class: "ss-shim", style: "width:54%" })));
      return;
    }
    if (c.readFailed) {
      // Nothing came back: say so, and the two ways forward. The bookmark is saved either way.
      const social = !!row.platform && row.platform !== "web";
      const href = safeHref(row.url);
      const openBtn = href ? extLink(row.url, { class: "ss-btn ss-failopen" }, `${host.openLabel(row.platform)} ↗`) : null;
      if (openBtn) openBtn.addEventListener("click", () => host.opened(row.id));
      const again = el("button", { type: "button", class: "ss-btn ss-retry", text: COPY.tryAgain, onclick: () => retryRead(c) });
      top.append(el("div", { class: "ss-reading is-failed", role: "status", "aria-live": "polite" },
        el("div", { class: "ss-reading-h" }, badge(row.platform), el("span", { class: "ss-host", text: hostOf(row) })),
        el("p", { class: "ss-reading-line", text: COPY.didntShare(social ? platformOf(row) : hostOf(row) || "The page", !social) }),
        el("div", { class: "ss-failrow" }, openBtn, again)));
      return;
    }
    const face = pc.face(row, { isBad: host.isBad });
    c.dlg.dataset.face = face;
    const cv = face === "picture" || face === "video" ? cover(c, face) : null;
    if (cv) top.append(cv);
    // No picture but words: the topic's clay art as a band above them, as the card has it.
    if (face === "words") {
      const art = el("img", { src: bandArt(c), alt: "", decoding: "async" });
      art.addEventListener("error", () => { if (!art.src.endsWith(COMPASS)) art.src = COMPASS; });
      top.append(el("div", { class: "ss-band", "aria-hidden": "true" }, art));
    }
    if (face === "bare") {
      const t = host.topic(row.category_id);
      const art = el("img", { src: host.art(t) || COMPASS, alt: "", class: "ss-bare-art" });
      art.addEventListener("error", () => { if (!art.src.endsWith(COMPASS)) art.src = COMPASS; }, { once: true });
      const pal = host.palette(t ? t.hue : null);
      top.append(el("div", { class: "ss-bare", style: `--pt:${pal.tint}` },
        el("span", { class: "ss-bare-medal" }, art),
        el("div", { class: "ss-bare-t" },
          el("span", { class: "ss-host", text: row.platform && row.platform !== "web" ? `Post on ${platformOf(row)}` : hostOf(row) || sourceName(row) }),
          el("p", { class: "ss-bare-line", text: COPY.notRead }),
          el("button", { type: "button", class: "ss-btn ss-readnow", text: COPY.readNow, onclick: () => read() }))));
    }
    const who = authorRow(row);
    if (who) top.append(who);

    // A stored AI summary, only when one exists.
    const summary = typeof row.summary === "string" ? row.summary.trim() : "";
    if (summary) text.append(el("div", { class: "ss-summary ph-no-capture" }, el("span", { class: "ss-summary-h", text: COPY.summaryAI }), el("p", { text: summary })));

    const words = face === "bare" ? "" : pc.words(row);
    if (words) {
      const w = wordsBlock(row, words);
      text.append(w);
      if (pc.isTruncated(words) && safeHref(row.url)) {
        const isX = row.platform === "x";
        const rest = extLink(row.url, { class: "ss-rest" }, COPY.readRest(platformOf(row)));
        rest.addEventListener("click", () => host.opened(row.id));
        text.append(el("p", { class: "ss-cut" }, `${isX ? COPY.truncatedX : COPY.truncated} `, rest));
      }
      // The words clamp (about 12 lines on a desktop, 8 at 390 px) with "Show all", which opens them in place.
      const more = el("button", { type: "button", class: "ss-showall", hidden: true, "aria-expanded": "false", text: COPY.showAll });
      more.addEventListener("click", () => {
        const open = w.classList.toggle("is-open");
        more.textContent = open ? COPY.showLess : COPY.showAll;
        more.setAttribute("aria-expanded", String(open));
      });
      text.append(more);
      requestAnimationFrame(() => { if (!c.dlg.isConnected) return; more.hidden = !(w.scrollHeight > w.clientHeight + 2) && !w.classList.contains("is-open"); });
    }
    const q = row.quoted;
    const quoted = typeof q === "string" ? q.trim() : q && typeof q === "object" ? String(q.title || q.text || "").trim() : "";
    if (quoted) {
      const qurl = q && typeof q === "object" ? safeHref(q.url) : null;
      const inner = qurl ? extLink(qurl, { class: "ss-quoted-t" }, quoted) : el("span", { class: "ss-quoted-t", text: quoted });
      text.append(el("div", { class: "ss-quoted ph-no-capture" }, el("span", { class: "ss-quoted-h", text: COPY.quoted }), inner));
    }
    if (c.readMsg) text.prepend(el("p", { class: "ss-readmsg", role: "status", text: c.readMsg }));
  }

  /* ── Layout ──
     ≥ 900 px, two panes: the post and Yours (Title, Note) on the left, the
     filing on the right with Side quest last inside it. From 1100 px the
     filing takes two thirds (save-sheet.css). Below 900 px, one column:
     the post, the filing, then Title, Note and Side quest. */
  function layout(c) {
    const narrow = !(typeof matchMedia === "function" && matchMedia(DESKTOP).matches);
    const changed = c.narrow !== narrow;
    c.narrow = narrow;
    const { left, yours, filing, questSlot } = c.els;
    if (narrow) { filing.after(yours); yours.after(questSlot); }
    else { left.append(yours); filing.append(questSlot); }
    c.dlg.classList.toggle("is-narrow", narrow);
    if (changed && c.els.text.childNodes.length) renderLeft(c);
  }

  /* ── Tab: the visual order (DESIGN §5 / plan-A §2d) ──
     Desktop reads the left pane, then the filing: header, the post, Title,
     Note, then status, wheel or readout, Subtopics, Tags, Side quest, Done.
     (Within the filing, its DOM order is the visual order in either layout.)
     A phone reads its one column top to bottom. */
  function zones(c) {
    const e = c.els;
    return c.narrow
      ? [e.head, e.top, e.text, e.filing, e.yours, e.questSlot, e.foot]
      : [e.head, e.top, e.text, e.yours, e.filing, e.foot];
  }
  const FOCUSABLE = "a[href], button, input, textarea, select, [tabindex]";
  function tabbables(c) {
    const out = [];
    for (const z of zones(c)) {
      for (const n of z.querySelectorAll(FOCUSABLE)) {
        if (n.disabled || n.tabIndex < 0 || n.closest("[hidden], .ss-menu") || !n.getClientRects().length) continue;
        out.push(n);
      }
    }
    return out;
  }
  function onTab(c, e) {
    const list = tabbables(c);
    if (!list.length) return;
    e.preventDefault();
    const at = list.indexOf(document.activeElement);
    let i;
    if (at < 0) {
      // On something not in the list (the heading, a section, a chip group): the next one after it in zone order.
      const zs = zones(c), here = document.activeElement, zi = (n) => zs.findIndex((z) => z.contains(n)), zh = zi(here);
      const follows = (n) => { const zn = zi(n); return zn > zh || (zn === zh && !!(here.compareDocumentPosition(n) & Node.DOCUMENT_POSITION_FOLLOWING)); };
      const after = zh < 0 ? -1 : list.findIndex(follows);
      i = e.shiftKey ? (after <= 0 ? list.length - 1 : after - 1) : (after < 0 ? 0 : after);
    } else i = (at + (e.shiftKey ? -1 : 1) + list.length) % list.length;
    list[i].focus();
  }

  /* ── The ⋯ menu ── */
  function openMenu(c, open = true) {
    const { menu, moreBtn } = c.els;
    if (!open) { menu.hidden = true; moreBtn.setAttribute("aria-expanded", "false"); return; }
    const items = c.spec.menu(ctxOf(c));
    menu.replaceChildren(...items.map((it) => el("button", {
      type: "button", role: "menuitem", tabindex: "-1", class: `ss-mi${it.danger ? " is-danger" : ""}`, "data-mi": it.id, text: it.label,
      onclick: (ev) => { ev.stopPropagation(); openMenu(c, false); moreBtn.focus(); it.run(ctxOf(c)); },
    })));
    menu.hidden = false;
    moreBtn.setAttribute("aria-expanded", "true");
    const first = menu.querySelector(".ss-mi");
    if (first) first.focus();
  }
  function menuKeys(c, e) {
    const items = [...c.els.menu.querySelectorAll(".ss-mi")];
    const i = items.indexOf(document.activeElement);
    if (e.key === "ArrowDown" || e.key === "ArrowUp") {
      e.preventDefault();
      const n = items.length;
      items[((i < 0 ? -1 : i) + (e.key === "ArrowDown" ? 1 : -1) + n) % n].focus();
    } else if (e.key === "Home" || e.key === "End") {
      e.preventDefault(); items[e.key === "Home" ? 0 : items.length - 1].focus();
    } else if (e.key === "Escape" || e.key === "Tab") {
      e.preventDefault(); e.stopPropagation();
      openMenu(c, false); c.els.moreBtn.focus();
    }
  }

  async function copyLink(c) {
    try { await host.copy(c.row.url); message(c, COPY.copied); }
    catch { message(c, COPY.copyFailed); }
  }
  function message(c, text) { if (c && c.els) c.els.msg.textContent = text || ""; }

  /* ── Read the post again ── */
  async function read() {
    const c = cur;
    if (!c || c.reading) return;
    const before = host.row(c.row.id) || c.row;
    c.readMsg = "";
    setReading(c, true);
    let status;
    try { status = await host.readAgain(c.row.id); } catch { status = { updated: 0, failed: 1 }; }
    if (cur !== c) return;
    const after = host.row(c.row.id) || before;
    doneReading(c, after, readMessage(before, after, status, sourceName(after)));
  }
  function setReading(c, on) { c.reading = !!on; if (on) c.readFailed = false; c.dlg.classList.toggle("is-reading", c.reading); renderLeft(c); }

  /* New mode: follow the add flow's read. The pane reads until the promise
     settles; after READ_WAIT, or when the read gave nothing to show, it says
     so. A read that lands after that still fills the pane. */
  function follow(c, promise) {
    const token = c.readToken = {};
    setReading(c, true);
    const timer = setTimeout(() => { if (cur === c && c.readToken === token && c.reading) failRead(c); }, READ_WAIT);
    Promise.resolve(promise).then((r) => r, () => null).then((got) => {
      clearTimeout(timer);
      if (cur !== c || c.readToken !== token) return;
      const row = got || host.row(c.row.id) || c.row;
      const pc = PC();
      if (!pc || pc.face(row, { isBad: host.isBad }) === "bare") { failRead(c, row); return; }
      const tin = c.els.titleSlot.querySelector("input");
      doneReading(c, row, "");
      c.dlg.classList.add("is-fresh");
      // An untouched title field follows the row (a web page's real title).
      if (tin && tin.value === c.shownTitle && document.activeElement !== tin) { c.shownTitle = host.title(row); tin.value = c.shownTitle; }
    });
  }
  function failRead(c, row) {
    if (row) c.row = row;
    c.reading = false; c.readFailed = true;
    c.dlg.classList.remove("is-reading");
    renderLeft(c);
  }
  function retryRead(c) {
    const next = c.opts.retry ? c.opts.retry() : null;
    if (next) follow(c, next);
  }
  function doneReading(c, row, msg) {
    if (row) c.row = row;
    c.readFailed = false;
    c.readMsg = msg || "";
    c.reading = false;
    c.dlg.classList.remove("is-reading");
    paintHead(c);
    renderLeft(c);
  }

  function ctxOf(c) {
    return {
      row: c.row, mode: c.mode, opts: c.opts, panel: c.panel, sheet: api, host, narrow: c.narrow,
      setReading: (on) => setReading(c, on), doneReading: (row, msg) => doneReading(c, row, msg),
      message: (t) => message(c, t), rerender: () => { paintHead(c); renderLeft(c); },
    };
  }

  /* ── Open ── */
  function open(row, opts = {}) {
    if (!row || typeof document !== "object") return;
    if (cur) close("x");
    opts = opts || {};
    const mode = MODES[opts.mode] ? opts.mode : "open";
    const spec = MODES[mode];
    const c = { mode, spec, opts, row, original: { ...row }, touched: new Set(), reading: false, readFailed: false, readMsg: "", closing: false,
      opener: opts.opener || (document.activeElement instanceof HTMLElement ? document.activeElement : null) };
    cur = c;
    build(c);
    const root = document.getElementById("save-sheet-root") || document.body;
    root.append(c.dlg);
    layout(c);

    // The filing panel: the host's options, the mode's, and the sheet's own wiring.
    let creating = true;
    // A byline ("Mira Okafor on X") is never offered as a title: the field opens empty.
    const shownTitle = c.shownTitle = host.title(row);
    const shown = { ...row, title: shownTitle };
    const panelOpts = {
      ...host.panelOptions(row, mode),
      ...spec.panel(ctxOf(c)),
      row: shown,
      onWrite: (patch) => {
        if (creating || c.closed) return;   // opening only tidies: nothing the person did
        if ("title" in patch) {
          // Typed: the person's own title. Emptied again: the row as it was.
          const typed = String(patch.title ?? "").trim();
          if (!typed || typed === c.original.title) { patch.title = c.original.title ?? null; patch.title_edited = c.original.title_edited ?? null; }
          else patch.title_edited = true;
        } else if ("title_edited" in patch) delete patch.title_edited;
        for (const k of Object.keys(patch)) c.touched.add(k);
        if (Object.keys(patch).length) host.write(row.id, patch);
        if ("category_id" in patch) paintBand(c);
      },
      // An emptied field falls back to the stored title, never to a made-up one.
      fallbackTitle: () => row.title || "",
      onAllTopics: (now) => host.allTopics(now, (p) => {
        if (!p || !p.topic || cur !== c) return;
        // A topic made in the list joins what the panel offers (it holds this array).
        const list = panelOpts.topics, t = host.topic(p.topic);
        if (Array.isArray(list) && t && !list.some((x) => x.id === t.id)) list.push({ id: t.id, name: t.name });
        c.panel.pick(p.topic, p.sub || null);
      }),
      onNewQuest: () => host.newQuest((id) => {
        if (!id || cur !== c) return;
        c.panel.setQuests(host.quests(), { on: id });
      }),
    };
    c.panel = FilingPanel.create(panelOpts);
    creating = false;
    c.snapshot = c.panel.snapshot();
    const s = c.els.slots;
    c.panel.mount("status", s.status);
    c.panel.mount("readout", s.readout);
    c.panel.mount("wheel", s.wheel);
    c.panel.mount("subtopics", s.subtopics);
    c.panel.mount("tags", s.tags);
    c.panel.mount("sideQuest", c.els.questSlot);
    c.panel.mount("title", c.els.titleSlot);
    const tin = c.els.titleSlot.querySelector("input");
    if (tin) tin.placeholder = COPY.titlePlaceholder;
    c.panel.mount("note", c.els.noteSlot);
    if (spec.wheelOpen) c.panel.unfold(true);

    paintHead(c);
    if (spec.reading(ctxOf(c))) { if (opts.reading && typeof opts.reading.then === "function") follow(c, opts.reading); else setReading(c, true); }
    else renderLeft(c);
    wire(c);

    // The page's toast shows above the sheet while it is open.
    const t = host.toastEl();
    if (t) { c.toastHome = { parent: t.parentNode, next: t.nextSibling }; c.dlg.append(t); }

    host.openDialog(c.dlg);
    c.els.h.focus({ preventScroll: true });
  }

  function wire(c) {
    const d = c.dlg, e = c.els;
    // The page's click delegate must not see the sheet's clicks (a side-quest
    // chip's data-quest would open the quest editor).
    d.addEventListener("click", (ev) => {
      ev.stopPropagation();
      if (ev.target === d) {
        const r = d.getBoundingClientRect();
        const inside = ev.clientX >= r.left && ev.clientX <= r.right && ev.clientY >= r.top && ev.clientY <= r.bottom;
        if (!inside) close("backdrop");
        return;
      }
      if (!e.menu.hidden && !ev.target.closest(".ss-menuwrap")) openMenu(c, false);
    });
    e.x.addEventListener("click", () => close("x"));
    e.done.addEventListener("click", () => close("done"));
    e.share.addEventListener("click", () => host.share(c.row.id));
    e.open.addEventListener("click", () => host.opened(c.row.id));
    e.moreBtn.addEventListener("click", () => openMenu(c, e.menu.hidden));
    e.menu.addEventListener("keydown", (ev) => menuKeys(c, ev));
    d.addEventListener("cancel", (ev) => { ev.preventDefault(); close("esc"); });
    // A close the browser forced (a second Esc with no click between): still a kept close.
    d.addEventListener("close", () => { if (cur === c && !c.closing) close("esc", { already: true }); d.remove(); });
    // Title and Note: Esc leaves the field and keeps what was typed (the
    // panel's fields would clear it); the next Esc closes the sheet.
    d.addEventListener("keydown", (ev) => {
      if (ev.key !== "Escape") return;
      const f = ev.target;
      if (!(f instanceof Element) || !f.matches(".fp-title, .fp-note")) return;
      ev.preventDefault(); ev.stopPropagation();
      c.panel.commitText();
      const sec = f.closest(".fp-sec");
      (sec || e.h).focus({ preventScroll: true });
    }, true);
    d.addEventListener("keydown", (ev) => {
      if (ev.key === "Tab" && !ev.altKey && !ev.metaKey && !ev.ctrlKey) { onTab(c, ev); return; }
      if (ev.key === "Enter" && (ev.metaKey || ev.ctrlKey)) { ev.preventDefault(); close("done"); return; }
      if (ev.key !== "Escape" || ev.defaultPrevented) return;
      ev.preventDefault();
      if (!e.menu.hidden) { openMenu(c, false); e.moreBtn.focus(); return; }
      close("esc");
    });
    if (typeof matchMedia === "function") {
      c.mq = matchMedia(DESKTOP);
      c.onMQ = () => layout(c);
      c.mq.addEventListener("change", c.onMQ);
    }
  }

  /* ── Close ── */
  function close(how = "x", { already = false } = {}) {
    const c = cur;
    if (!c || c.closing) return;
    c.closing = true;
    let line = "";
    if (how !== "delete") {
      c.panel.commitText();
      try { line = c.spec.finish(ctxOf(c), how); } catch (err) { line = c.panel.dismissed(); }
    } else c.panel.dismissed();
    let status = null;
    try { status = c.panel.status(); } catch { status = null; }
    c.closed = true;
    const touched = new Set(c.touched);
    const vals = c.panel.values();
    c.panel.destroy();
    if (c.mq) c.mq.removeEventListener("change", c.onMQ);
    cur = null;
    // The toast goes home before anything is said in it.
    const t = host.toastEl();
    if (t && c.toastHome && c.toastHome.parent) c.toastHome.parent.insertBefore(t, c.toastHome.next && c.toastHome.next.parentNode === c.toastHome.parent ? c.toastHome.next : null);
    if (!already) host.closeDialog(c.dlg); else c.dlg.remove();
    if (c.opener && c.opener.isConnected && typeof c.opener.focus === "function") { try { c.opener.focus({ preventScroll: true }); } catch { /* gone */ } }
    if (line && how !== "delete" && host.waiting(c.row)) line += ` · ${COPY.waiting}`;
    const own = typeof c.opts.undo === "function" ? c.opts.undo : null;
    const report = (undo) => {
      if (typeof c.opts.onClose !== "function") return;
      try { c.opts.onClose({ how, line, status, undo }); } catch (err) { if (typeof console === "object") console.warn("SaveSheet onClose", err); }
    };
    if (how === "delete") { report(null); return; }
    if (touched.size && c.mode === "open") host.track("bork_edited", { note: !!String(vals.note_text || "").trim(), tags: (vals.tags || []).length });
    if (touched.size || (how === "done" && c.spec.toastAlways) || c.spec.toastEvery) {
      const patch = undoPatch(c.original, touched, c.snapshot && c.snapshot.values ? c.snapshot.values.quest_ids : []);
      const id = c.row.id;
      const undo = own || (() => { if (Object.keys(patch).length) host.write(id, patch); host.toast(COPY.undone); });
      host.toast(line, "Undo", undo);
      report(undo);
    } else report(null);
  }

  const isOpen = () => !!cur;
  const current = () => (cur ? { id: cur.row.id, mode: cur.mode, panel: cur.panel, dialog: cur.dlg } : null);

  const api = Object.freeze({ use, open, close, isOpen, current, read: () => read(), defineMode, MODES, COPY,
    linkify, dateLine, readMessage, undoPatch, monogram });
  return api;
})();

if (typeof globalThis === "object") globalThis.SaveSheet = SaveSheet;
if (typeof module === "object" && module.exports) module.exports = { SaveSheet };
