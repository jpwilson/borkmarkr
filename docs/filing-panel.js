"use strict";
/* The filing panel: status line, wheel and readout, Subtopics, Tags, Side
 * quest, Title and Note, as sections a sheet mounts where it wants them
 * (release/web-upscale DESIGN.md §5, rules 4 and 5). The web twin of
 * Core/QuickFile/FilingState.swift: one state object for one filing; every
 * change is written through `onWrite` as it is made. Nothing in the panel
 * closes or finishes anything: a touch chooses, and only the sheet's Done
 * (which calls `done()`) finishes. Lab page: docs/lab/filing-panel.html.
 * Tests: Scripts/test_filing_panel.mjs (state, node) and
 * Scripts/walk_filing_panel.mjs (the lab, headless Chrome).
 *
 * Needs, looked up at call time: FilingOrder (docs/filing-order.js),
 * TagLedger (docs/tag-ledger.js), Words (docs/words.js); for the wheel
 * section QuickFileDial (docs/quick-file.js) and Palette (docs/palette.js).
 * FilingSuggest is optional (subtopics "about this post" when
 * `postSubtopics` is not passed).
 *
 * ── API (the sheet codes against this) ──────────────────────────────────
 *
 *   const panel = FilingPanel.create({
 *     mode,          "new" (a link just saved: the wheel is open) or "open"
 *                    (a saved bookmark: readout + "Change topic")
 *     row,           the bookmark row as stored: { id, url, title, title_edited,
 *                    category_id, subcategory, filing_source, tags, tags_edited,
 *                    note_text, note_date }. It is the baseline: what
 *                    "unchanged" means, and what restore(snapshot-at-open) puts back.
 *     createdHere,   new mode: true when this sheet's paste created the row
 *                    (its tap-1 tags are re-offered, not kept); false for a re-save
 *     input,         FilingSuggest's input for this post: { url, title, text,
 *                    description, author, ocrText } (the status line's reason)
 *     ranking,       FilingSuggest.rank()'s answer for it
 *     memory,        FilingMemory (filingMemory()): recent topics for the wheel
 *     topics,        every topic the wheel may offer: [{ id, name }]
 *                    (TAXONOMY plus your own topics)
 *     topic(id),     → { id, name, hue, art, subs } (quickFileTopic): names,
 *                    colours and clay art for the wheel, readout and chips
 *     catalog,       { subs(topicID) → names, used(topicID) → names (your
 *                    most-used subtopics there), recentTags(topicID, sub) → tags }
 *     libraryTags,   every tag in the library, any order (lowercased here)
 *     postTags,      tags from the post itself: its hashtags, the AI's ("post";
 *                    switched on in new mode, offered in open mode)
 *     guesserTags,   { topicID: [tags] }: the offline guesser's tags per topic
 *                    (on only for the selected topic, until touched)
 *     postSubtopics, optional { topicID: [names] } about this post; otherwise
 *                    FilingOrder.postSubtopics(input, memory, {taxonomyOrder: order})
 *     order,         optional taxonomy order (filingOrder()) for postSubtopics
 *     quests,        the person's side quests: [{ id, title }]
 *     questIDs,      ids of the quests that hold this save now
 *     fallbackTitle(url), optional: the title an emptied title field saves
 *     onWrite(patch, values)  every change: `patch` holds only the fields that
 *                    changed since the last write (row column names, plus
 *                    `quest_ids`, the full list of quests holding the save,
 *                    which is not a column: the host adds or removes the save
 *                    from those missions). Taps write at once; typing and
 *                    turning the wheel write after textPause.
 *     onStatus(status)  the status line changed (see status below)
 *     onAllTopics({ topicID, subtopic })  the wheel's "All topics" seat; the
 *                    host opens its topic list and calls panel.pick(id, sub)
 *     onNewQuest()   "+ New side quest"; the host makes one and calls
 *                    panel.setQuests(list, { on: newID })
 *     onNewSubtopic(topicID, name)  "+ Add “x” as a subtopic of Topic" made a
 *                    new subtopic (the host keeps it, as ownSubs/addedSubs do)
 *     textPause      ms, default 400
 *   })
 *
 *   panel.mount(section, hostElement) → the section's root element. Sections:
 *     FilingPanel.SECTIONS = ["status", "wheel", "readout", "subtopics",
 *     "tags", "sideQuest", "title", "note"]. Mount each once, anywhere (two
 *     columns on desktop, one at 390 px); unmounted sections simply don't draw.
 *   panel.values()    → what would be written now: { category_id, subcategory,
 *                       filing_source, tags, tags_removed, tags_edited, title,
 *                       title_edited, note_text, note_date, quest_ids }
 *   panel.baseline()  → the same shape, as the row was when the panel opened
 *   panel.status()    → { kind: "guess"|"yours"|"filedByYou"|"notFiled",
 *                         line, reason|null, ai: { topicID, subtopic, line }|null }
 *   panel.snapshot()  → { values, state }: `values` is a plain row patch the host
 *                       can write itself (even after destroy) to undo
 *   panel.restore(snapshot)  puts the panel back and writes the difference
 *   panel.applyLate({ ranking, ai, tags, guesserTags, input, words })  a late
 *                       read or AI answer (ai: { topic|categoryID,
 *                       subtopic|subcategory, confidence, tags }). Re-deals an
 *                       untouched wheel (new mode only); otherwise raises the
 *                       "✨ AI suggests …" chip in the status line.
 *   panel.done()      → the toast line ("Saved to AI › Agents"); a shown topic
 *                       becomes "user". Writes what is pending; nothing more after.
 *   panel.dismissed() → the same line; an untouched guess stays "automatic".
 *   panel.destroy()   clears timers, the wheel and every mounted section.
 *   Also, for the host and the tests: select(topicID, how), pick(topicID,
 *   subtopic), setSubtopic(name|null), tapSubtopic(name), addSubtopic(raw),
 *   toggleTag(tag), enterTag(raw) → outcome, setTitle(text), setNote(text),
 *   setNoteDate("YYYY-MM-DD"), commitText(), toggleQuest(id),
 *   setQuests(list, {on}), applySuggestion(), unfold(open?) (open mode's
 *   wheel), get changed (the person changed anything), get closed.
 */
const FilingPanel = (() => {

  const SECTIONS = Object.freeze(["status", "wheel", "readout", "subtopics", "tags", "sideQuest", "title", "note"]);
  const TEXT_PAUSE = 400;
  const TURN_HOWS = new Set(["wheel", "drag", "key"]);

  /* Strings Words (docs/words.js) does not have yet. */
  const COPY = Object.freeze({
    notFiledToast: "Saved to your library",
    notFiled: "Not filed yet",
    aiSuggests: (path) => `✨ AI suggests ${path}`,
    changeTopic: "Change topic",
    foldWheel: "Hide the wheel",
    subtopics: "Subtopics",
    tags: "Tags",
    on: "on",
    sideQuest: "Side quest",
    title: "Title",
    note: "Note",
    noteDate: "Note date",
    findSubtopic: "Find a subtopic",
    allSubtopics: "All subtopics A–Z",
    addSubtopic: (name, topic) => `+ Add “${name}” as a subtopic of ${topic}`,
    pickTopicFirst: "Pick a topic to see its subtopics.",
    add: "Add",
    allTags: (n) => `All ${n} tags A–Z`,
    fewerTags: "Show fewer",
    noTagMatch: "No tag like that yet. Enter adds it.",
    newQuest: "+ New side quest",
    aboutQuests: "What is a side quest?",
    wheelHelp: "Scroll or ← → to turn · 1–7 choose · / all topics",
  });

  /* ── Lookups ── */
  const words = () => (typeof Words === "object" && Words) || {};
  const order = () => (typeof FilingOrder === "object" && FilingOrder) ? FilingOrder
    : (typeof require === "function" ? require("./filing-order.js").FilingOrder : globalThis.FilingOrder);
  const ledgers = () => (typeof TagLedger === "object" && TagLedger) ? TagLedger
    : (typeof require === "function" ? require("./tag-ledger.js").TagLedger : globalThis.TagLedger);
  const hasDOM = () => typeof document === "object" && !!document;
  const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) =>
    ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
  const same = (a, b) => JSON.stringify(a ?? null) === JSON.stringify(b ?? null);
  const eqi = (a, b) => String(a ?? "").toLowerCase() === String(b ?? "").toLowerCase();
  const todayISO = () => { const d = new Date(); return new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 10); };

  /** A row's filing as the panel writes it. */
  function rowValues(row, questIDs) {
    const r = row || {};
    const note = String(r.note_text ?? "").trim();
    return {
      category_id: r.category_id ?? null,
      subcategory: r.category_id ? (r.subcategory ?? null) : null,
      filing_source: r.filing_source ?? null,
      tags: (r.tags || []).slice(),
      tags_removed: [],
      tags_edited: r.tags_edited ?? null,
      title: r.title ?? "",
      title_edited: r.title_edited ?? null,
      note_text: note || null,
      note_date: note ? (r.note_date || null) : null,
      quest_ids: [...new Set(questIDs || [])].sort(),
    };
  }

  /* The status line's reason, in plain words (QuickFileCopy.because). */
  function because(c, input) {
    for (const reason of (c && c.reasons) || []) {
      switch (reason) {
        case "yours": case "guess": case "habit": continue;
        case "creator":
          if (!c.creator || !(c.creatorPicks > 0)) continue;
          return c.creatorPicks >= 2 ? `you filed ${c.creator} here ${c.creatorPicks} times` : `you filed ${c.creator} here before`;
        case "hashtag": if (!c.matched) continue; return `the caption has #${c.matched}`;
        case "keyword": if (!c.matched) continue; return `the title mentions “${c.matched}”`;
        case "ocr": if (!c.matched) continue; return `the video’s text mentions “${c.matched}”`;
        case "ai": return "AI read the post";
        case "domain": {
          let host = null;
          try { host = (typeof FilingKeys === "object" && FilingKeys.domain(input && input.url)) || null; } catch { host = null; }
          if (!host) { try { host = new URL(input.url).hostname.replace(/^www\./, ""); } catch { host = null; } }
          if (!host) continue;
          return `you file ${host} here`;
        }
        case "starter": return null;
        default: continue;
      }
    }
    return null;
  }

  /** "Sleep  tips" → "Sleep tips" (TaxonomyName.formatted, simplified). */
  function formatName(raw) {
    const s = String(raw ?? "").trim().replace(/\s+/g, " ");
    return s ? s.charAt(0).toUpperCase() + s.slice(1) : "";
  }

  /* One-time sideways nudge per rail kind, per page. */
  const nudged = new Set();

  /* ════════════════════════════════════════════════════════════════════ */

  function create(options = {}) {
    const o = options;
    const FO = order();
    const mode = o.mode === "open" ? "open" : "new";
    const textPause = Number.isFinite(o.textPause) ? o.textPause : TEXT_PAUSE;
    const topics = Array.isArray(o.topics) ? o.topics
      : (typeof TAXONOMY !== "undefined" ? TAXONOMY.map((t) => ({ id: t.id, name: t.name })) : []);
    const topicOf = (id) => {
      if (!id) return null;
      try { const t = o.topic && o.topic(id); if (t) return t; } catch { /* fall through */ }
      const t = topics.find((x) => x.id === id);
      return t ? { id: t.id, name: t.name, hue: null, art: null, subs: [] } : { id, name: id, hue: null, art: null, subs: [] };
    };
    const nameOf = (id) => (id ? topicOf(id).name : COPY.notFiled);
    const catalog = {
      subs: (id) => { try { return (o.catalog && o.catalog.subs ? o.catalog.subs(id) : topicOf(id).subs) || []; } catch { return []; } },
      used: (id) => { try { return (o.catalog && o.catalog.used && o.catalog.used(id)) || []; } catch { return []; } },
      recentTags: (id, sub) => { try { return (o.catalog && o.catalog.recentTags && o.catalog.recentTags(id, sub)) || []; } catch { return []; } },
    };
    const memory = o.memory || { creators: {}, domains: {}, habits: [] };
    const library = [...new Set((o.libraryTags || []).map((t) => FO.key(t)).filter(Boolean))].sort(FO.azCompare);
    const librarySet = new Set(library);
    const row = o.row || {};
    const baselineValues = rowValues(row, o.questIDs);

    /* ── State: everything snapshot() copies ── */
    let st = {
      topicID: null, subtopic: null,
      title: row.title ?? "", note: row.note_text ?? "", noteDate: row.note_date || todayISO(),
      questIDs: new Set(o.questIDs || []),
      changedByPerson: false, confirmed: false, wheelTouched: false,
      titleTouched: false, tagsTouched: false,
      input: { url: row.url || "", title: row.title || "", text: null, description: null, author: null, ocrText: null, ...(o.input || {}) },
      ai: null, lateAI: null, guess: null, entries: [],
      subPicks: new Map(), addedSubs: new Map(), typedNew: [], pinnedFirst: [],
    };
    let ledger = null;
    let quests = (o.quests || []).slice();
    let closed = false, destroyed = false, hold = false;
    let lastWritten = { ...baselineValues };
    let lastStatus = null;
    let timer = null;
    const subOrder = FO.railOrder(), tagOrder = FO.railOrder();
    let postSubs = {};
    const pin = (mode === "open" || !o.createdHere) && row.category_id
      ? { topicID: row.category_id, subtopic: row.subcategory ?? null } : null;

    function computePostSubs() {
      let out = { ...(o.postSubtopics || {}) };
      if (!o.postSubtopics || st.ai) {
        try { out = { ...out, ...FO.postSubtopics(st.input, memory, { ai: st.ai, taxonomyOrder: o.order || null, now: Date.now() }) }; }
        catch { /* no FilingSuggest here: what was passed in */ }
      }
      // The AI's own subtopic is about this post, first (FilingSuggest does the same when it can run).
      const aiTopic = st.ai ? (st.ai.categoryID ?? st.ai.topic ?? null) : null, aiSub = st.ai ? (st.ai.subcategory ?? st.ai.subtopic ?? null) : null;
      if (aiTopic && aiSub) out[aiTopic] = [aiSub, ...(out[aiTopic] || []).filter((x) => !eqi(x, aiSub))];
      return out;
    }

    /* ── Opening (FilingState.adding / .editing) ── */
    st.guess = FO.wheelGuess(o.ranking);
    if (mode === "open") {
      const lead = row.category_id
        ? { kind: row.filing_source === "automatic" ? "guess" : "yours", topicID: row.category_id }
        : { kind: "unfiled", topicID: null };
      const also = st.guess && st.guess.categoryID !== row.category_id ? st.guess.categoryID : null;
      st.entries = FO.wheelList({ lead, alsoGuess: also, recents: FO.recentTopics(memory, FO.RECENT_LIMIT + 2), topics });
    } else {
      st.entries = FO.wheelListFor(o.ranking, memory, topics);
    }
    st.topicID = st.entries.length ? st.entries[0].topicID : null;
    ledger = ledgers().make({ existing: mode === "new" && o.createdHere ? [] : row.tags || [], selected: st.topicID });
    const switchOn = mode === "new";
    ledger.offer(o.postTags || [], "post", { switchOn });
    ledger.offerByTopic(o.guesserTags || {}, { switchOn });
    postSubs = computePostSubs();
    st.subtopic = st.topicID ? openingSubtopic(st.topicID) : null;

    /* ── Reading ── */
    function allSubs(topic) {
      const base = catalog.subs(topic).slice();
      const extra = [...(st.addedSubs.get(topic) || [])];
      if (pin && pin.topicID === topic && pin.subtopic && String(pin.subtopic).trim()) extra.push(pin.subtopic);
      const added = [];
      for (const name of extra) if (![...base, ...added].some((x) => eqi(x, name))) added.push(name);
      return added.length ? [...base, ...added].sort(FO.azCompare) : base;
    }
    function canonicalSub(name, topic) { return allSubs(topic).find((x) => eqi(x, name)) || name; }
    function subRail(topic) {
      return FO.subtopicRail(allSubs(topic), postSubs[topic] || [], catalog.used(topic));
    }
    function openingSubtopic(topic) {
      if (st.subPicks.has(topic)) return st.subPicks.get(topic);
      if (pin && pin.topicID === topic) return pin.subtopic;
      return FO.preselectedSubtopic(subRail(topic));
    }
    function source() {
      if (!st.topicID) return baselineValues.category_id == null ? baselineValues.filing_source : "automatic";
      if (st.changedByPerson || st.confirmed) return "user";
      if (st.topicID === baselineValues.category_id && (st.subtopic ?? null) === (baselineValues.subcategory ?? null)) return baselineValues.filing_source;
      return "automatic";
    }
    function values() {
      const title = String(st.title ?? "").trim(), note = String(st.note ?? "").trim();
      let fallback = baselineValues.title;
      if (!title && st.titleTouched && typeof o.fallbackTitle === "function") {
        try { fallback = o.fallbackTitle(st.input.url) || fallback; } catch { /* keep the old one */ }
      }
      return {
        category_id: st.topicID,
        subcategory: st.topicID ? (st.subtopic ?? null) : null,
        filing_source: source(),
        tags: ledger.on,
        tags_removed: ledger.removed,
        tags_edited: st.tagsTouched ? true : baselineValues.tags_edited,
        title: st.titleTouched ? (title || fallback) : baselineValues.title,
        title_edited: st.titleTouched ? true : baselineValues.title_edited,
        note_text: note || null,
        note_date: note ? (st.noteDate || todayISO()) : null,
        quest_ids: [...st.questIDs].sort(),
      };
    }
    function path(id = st.topicID, sub = st.subtopic) {
      if (!id) return null;
      return sub ? `${nameOf(id)} › ${sub}` : nameOf(id);
    }
    function aiSuggestion() {
      const s = st.lateAI;
      if (!s) return null;
      if (s.topicID === st.topicID && (s.subtopic == null || eqi(s.subtopic, st.subtopic))) return null;
      return s;
    }
    function status() {
      const W = words();
      let kind, reason = null;
      if (!st.topicID) kind = "notFiled";
      else if (st.changedByPerson || st.confirmed) kind = "yours";
      else if (baselineValues.filing_source === "user" && st.topicID === baselineValues.category_id
        && (st.subtopic ?? null) === (baselineValues.subcategory ?? null)) kind = "filedByYou";
      else {
        kind = "guess";
        reason = st.guess && st.guess.categoryID === st.topicID ? because(st.guess, st.input) : null;
      }
      const line = { guess: W.statusGuess, yours: W.statusYours, filedByYou: W.statusFiledByYou, notFiled: W.statusNotFiled }[kind];
      const s = aiSuggestion();
      return { kind, line, reason, ai: s ? { topicID: s.topicID, subtopic: s.subtopic ?? null, line: COPY.aiSuggests(path(s.topicID, s.subtopic)) } : null };
    }
    function closingLine() {
      const where = path();
      return where ? words().savedTo(where) : COPY.notFiledToast;
    }

    /* ── Writing ── */
    function flush() {
      if (closed || hold || destroyed) return false;
      clearTimeout(timer); timer = null;
      const next = values();
      const patch = {};
      for (const k of Object.keys(next)) {
        if (k === "tags_removed") continue;
        if (!same(next[k], lastWritten[k])) patch[k] = next[k];
      }
      lastWritten = next;
      if (!Object.keys(patch).length) return false;
      try { o.onWrite && o.onWrite(patch, next); } catch (e) { if (typeof console === "object") console.warn("FilingPanel onWrite", e); }
      return true;
    }
    function schedule(ms = textPause) {
      if (closed || destroyed) return;
      clearTimeout(timer);
      timer = setTimeout(() => { timer = null; flush(); paint("status"); }, ms);
    }
    function commitText() { if (timer) { clearTimeout(timer); timer = null; } flush(); }
    function emitStatus() {
      const s = status();
      if (same(s, lastStatus)) return;
      lastStatus = s;
      try { o.onStatus && o.onStatus(s); } catch (e) { if (typeof console === "object") console.warn("FilingPanel onStatus", e); }
    }
    function changed(...sections) { emitStatus(); paint(...sections); }

    /* ── The person's actions ── */
    function select(topicID, how = "api") {
      if (closed) return;
      const id = topicID ?? null;
      st.wheelTouched = true;
      st.changedByPerson = true;
      st.topicID = id;
      ledger.selectionChanged(id);
      st.subtopic = id ? openingSubtopic(id) : null;
      if (dial && dial.selected !== id) dial.setSelected(id);
      if (TURN_HOWS.has(how)) schedule(textPause); else flush();
      changed("status", "readout", "subtopics", "tags");
    }
    function pick(topicID, sub = null) {
      if (closed || !topicID) return;
      hold = true;
      if (topicID !== st.topicID) select(topicID, "pick");
      st.changedByPerson = true; st.wheelTouched = true;
      hold = false;
      if (dial) dial.setSelected(topicID);
      if (sub) setSubtopic(sub); else { flush(); changed("status", "readout", "subtopics", "tags"); }
    }
    function setSubtopic(name) {
      if (closed || !st.topicID) return;
      const spelled = name ? canonicalSub(name, st.topicID) : null;
      st.changedByPerson = true;
      ledger.noteChange();
      st.subtopic = spelled;
      st.subPicks.set(st.topicID, spelled);
      flush();
      changed("status", "readout", "subtopics");
    }
    function tapSubtopic(name) { setSubtopic(st.subtopic && eqi(st.subtopic, name) ? null : name); }
    function addSubtopic(raw) {
      if (closed || !st.topicID) return null;
      const name = formatName(raw);
      if (name.length < 2) return null;
      if (!allSubs(st.topicID).some((x) => eqi(x, name))) {
        st.addedSubs.set(st.topicID, [...(st.addedSubs.get(st.topicID) || []), name]);
        try { o.onNewSubtopic && o.onNewSubtopic(st.topicID, name); } catch { /* the host's to keep */ }
      }
      setSubtopic(name);
      return name;
    }
    function toggleTag(tag) {
      if (closed) return;
      ledger.toggle(tag);
      st.tagsTouched = true;
      flush();
      changed("tags");
    }
    /** Enter or Add: commas split; the last real outcome is returned. */
    function enterTag(raw) {
      let last = FO.outcome("empty");
      if (closed) return last;
      for (const part of String(raw ?? "").split(",")) {
        const out = ledger.enter(part, librarySet);
        if (out.kind === "empty") continue;
        last = out;
        if (out.kind === "added") {
          st.typedNew = [out.tag, ...st.typedNew.filter((t) => t !== out.tag)];
          st.tagsTouched = true;
        } else if (out.kind === "switchedOn") {
          st.pinnedFirst = [out.tag, ...st.pinnedFirst.filter((t) => t !== out.tag)];
          st.tagsTouched = true;
        }
      }
      if (last.kind !== "empty") flush();
      changed("tags");
      return last;
    }
    function setTitle(text) {
      if (closed || text === st.title) return;
      st.title = String(text ?? "");
      st.titleTouched = true;
      ledger.noteChange();
      schedule();
      emitStatus();
    }
    function setNote(text) {
      if (closed || text === st.note) return;
      st.note = String(text ?? "");
      ledger.noteChange();
      schedule();
      emitStatus();
      paintNoteDate();
    }
    function setNoteDate(iso) {
      if (closed || !iso || iso === st.noteDate) return;
      st.noteDate = iso;
      ledger.noteChange();
      flush();
    }
    function toggleQuest(id) {
      if (closed || !id) return;
      if (st.questIDs.has(id)) st.questIDs.delete(id); else st.questIDs.add(id);
      ledger.noteChange();
      flush();
      changed("sideQuest");
    }
    function setQuests(list, { on = null } = {}) {
      quests = (list || []).slice();
      if (on && !closed) { st.questIDs.add(on); ledger.noteChange(); flush(); }
      changed("sideQuest");
    }
    function applySuggestion() {
      const s = aiSuggestion();
      if (closed || !s) return;
      hold = true;
      if (s.topicID !== st.topicID) select(s.topicID, "ai");
      for (const tag of s.tags || []) if (!ledger.isOn(tag)) { ledger.toggle(tag); st.tagsTouched = true; }
      hold = false;
      st.lateAI = null;
      if (dial) dial.setSelected(st.topicID);
      if (s.subtopic) setSubtopic(s.subtopic); else { st.changedByPerson = true; flush(); changed("status", "readout", "subtopics", "tags"); }
    }

    /* ── Late answers (FilingState.applyLate) ── */
    function applyLate({ ranking = null, ai = null, tags = [], guesserTags = {}, input = null, words: text = null } = {}) {
      if (closed) return;
      if (input) st.input = { ...st.input, ...input };
      if (text) st.input = { ...st.input, text };
      if (ai) st.ai = ai;
      postSubs = computePostSubs();
      const aiTopic = ai ? (ai.categoryID ?? ai.topic ?? null) : null;
      if (aiTopic && topics.some((t) => t.id === aiTopic)) {
        const sub = ai.subcategory ?? ai.subtopic ?? null;
        st.lateAI = {
          topicID: aiTopic, subtopic: sub ? canonicalSub(sub, aiTopic) : null,
          tags: [...(ai.tags || []), ...(tags || [])].map((t) => FO.cleanTag(t)).filter(Boolean),
        };
      }
      const untouched = mode !== "open" && !st.wheelTouched && !ledger.anyChange && !st.changedByPerson;
      if (untouched && ranking) {
        st.entries = FO.wheelListFor(ranking, memory, topics);
        st.guess = FO.wheelGuess(ranking);
        st.topicID = st.entries.length ? st.entries[0].topicID : null;
        ledger.selectionChanged(st.topicID, { byPerson: false });
        ledger.offer(tags || [], "post");
        ledger.offerByTopic(guesserTags || {});
        st.subtopic = st.topicID ? openingSubtopic(st.topicID) : null;
        if (dial) dial.setEntries(st.entries, st.topicID);
      } else {
        ledger.offer(tags || [], "post");
        ledger.offerByTopic(guesserTags || {});
      }
      flush();
      changed("status", "readout", "subtopics", "tags");
    }

    /* ── Closing ── */
    function close() { commitText(); closed = true; }
    function done() {
      if (!closed) { st.confirmed = true; close(); emitStatus(); }
      return closingLine();
    }
    function dismissed() { if (!closed) close(); return closingLine(); }

    /* ── Undo ── */
    function snapshot() {
      return {
        values: (() => { const v = values(); delete v.tags_removed; return v; })(),
        state: {
          ...st, questIDs: new Set(st.questIDs), subPicks: new Map(st.subPicks), addedSubs: new Map(st.addedSubs),
          typedNew: st.typedNew.slice(), pinnedFirst: st.pinnedFirst.slice(), entries: st.entries.slice(),
          input: { ...st.input }, ledger: ledger.clone(),
        },
      };
    }
    function restore(snap) {
      if (!snap || !snap.state || destroyed) return;
      const s = snap.state;
      st = { ...s, questIDs: new Set(s.questIDs), subPicks: new Map(s.subPicks), addedSubs: new Map(s.addedSubs),
        typedNew: s.typedNew.slice(), pinnedFirst: s.pinnedFirst.slice(), entries: s.entries.slice(), input: { ...s.input } };
      delete st.ledger;
      ledger = s.ledger.clone();
      clearTimeout(timer); timer = null;
      const wasClosed = closed;
      closed = false;
      flush();
      closed = wasClosed;
      if (dial) dial.setEntries(st.entries, st.topicID);
      changed(...SECTIONS);
    }

    /* ══ Drawing ═══════════════════════════════════════════════════════ */
    const mounted = new Map();   // section → { root, paint }
    let dial = null;
    let unfolded = mode === "new";
    const ui = { subSearch: false, subQuery: "", subAll: false, tagQuery: "", tagAll: false, popover: false,
      flashTag: null, message: "", focusKey: new Map() };
    const uid = `fp${++serial}`;

    function paint(...names) {
      if (destroyed) return;
      for (const n of names.length ? names : SECTIONS) {
        const m = mounted.get(n);
        if (m) m.paint();
      }
    }

    function mount(name, host) {
      if (!hasDOM()) throw new Error("FilingPanel.mount needs a document");
      if (!SECTIONS.includes(name)) throw new Error(`FilingPanel: no section "${name}" (one of ${SECTIONS.join(", ")})`);
      if (!host) throw new Error(`FilingPanel.mount("${name}") needs a host element`);
      if (mounted.has(name)) unmount(name);
      const built = BUILD[name](host);
      mounted.set(name, built);
      built.paint();
      return built.root;
    }
    function unmount(name) {
      const m = mounted.get(name);
      if (!m) return;
      if (m.cleanup) m.cleanup();
      m.root.remove();
      mounted.delete(name);
    }
    function frag(host, html) {
      const t = document.createElement("template");
      t.innerHTML = html.trim();
      const root = t.content.firstElementChild;
      host.appendChild(root);
      return root;
    }

    /* A topic's 20 px medallion: its clay art on its tint, or its letter. */
    function medal(id, cls = "fp-medal") {
      const t = id ? topicOf(id) : null;
      const pal = paletteOf(t);
      const art = t ? (Array.isArray(t.art) ? t.art : t.art ? [t.art] : []) : [];
      const letter = esc(((t && t.name) || "–").trim().charAt(0).toUpperCase() || "–");
      const img = art.length ? `<img alt="" src="${esc(art[0])}" data-chain="${esc(JSON.stringify(art))}" decoding="async">` : "";
      return `<span class="${cls}${t ? "" : " is-none"}" style="--fp-tint:${pal.tint};--fp-deep:${pal.deep}" aria-hidden="true"><i>${t ? letter : ""}</i>${img}</span>`;
    }
    function paletteOf(t) {
      try {
        if (typeof Palette === "object" && Palette) {
          const h = t ? t.hue : null;
          return h === null || h === undefined || h === "" || !Number.isFinite(Number(h)) ? Palette.neutral : Palette.of(Number(h));
        }
      } catch { /* sand */ }
      return { tint: "#ECE5D8", mid: "#B5A68A", deep: "#5A4E38" };
    }
    /* A medallion picture that fails tries the next, then shows the letter. */
    function artFallback(root) {
      root.addEventListener("error", (e) => {
        const img = e.target;
        if (!(img instanceof Element) || img.tagName !== "IMG" || !img.closest(".fp-medal, .fp-medal-lg")) return;
        let chain = [];
        try { chain = JSON.parse(img.dataset.chain || "[]"); } catch { chain = []; }
        const i = chain.indexOf(img.getAttribute("src"));
        if (i >= 0 && chain[i + 1]) img.src = chain[i + 1]; else img.remove();
      }, true);
    }

    /* A chip, per rule 5: on = filled with a leading ✓; automatic = ✨. */
    function chip({ key, label, on, auto, attr, tip = "" }) {
      return `<button type="button" class="fp-chip${on ? " is-on" : ""}${auto ? " is-auto" : ""}" ${attr}="${esc(key)}"`
        + ` aria-pressed="${on}" tabindex="-1"${tip ? ` title="${esc(tip)}"` : ""}${auto ? ` aria-description="suggested for this post"` : ""}>`
        + `${on ? '<span class="fp-check" aria-hidden="true">✓</span>' : ""}${auto ? '<span class="fp-spark" aria-hidden="true">✨</span>' : ""}`
        + `<span class="fp-chip-t">${esc(label)}</span></button>`;
    }

    /* Roving tabindex: one chip of a group is in the tab order; ←/→ move. */
    function rovingInit(group, rail) {
      group.addEventListener("keydown", (e) => {
        if (e.key !== "ArrowRight" && e.key !== "ArrowLeft" && e.key !== "Home" && e.key !== "End") return;
        const chips = [...group.querySelectorAll(".fp-chip:not([hidden]), .fp-more:not([hidden])")];
        const i = chips.indexOf(document.activeElement);
        if (i < 0) return;
        e.preventDefault();
        const j = e.key === "Home" ? 0 : e.key === "End" ? chips.length - 1
          : Math.max(0, Math.min(chips.length - 1, i + (e.key === "ArrowRight" ? 1 : -1)));
        rove(group, chips[j], rail);
        chips[j].focus();
      });
      group.addEventListener("focusin", (e) => {
        const c = e.target.closest(".fp-chip, .fp-more");
        if (c && group.contains(c)) rove(group, c, rail);
      });
    }
    function rove(group, target, rail) {
      for (const c of group.querySelectorAll(".fp-chip, .fp-more")) c.tabIndex = c === target ? 0 : -1;
      if (target) ui.focusKey.set(rail, keyOf(target));
    }
    const keyOf = (c) => (c.dataset.sub ?? c.dataset.tag ?? c.dataset.quest ?? (c.classList.contains("fp-more") ? "+more" : ""));
    /* After a redraw: the same chip (by key) keeps focus and the tab stop. */
    function restoreRoving(group, rail, hadFocus) {
      const chips = [...group.querySelectorAll(".fp-chip:not([hidden]), .fp-more:not([hidden])")];
      if (!chips.length) return;
      const want = ui.focusKey.get(rail);
      const target = chips.find((c) => keyOf(c) === want) || chips.find((c) => c.classList.contains("is-on")) || chips[0];
      for (const c of chips) c.tabIndex = c === target ? 0 : -1;
      if (hadFocus) target.focus({ preventScroll: true });
    }

    /* Two rows, then the rest hide (the "+N" chip or the A–Z button says
       how many). A chip that is on never hides and never moves: off chips
       hide from the end, one at a time, re-measuring each time, until every
       visible chip (and the "+N") sits in the first two rows. Only when the
       on chips alone need more room does the rail run past two rows. At
       390 px the rail is one sideways row and nothing hides. A host with
       room sets more rows with the CSS property --fp-rows (the save sheet
       does, 3, when the filing has two columns). */
    function clampRows(box, more) {
      const chips = [...box.querySelectorAll(".fp-chip")];
      for (const c of chips) c.hidden = false;
      if (more) more.hidden = true;
      const style = getComputedStyle(box);
      if (!chips.length || style.flexWrap === "nowrap" || box.offsetParent === null) return 0;
      const rows = Math.max(1, Math.round(Number.parseFloat(style.getPropertyValue("--fp-rows"))) || 2);
      const isOn = (c) => c.classList.contains("is-on");
      /* The row of each visible item, in order; true when one is past `rows`. */
      const overflows = () => {
        const items = [...box.children].filter((el) => !el.hidden);
        if (!items.length) return false;
        let row = 0, top = items[0].offsetTop;
        for (const el of items) {
          if (el.offsetTop > top + 4) { row++; top = el.offsetTop; }
          if (row >= rows) return true;
        }
        return false;
      };
      if (!overflows()) return 0;
      let hidden = 0;
      const update = () => { if (more) { more.hidden = false; more.textContent = `+${hidden}`; } };
      // First, everything that starts on a row past the limit (and is off) goes at once…
      let row = 0, top = chips[0].offsetTop;
      for (const c of chips) {
        if (c.offsetTop > top + 4) { row++; top = c.offsetTop; }
        if (row >= rows && !isOn(c)) { c.hidden = true; hidden++; }
      }
      update();
      // …then off chips from the end, one by one, until it all fits.
      while (overflows()) {
        const last = [...chips].reverse().find((c) => !c.hidden && !isOn(c));
        if (!last) break;   // only on chips are left showing: they all stay
        last.hidden = true; hidden++;
        update();
      }
      return hidden;
    }
    /* Re-clamp when the width changes (the sheet opening, a resize). */
    function watchWidth(box, fn) {
      if (typeof ResizeObserver !== "function") return () => {};
      let w = -1;
      const ro = new ResizeObserver(() => { const now = box.clientWidth; if (now !== w) { w = now; fn(); } });
      ro.observe(box);
      return () => ro.disconnect();
    }
    /* The one-time 15 px nudge on a sideways rail that has more to show. */
    function nudge(box, kind) {
      if (nudged.has(kind) || getComputedStyle(box).flexWrap !== "nowrap" || box.scrollWidth <= box.clientWidth + 4) return;
      const reduced = typeof matchMedia === "function" && matchMedia("(prefers-reduced-motion: reduce)").matches;
      nudged.add(kind);
      if (reduced || typeof box.animate !== "function") return;
      box.animate([{ transform: "translateX(0)" }, { transform: "translateX(-15px)" }, { transform: "translateX(0)" }],
        { duration: 700, easing: "cubic-bezier(.3,.7,.3,1)", delay: 400 });
    }
    /* Esc in a field: clears text, then leaves the field (focus goes to its
       section). With `keep` (Title, Note: what the person wrote) it only
       leaves, and the text stays. It never reaches the sheet from inside a field. */
    function escField(e, field, onClear, { keep = false } = {}) {
      if (e.key !== "Escape") return false;
      e.preventDefault();
      e.stopPropagation();
      if (field.value && !keep) { field.value = ""; onClear(); }
      else { const sec = field.closest(".fp-sec"); if (sec) sec.focus({ preventScroll: true }); }
      return true;
    }

    const BUILD = {
      /* ── Status: one fixed-height line, the late-AI chip beside it ── */
      status(host) {
        const root = frag(host, `<div class="fp-sec fp-status" tabindex="-1">
          <p class="fp-status-line" role="status" aria-live="polite"><span class="fp-status-main"></span><span class="fp-status-why"></span></p>
          <button type="button" class="fp-ai" hidden></button>
        </div>`);
        const main = root.querySelector(".fp-status-main"), why = root.querySelector(".fp-status-why"), ai = root.querySelector(".fp-ai");
        ai.addEventListener("click", () => applySuggestion());
        return { root, paint() {
          const s = status();
          root.dataset.kind = s.kind;
          if (main.textContent !== s.line) main.textContent = s.line;
          why.textContent = s.reason ? ` · ${s.reason}` : "";
          ai.hidden = !s.ai;
          if (s.ai) ai.textContent = s.ai.line;
        } };
      },

      /* ── The wheel (QuickFileDial in select mode) ── */
      wheel(host) {
        const root = frag(host, `<div class="fp-sec fp-wheel" tabindex="-1"><div class="fp-dial"></div></div>`);
        const dialHost = root.querySelector(".fp-dial");
        if (typeof QuickFileDial === "object" && QuickFileDial) {
          dial = QuickFileDial.mount(dialHost, {
            mode: "sheet", topic: (id) => topicOf(id),
            select: {
              entries: st.entries, selected: st.topicID, help: COPY.wheelHelp, noneLabel: COPY.notFiled,
              onSelect: (id, how) => select(id, how),
              onAllTopics: () => { try { o.onAllTopics && o.onAllTopics({ topicID: st.topicID, subtopic: st.subtopic }); } catch { /* host's */ } },
            },
          });
        }
        // Open mode: Esc on the unfolded wheel folds it again.
        root.addEventListener("keydown", (e) => {
          if (e.key !== "Escape" || mode !== "open" || !unfolded) return;
          e.preventDefault(); e.stopPropagation();
          unfold(false);
          const btn = mounted.get("readout") && mounted.get("readout").root.querySelector(".fp-change");
          if (btn) btn.focus();
        });
        return { root, paint() { root.hidden = !unfolded; },
          cleanup() { if (dial) { dial.destroy(); dial = null; } } };
      },

      /* ── Readout: "AI › Agents" with the medallion; open mode's Change topic ── */
      readout(host) {
        const root = frag(host, `<div class="fp-sec fp-readout" tabindex="-1">
          <span class="fp-readout-medal"></span><span class="fp-path" aria-live="polite"></span>
          <button type="button" class="fp-change" aria-expanded="false" hidden>${esc(COPY.changeTopic)}</button>
        </div>`);
        artFallback(root);
        const med = root.querySelector(".fp-readout-medal"), pathEl = root.querySelector(".fp-path"), btn = root.querySelector(".fp-change");
        btn.addEventListener("click", () => { unfold(!unfolded); if (unfolded && dial) dial.focus(); });
        let shownID;
        return { root, paint() {
          if (shownID !== st.topicID) { med.innerHTML = medal(st.topicID); shownID = st.topicID; }
          pathEl.textContent = path() || COPY.notFiled;
          pathEl.classList.toggle("is-none", !st.topicID);
          btn.hidden = mode !== "open";
          btn.textContent = unfolded ? COPY.foldWheel : COPY.changeTopic;
          btn.setAttribute("aria-expanded", String(unfolded));
        } };
      },

      /* ── SUBTOPICS · n, ⌕ and ⌄ ── */
      subtopics(host) {
        const id = `${uid}-subs`;
        const root = frag(host, `<section class="fp-sec fp-subs" tabindex="-1" aria-labelledby="${id}-h">
          <header class="fp-head"><h3 class="fp-label" id="${id}-h">${esc(COPY.subtopics)} <span class="fp-count"></span></h3>
            <span class="fp-tools">
              <button type="button" class="fp-tool fp-find" aria-label="${esc(COPY.findSubtopic)}" aria-expanded="false" aria-controls="${id}-q">${ICON.find}</button>
              <button type="button" class="fp-tool fp-all" aria-label="${esc(COPY.allSubtopics)}" aria-expanded="false">${ICON.down}</button>
            </span></header>
          <div class="fp-field fp-subfind" hidden><span class="fp-field-ico" aria-hidden="true">${ICON.find}</span>
            <input id="${id}-q" type="search" autocomplete="off" spellcheck="false" placeholder="${esc(COPY.findSubtopic)}" aria-label="${esc(COPY.findSubtopic)}"></div>
          <p class="fp-empty" hidden>${esc(COPY.pickTopicFirst)}</p>
          <div class="fp-chips" role="group" aria-labelledby="${id}-h"></div>
        </section>`);
        const count = root.querySelector(".fp-count"), find = root.querySelector(".fp-find"), all = root.querySelector(".fp-all");
        const field = root.querySelector(".fp-subfind"), input = field.querySelector("input");
        const empty = root.querySelector(".fp-empty"), box = root.querySelector(".fp-chips");
        rovingInit(box, "subs");
        const matches = () => {
          if (!st.topicID) return [];
          const rail = subOrder.arrange(subRail(st.topicID), st.topicID, (c) => c.name.toLowerCase());
          return ui.subSearch && ui.subQuery.trim() ? FO.filter(rail, ui.subQuery, (c) => c.name) : rail;
        };
        box.addEventListener("click", (e) => {
          const c = e.target.closest("button");
          if (!c) return;
          if (c.classList.contains("fp-more")) { ui.subAll = true; paint("subtopics"); all.focus(); return; }
          if (c.dataset.newSub !== undefined) { addSubtopic(c.dataset.newSub); closeSearch(false); return; }
          if (c.dataset.sub !== undefined) tapSubtopic(c.dataset.sub);
        });
        const closeSearch = (refocus) => {
          ui.subSearch = false; ui.subQuery = ""; input.value = "";
          paint("subtopics");
          if (refocus) find.focus();
        };
        find.addEventListener("click", () => {
          if (ui.subSearch) { closeSearch(true); return; }
          ui.subSearch = true; paint("subtopics"); input.focus();
        });
        all.addEventListener("click", () => { ui.subAll = !ui.subAll; paint("subtopics"); });
        input.addEventListener("input", () => { ui.subQuery = input.value; paint("subtopics"); });
        input.addEventListener("keydown", (e) => {
          if (e.key === "Escape") {
            e.preventDefault(); e.stopPropagation();
            if (input.value) { input.value = ""; ui.subQuery = ""; paint("subtopics"); } else closeSearch(true);
            return;
          }
          if (e.key !== "Enter") return;
          e.preventDefault();
          const q = input.value.trim();
          if (!q) return;
          const first = matches()[0];
          if (first) setSubtopic(first.name); else addSubtopic(q);
          closeSearch(false);
          input.blur();
          const on = box.querySelector(".fp-chip.is-on");
          (on || find).focus();
        });
        const stopWatch = watchWidth(box, () => draw());
        function draw() {
          const hadFocus = box.contains(document.activeElement);
          const t = st.topicID;
          count.textContent = t ? `· ${allSubs(t).length}` : "";
          empty.hidden = !!t;
          find.hidden = all.hidden = !t;
          field.hidden = !ui.subSearch || !t;
          find.setAttribute("aria-expanded", String(ui.subSearch));
          all.setAttribute("aria-expanded", String(ui.subAll));
          all.classList.toggle("is-open", ui.subAll);
          root.classList.toggle("is-all", ui.subAll);
          if (!t) { box.innerHTML = ""; return; }
          const pal = paletteOf(topicOf(t));
          box.style.setProperty("--fp-on", pal.deep);
          box.style.setProperty("--fp-tint", pal.tint);
          const list = matches();
          let html = list.map((c) => chip({ key: c.name, label: c.name, on: !!st.subtopic && eqi(st.subtopic, c.name),
            auto: c.fromPost, attr: "data-sub", tip: eqi(st.subtopic, c.name) ? `Just ${nameOf(t)}` : `${nameOf(t)} › ${c.name}` })).join("");
          const q = ui.subQuery.trim();
          if (ui.subSearch && q && !list.some((c) => eqi(c.name, q)) && formatName(q).length >= 2) {
            html += `<button type="button" class="fp-chip fp-chip-new" data-new-sub="${esc(formatName(q))}" tabindex="-1">${esc(COPY.addSubtopic(formatName(q), nameOf(t)))}</button>`;
          }
          html += `<button type="button" class="fp-more" tabindex="-1" hidden aria-label="Show every subtopic"></button>`;
          box.innerHTML = html;
          const more = box.querySelector(".fp-more");
          if (!ui.subAll && !(ui.subSearch && q)) clampRows(box, more);
          nudge(box, "subs");
          restoreRoving(box, "subs", hadFocus);
        }
        return { root, paint: draw, cleanup: stopWatch };
      },

      /* ── TAGS · n on: the field, its message, the chips ── */
      tags(host) {
        const id = `${uid}-tags`;
        const root = frag(host, `<section class="fp-sec fp-tags" tabindex="-1" aria-labelledby="${id}-h">
          <header class="fp-head"><h3 class="fp-label" id="${id}-h">${esc(COPY.tags)} <span class="fp-count"></span></h3></header>
          <div class="fp-field fp-tagfield"><span class="fp-field-ico" aria-hidden="true">#</span>
            <input id="${id}-q" type="text" autocomplete="off" autocapitalize="none" spellcheck="false" enterkeyhint="done"
              placeholder="${esc(words().tagPlaceholder || "Find or add a tag")}" aria-label="${esc(words().tagPlaceholder || "Find or add a tag")}" aria-describedby="${id}-msg">
            <button type="button" class="fp-add" disabled>${esc(COPY.add)}</button></div>
          <p class="fp-msg" id="${id}-msg" aria-live="polite"></p>
          <div class="fp-chips" role="group" aria-labelledby="${id}-h"></div>
          <button type="button" class="fp-expand" aria-expanded="false" hidden></button>
        </section>`);
        const count = root.querySelector(".fp-count"), input = root.querySelector("input"), addBtn = root.querySelector(".fp-add");
        const msg = root.querySelector(".fp-msg"), box = root.querySelector(".fp-chips"), expand = root.querySelector(".fp-expand");
        rovingInit(box, "tags");
        const MATCH_LIMIT = 40;             // more matches than anyone reads
        const shownTags = new Map();        // topic → what its row has shown
        let flashTimer = null;
        // Every tag there is: what typing searches and "All tags" lists.
        const everyTag = () => {
          const recent = st.topicID ? catalog.recentTags(st.topicID, st.subtopic) : [];
          // Every tag this sheet has held stays offered: one switched off stays in the row.
          const held = ledger.entries.map((e) => e.tag).filter((t) => !librarySet.has(t));
          return FO.tagRail(ledger.on, ledger.suggested, recent, held.length ? [...library, ...held] : library);
        };
        // The row: on, about this post, then likely ones, about ten in all.
        const rail = (every) => {
          const key = st.topicID || "";
          if (!shownTags.has(key)) shownTags.set(key, new Set());
          const shown = shownTags.get(key);
          const chips = FO.shortTagRail(every, shown);
          for (const c of chips) shown.add(c.tag);
          // Typed new, and switched on from the field, lead (newest first).
          for (const t of [...st.pinnedFirst].reverse()) tagOrder.insertFirst(t, key);
          for (const t of [...st.typedNew].reverse()) tagOrder.insertFirst(t, key);
          return tagOrder.arrange(chips, key, (c) => c.tag);
        };
        const run = () => {
          const raw = input.value;
          if (!raw.trim()) return;
          const out = enterTag(raw);
          input.value = ""; ui.tagQuery = "";
          ui.message = out.message || "";
          ui.flashTag = out.tag || null;
          clearTimeout(flashTimer);
          flashTimer = setTimeout(() => { ui.flashTag = null; const c = box.querySelector(".is-flash"); if (c) c.classList.remove("is-flash"); }, 1600);
          draw();
          input.focus();
          const c = out.tag && box.querySelector(`[data-tag="${CSS.escape(out.tag)}"]`);
          if (c && typeof c.scrollIntoView === "function") c.scrollIntoView({ block: "nearest", inline: "nearest" });
        };
        input.addEventListener("input", () => { ui.tagQuery = input.value; if (input.value) ui.message = ""; draw(); });
        input.addEventListener("keydown", (e) => {
          if (escField(e, input, () => { ui.tagQuery = ""; draw(); })) return;
          if (e.key === "Enter") { e.preventDefault(); run(); }
        });
        addBtn.addEventListener("click", () => { run(); });
        box.addEventListener("click", (e) => {
          const c = e.target.closest("[data-tag]");
          if (!c) return;
          ui.message = "";
          toggleTag(c.dataset.tag);
        });
        expand.addEventListener("click", () => { ui.tagAll = !ui.tagAll; draw(); });
        const stopWatch = watchWidth(box, () => draw());
        function draw() {
          const hadFocus = box.contains(document.activeElement);
          const n = ledger.on.length;
          count.textContent = `· ${n} ${COPY.on}`;
          addBtn.disabled = !input.value.trim();
          const q = ui.tagQuery.trim().replace(/^#+/, "");
          const every = everyTag();
          const row = rail(every);
          const list = q ? FO.filter(every, q, (c) => c.tag).slice(0, MATCH_LIMIT)
            : ui.tagAll ? [...every].sort((a, b) => FO.azCompare(a.tag, b.tag)) : row;
          msg.textContent = ui.message || (q && !list.length ? COPY.noTagMatch : "");
          msg.classList.toggle("is-hint", !ui.message);
          box.innerHTML = list.map((c) => chip({ key: c.tag, label: `#${c.tag}`, on: c.isOn, auto: c.sparkle,
            attr: "data-tag", tip: c.isOn ? `Switch #${c.tag} off` : `Switch #${c.tag} on` })).join("");
          if (ui.flashTag) { const f = box.querySelector(`[data-tag="${CSS.escape(ui.flashTag)}"]`); if (f) f.classList.add("is-flash"); }
          box.classList.toggle("is-box", ui.tagAll || !!q);
          if (!ui.tagAll && !q) clampRows(box, null);
          expand.hidden = !!q || (!ui.tagAll && every.length <= row.length);
          expand.setAttribute("aria-expanded", String(ui.tagAll));
          expand.innerHTML = ui.tagAll ? `${esc(COPY.fewerTags)} <span aria-hidden="true">⌃</span>` : `${esc(COPY.allTags(every.length))} <span aria-hidden="true">⌄</span>`;
          nudge(box, "tags");
          restoreRoving(box, "tags", hadFocus);
        }
        return { root, paint: draw, cleanup() { stopWatch(); clearTimeout(flashTimer); } };
      },

      /* ── SIDE QUEST ⓘ ── */
      sideQuest(host) {
        const id = `${uid}-quest`;
        const W = words();
        const steps = (W.sideQuestSteps || []).map(([h, l]) => `<li><b>${esc(h)}</b> ${esc(l)}</li>`).join("");
        const root = frag(host, `<section class="fp-sec fp-quest" tabindex="-1" aria-labelledby="${id}-h">
          <header class="fp-head"><h3 class="fp-label" id="${id}-h">${esc(COPY.sideQuest)}</h3>
            <button type="button" class="fp-tool fp-info" aria-label="${esc(COPY.aboutQuests)}" aria-expanded="false" aria-controls="${id}-pop">ⓘ</button>
            <span class="fp-hint">${esc(W.sideQuestHint || "")}</span></header>
          <div class="fp-pop" id="${id}-pop" hidden><p>${esc(W.sideQuestLine || "")}</p><p>${esc(W.sideQuestWhy || "")}</p><ol>${steps}</ol></div>
          <p class="fp-quest-line" hidden>${esc(W.sideQuestLine || "")}</p>
          <div class="fp-chips fp-wrap" role="group" aria-labelledby="${id}-h"></div>
        </section>`);
        const info = root.querySelector(".fp-info"), pop = root.querySelector(".fp-pop"), box = root.querySelector(".fp-chips");
        const line = root.querySelector(".fp-quest-line");
        rovingInit(box, "quests");
        info.addEventListener("click", () => { ui.popover = !ui.popover; draw(); });
        root.addEventListener("keydown", (e) => {
          if (e.key === "Escape" && ui.popover) { e.preventDefault(); e.stopPropagation(); ui.popover = false; draw(); info.focus(); }
        });
        box.addEventListener("click", (e) => {
          const c = e.target.closest("button");
          if (!c) return;
          if (c.classList.contains("fp-chip-new")) { try { o.onNewQuest && o.onNewQuest(); } catch { /* host's */ } return; }
          if (c.dataset.quest) toggleQuest(c.dataset.quest);
        });
        function draw() {
          const hadFocus = box.contains(document.activeElement);
          pop.hidden = !ui.popover;
          info.setAttribute("aria-expanded", String(ui.popover));
          line.hidden = quests.length > 0 || ui.popover;
          box.innerHTML = quests.map((q) => chip({ key: q.id, label: q.title || "Side quest", on: st.questIDs.has(q.id), auto: false, attr: "data-quest" })).join("")
            + `<button type="button" class="fp-chip fp-chip-new" tabindex="-1">${esc(COPY.newQuest)}</button>`;
          restoreRoving(box, "quests", hadFocus);
        }
        return { root, paint: draw };
      },

      /* ── TITLE ── */
      title(host) {
        const id = `${uid}-title`;
        const root = frag(host, `<div class="fp-sec fp-titlesec" tabindex="-1">
          <label class="fp-label" for="${id}">${esc(COPY.title)}</label>
          <input id="${id}" class="fp-title ph-no-capture" type="text" autocomplete="off" maxlength="300">
        </div>`);
        const input = root.querySelector("input");
        input.addEventListener("input", () => setTitle(input.value));
        input.addEventListener("blur", () => commitText());
        input.addEventListener("keydown", (e) => {
          if (escField(e, input, () => {}, { keep: true })) { commitText(); return; }
          if (e.key === "Enter" && !e.metaKey && !e.ctrlKey) {
            e.preventDefault();
            const note = mounted.get("note") && mounted.get("note").root.querySelector("textarea");
            if (note) note.focus();
          }
        });
        return { root, paint() { if (document.activeElement !== input && input.value !== st.title) input.value = st.title; } };
      },

      /* ── NOTE: a growing field; the date only with text ── */
      note(host) {
        const id = `${uid}-note`;
        const root = frag(host, `<div class="fp-sec fp-notesec" tabindex="-1">
          <label class="fp-label" for="${id}">${esc(COPY.note)}</label>
          <textarea id="${id}" class="fp-note ph-no-capture" rows="2" placeholder="${esc(words().notePlaceholder || "")}"></textarea>
          <label class="fp-date" hidden><span>${esc(COPY.noteDate)}</span><input type="date"></label>
        </div>`);
        const area = root.querySelector("textarea"), dateWrap = root.querySelector(".fp-date"), date = dateWrap.querySelector("input");
        const grow = () => { area.style.height = "auto"; area.style.height = `${Math.min(area.scrollHeight + 2, 320)}px`; };
        area.addEventListener("input", () => { setNote(area.value); grow(); });
        area.addEventListener("blur", () => commitText());
        area.addEventListener("keydown", (e) => { if (escField(e, area, () => {}, { keep: true })) commitText(); });
        date.addEventListener("change", () => setNoteDate(date.value));
        return { root, paint() {
          if (document.activeElement !== area && area.value !== st.note) { area.value = st.note; grow(); }
          paintNoteDateIn(dateWrap, date);
        } };
      },
    };
    function paintNoteDateIn(wrap, input) {
      wrap.hidden = !String(st.note ?? "").trim();
      if (input.value !== st.noteDate) input.value = st.noteDate;
    }
    function paintNoteDate() {
      const m = mounted.get("note");
      if (m) paintNoteDateIn(m.root.querySelector(".fp-date"), m.root.querySelector(".fp-date input"));
    }

    function unfold(open = true) {
      unfolded = mode === "new" ? true : !!open;
      paint("wheel", "readout");
    }

    function destroy() {
      if (destroyed) return;
      clearTimeout(timer); timer = null;
      for (const n of [...mounted.keys()]) unmount(n);
      destroyed = true;
    }

    flush();
    emitStatus();

    return {
      mount, values, baseline: () => ({ ...baselineValues }), status, snapshot, restore, applyLate,
      done, dismissed, destroy,
      select, pick, setSubtopic, tapSubtopic, addSubtopic, toggleTag, enterTag,
      setTitle, setNote, setNoteDate, commitText, toggleQuest, setQuests, applySuggestion, unfold,
      get changed() { return st.changedByPerson || ledger.anyChange || st.titleTouched || st.tagsTouched; },
      get closed() { return closed; },
      get mode() { return mode; },
      get entries() { return st.entries.slice(); },
    };
  }

  let serial = 0;
  const ICON = {
    find: `<svg viewBox="0 0 24 24" width="16" height="16" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/></svg>`,
    down: `<svg viewBox="0 0 24 24" width="16" height="16" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M6 9.5l6 6 6-6"/></svg>`,
  };

  return Object.freeze({ create, SECTIONS, COPY, because });
})();

if (typeof globalThis === "object") globalThis.FilingPanel = FilingPanel;
if (typeof module === "object" && module.exports) module.exports = { FilingPanel };
