"use strict";
/* Port of Core/QuickFile/FilingOrder.swift (the order of the Subtopics and
 * Tags rails, their search, the tag field's outcomes, which subtopics are
 * about this post), of RailOrder (a rail's order frozen while the sheet is
 * up) and of Core/QuickFile/QuickFileWheelList.swift (the list the wheel
 * turns through). The iPhone and the web must agree: Scripts/fixtures/
 * filing_sections_cases.json is what the Swift answers (written by
 * Scripts/gen_filing_sections_fixture.swift) and Scripts/test_filing_sections.mjs
 * holds this file to it. Pure: no DOM, no storage, no network.
 *
 * Shapes (the web's equivalents of the Swift types):
 *   memory     FilingMemory as docs/filing-suggest.js builds it:
 *              {creators, domains, habits: [{categoryID, subcategory, recent: [seconds, newest first]}]}
 *   ranking    FilingSuggest.rank()'s answer: {candidates: [{categoryID, subcategory,
 *              reasons: ["yours"|"guess"|"keyword"|…], altSubs, …}], preselect: 0|null}
 *   input      FilingSuggest.rank()'s input: {url, title, text, description, author, ocrText}
 *   topics     every topic that may appear on the wheel: [{id, name}] (TAXONOMY rows,
 *              plus your own topics in the same shape)
 *   outcome    the tag field's answer: {kind: "added"|"switchedOn"|"alreadyOn"|"empty",
 *              tag: string|null, message: string|null}
 *   wheel entry {topicID: string|null (null = "Not filed yet"), mark: "guess"|"yours"|"none"}
 *
 * Only postSubtopics needs another module: FilingSuggest.rank, passed in as
 * `options.suggest` or looked up on globalThis at call time.
 */
const FilingOrder = (() => {

  /* ── Parity helpers (FilingParity, Platform.isSiteName, QuickFileRefine.cleanTag) ── */

  /* Swift's CharacterSet.whitespacesAndNewlines: Unicode Z* plus U+0009–U+000D and U+0085. */
  const WHITESPACE = new Set([
    0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20, 0x85, 0xA0, 0x1680,
    0x2000, 0x2001, 0x2002, 0x2003, 0x2004, 0x2005, 0x2006, 0x2007, 0x2008, 0x2009, 0x200A,
    0x2028, 0x2029, 0x202F, 0x205F, 0x3000,
  ]);
  const isSpace = (ch) => WHITESPACE.has(ch.codePointAt(0));

  /** `trimmingCharacters(in: .whitespacesAndNewlines)`. */
  function trim(raw) {
    const cps = [...String(raw ?? "")];
    let start = 0, end = cps.length;
    while (start < end && isSpace(cps[start])) start++;
    while (end > start && isSpace(cps[end - 1])) end--;
    return cps.slice(start, end).join("");
  }

  /** Trimmed and lowercased: how the library keys tags and subtopics. */
  const key = (value) => trim(value).toLowerCase();

  /** Code-point order (FilingParity.less). */
  function compare(a, b) {
    if (a === b) return 0;
    const x = [...a], y = [...b];
    const n = Math.min(x.length, y.length);
    for (let i = 0; i < n; i++) {
      const p = x[i].codePointAt(0), q = y[i].codePointAt(0);
      if (p !== q) return p < q ? -1 : 1;
    }
    return x.length < y.length ? -1 : x.length > y.length ? 1 : 0;
  }

  /* `localizedStandardCompare` in en_US: case-blind first, numeric, then a
     forced order (lowercase before capitals). ICU's "en" collation with
     numeric digits gives the same order; code points break what's left. */
  const collator = typeof Intl === "object" && Intl.Collator ? new Intl.Collator("en", { numeric: true }) : null;
  function azCompare(a, b) {
    const order = collator ? collator.compare(a, b) : 0;
    return order || compare(a, b);
  }

  /* `folding(options: [.caseInsensitive, .diacriticInsensitive])`, then
     trimmed: case folded (ß → ss, ﬁ → fi), accents dropped. */
  function fold(value) {
    const s = String(value ?? "").normalize("NFD").toUpperCase().toLowerCase()
      .normalize("NFD").replace(/\p{M}/gu, "").normalize("NFC");
    return trim(s);
  }

  const PLATFORM_NAMES = ["x", "instagram", "tiktok", "youtube", "shorts", "threads", "pinterest", "grok", "web"];
  /** Site names that sneak in as tags or authors (Platform.isSiteName). */
  function isSiteName(raw) {
    const v = key(raw);
    if (v.includes("formerly twitter")) return true;
    if (v === "twitter" || v === "x.com") return true;
    if (v === "youtube shorts" || v === "youtu.be") return true;
    return PLATFORM_NAMES.includes(v);
  }

  const TAG_LENGTH = 30;
  const segmenter = typeof Intl === "object" && Intl.Segmenter ? new Intl.Segmenter("en", { granularity: "grapheme" }) : null;
  const characters = (s) => (segmenter ? [...segmenter.segment(s)].map((x) => x.segment) : [...s]);

  /** "#Morning  Run " → "morning run": every # out, lowercased, runs of
      space made one, at most 30 characters; null when nothing is left
      (QuickFileRefine.cleanTag). */
  function cleanTag(raw) {
    const words = [];
    let word = "";
    for (const ch of String(raw ?? "").replace(/#/g, "").toLowerCase()) {
      if (isSpace(ch)) { if (word) words.push(word); word = ""; } else word += ch;
    }
    if (word) words.push(word);
    let tag = characters(words.join(" ")).slice(0, TAG_LENGTH).join("");
    tag = tag.replace(/^[ \t   -   　]+|[ \t   -   　]+$/gu, "");
    return tag || null;
  }

  /* ── Subtopics ── */

  const LIKELY_LIMIT = 3;

  /** The Subtopics rail: the likely ones first (at most three: `evidence`,
      about this post, ✨; then `used`, the ones you use most here), then
      every other name of `all` A–Z. Matched ignoring case, spelt as `all`
      spells them, each once. → [{name, likely, fromPost}] */
  function subtopicRail(all = [], evidence = [], used = []) {
    const canonical = new Map();
    for (const name of all || []) if (!canonical.has(key(name))) canonical.set(key(name), name);
    const out = [];
    const seen = new Set();
    for (const [names, fromPost] of [[evidence || [], true], [used || [], false]]) {
      for (const name of names) {
        if (out.length >= LIKELY_LIMIT) continue;
        const k = key(name);
        if (!canonical.has(k) || seen.has(k)) continue;
        seen.add(k);
        out.push({ name: canonical.get(k), likely: true, fromPost });
      }
    }
    const rest = [...canonical].filter(([k]) => !seen.has(k)).map(([, name]) => name).sort(azCompare);
    for (const name of rest) out.push({ name, likely: false, fromPost: false });
    return out;
  }

  /** The subtopic to preselect: the first chip about this post, or null.
      A subtopic you merely use is never picked by itself. */
  function preselectedSubtopic(rail) {
    const chip = (rail || []).find((c) => c.fromPost);
    return chip ? chip.name : null;
  }

  /** Every topic's subtopics that are about this post, best first:
      FilingSuggest.rank over the memory's creators only (never websites or
      habits), each candidate's subtopic then its altSubs. → {topicID: [names]}.
      options: {ai, taxonomyOrder, now, suggest}; `taxonomyOrder` defaults to
      every built-in topic id; `suggest` defaults to globalThis.FilingSuggest. */
  function postSubtopics(input, memory, { ai = null, taxonomyOrder = null, now = Date.now(), suggest = null } = {}) {
    const rank = (suggest || globalThis.FilingSuggest).rank;
    const order = taxonomyOrder || (typeof TAXONOMY !== "undefined" ? TAXONOMY.map((t) => t.id) : []);
    const aboutThePost = { creators: (memory && memory.creators) || Object.create(null), domains: Object.create(null), habits: [] };
    const ranking = rank(input, aboutThePost, { ai, taxonomyOrder: order, now, limit: order.length });
    const out = {};
    for (const c of ranking.candidates || []) {
      const subs = [...(c.subcategory ? [c.subcategory] : []), ...(c.altSubs || [])];
      if (subs.length) out[c.categoryID] = subs;
    }
    return out;
  }

  /* ── Tags ── */

  /** The Tags rail: the tags that are on, then the suggestions for this post
      (✨), then tags you used recently in this topic, then every tag in your
      library A–Z. Lowercased and trimmed, each once. A site name is never
      offered, but one that is on stays. A tag on and suggested wears ✨ too.
      → [{tag, isOn, sparkle, group: "on"|"suggested"|"recent"|"library"}] */
  function tagRail(on = [], suggested = [], recent = [], library = []) {
    const sparkly = new Set((suggested || []).map(key));
    const out = [];
    const seen = new Set();
    const add = (tags, group, offered) => {
      for (const raw of tags) {
        const tag = key(raw);
        if (!tag || (offered && isSiteName(tag)) || seen.has(tag)) continue;
        seen.add(tag);
        out.push({ tag, isOn: group === "on", sparkle: sparkly.has(tag), group });
      }
    };
    add(on || [], "on", false);
    add(suggested || [], "suggested", true);
    add(recent || [], "recent", true);
    add([...(library || [])].sort(azCompare), "library", true);
    return out;
  }

  const TAG_LIMIT = 10;

  /** The row a person sees, cut from tagRail: every tag that is on,
      everything in `keep` (already shown on this sheet, so a chip never goes
      from under the pointer), every suggestion for this post, then tags used
      recently in this topic, until `limit` are offered. The library is never
      listed here: typing searches it and "All tags" shows it. */
  function shortTagRail(rail, keep = new Set(), limit = TAG_LIMIT) {
    const kept = keep instanceof Set ? keep : new Set(keep);
    let offered = rail.filter((c) => !c.isOn && kept.has(c.tag)).length;
    return rail.filter((c) => {
      if (c.isOn || kept.has(c.tag)) return true;
      if (c.group === "library" || offered >= limit) return false;
      offered++;
      return true;
    });
  }

  const MESSAGES = Object.freeze({
    added: (tag) => `Added #${tag}`,
    switchedOn: (tag) => `#${tag} is one of your tags. Switched on.`,
    alreadyOn: (tag) => `#${tag} is already on this save.`,
  });

  /** An outcome with its line under the field (TagEntryOutcome). */
  function outcome(kind, tag = null) {
    return Object.freeze({ kind, tag: kind === "empty" ? null : tag, message: kind === "empty" ? null : MESSAGES[kind](tag) });
  }

  /** The tag field's outcome for `raw`, changing nothing: "alreadyOn" when
      isOn(tag), "switchedOn" when yours(tag) (your library, or a tag this
      save had or you typed), "added" otherwise, "empty" when nothing's left
      after cleanTag. TagLedger.enter applies it. */
  function tagEntry(raw, isOn, yours) {
    const tag = cleanTag(raw);
    if (!tag) return outcome("empty");
    if (isOn(tag)) return outcome("alreadyOn", tag);
    return yours(tag) ? outcome("switchedOn", tag) : outcome("added", tag);
  }

  /** Every tag in a library (`tagLists`: one array of tags per bookmark),
      cleaned and once each: the `cap` most used (ties A–Z by code point),
      returned A–Z. No cap keeps them all. */
  function tagLibrary(tagLists, cap = null) {
    const counts = new Map();
    for (const tags of tagLists || []) {
      for (const tag of new Set((tags || []).map(key))) {
        if (tag) counts.set(tag, (counts.get(tag) || 0) + 1);
      }
    }
    let kept = [...counts.keys()];
    if (cap !== null && cap !== undefined && kept.length > cap) {
      kept = [...counts].sort((a, b) => (b[1] - a[1]) || compare(a[0], b[0]))
        .slice(0, Math.max(0, cap)).map(([tag]) => tag);
    }
    return kept.sort(azCompare);
  }

  /* ── Search ── */

  /** The rails' search: names starting with `query` first, then those that
      contain it, each group in the order given. Ignores case, accents,
      surrounding space and every "#". An empty query keeps everything.
      `name` reads an item's name (default: the item itself). */
  function filter(items, query, name = (x) => x) {
    const needle = fold(String(query ?? "").replace(/#/g, ""));
    if (!needle) return [...(items || [])];
    const starts = [], contains = [];
    for (const item of items || []) {
      const hay = fold(name(item));
      if (hay.startsWith(needle)) starts.push(item);
      else if (hay.includes(needle)) contains.push(item);
    }
    return [...starts, ...contains];
  }

  /* ── RailOrder ── */

  /** Keeps each rail's order fixed while the sheet is up, so a chip never
      moves under the pointer: the first order shown for a key (a topic id)
      is kept; later calls keep those where they were, drop the ones that
      went, add new ones at the end, except tags typed new (insertFirst),
      which lead, newest first. One per sheet. */
  function railOrder() {
    const shown = new Map();
    const pinnedFirst = new Map();
    function order(fresh, forKey) {
      const firsts = (pinnedFirst.get(forKey) || []).filter((id) => fresh.includes(id));
      const before = shown.get(forKey) || [];
      const kept = before.filter((id) => fresh.includes(id) && !firsts.includes(id));
      const added = fresh.filter((id) => !before.includes(id) && !firsts.includes(id));
      const row = [...firsts, ...kept, ...added];
      shown.set(forKey, row);
      return row;
    }
    function arrange(chips, forKey, id) {
      const byID = new Map();
      for (const chip of chips) if (!byID.has(id(chip))) byID.set(id(chip), chip);
      return order(chips.map(id), forKey).filter((x) => byID.has(x)).map((x) => byID.get(x));
    }
    function insertFirst(id, forKey) {
      const list = (pinnedFirst.get(forKey) || []).filter((x) => x !== id);
      list.unshift(id);
      pinnedFirst.set(forKey, list);
    }
    return Object.freeze({ order, arrange, insertFirst });
  }

  /* ── The wheel's list (QuickFileWheelList) ── */

  const RECENT_LIMIT = 6;

  /** What leads the wheel for a ranking: its preselected candidate, "yours"
      (✓) when that candidate's first reason is "yours", "guess" (✨)
      otherwise; "unfiled" when nothing is preselected.
      → {kind: "guess"|"yours"|"unfiled", topicID: string|null} */
  function wheelLead(ranking) {
    const c = wheelGuess(ranking);
    if (!c) return { kind: "unfiled", topicID: null };
    return { kind: (c.reasons || [])[0] === "yours" ? "yours" : "guess", topicID: c.categoryID };
  }

  /** The preselected candidate itself (for the status line's reason), or null. */
  function wheelGuess(ranking) {
    const i = ranking ? ranking.preselect : null;
    const list = (ranking && ranking.candidates) || [];
    return Number.isInteger(i) && i >= 0 && i < list.length ? list[i] : null;
  }

  /** The topics you filed into, most recent filing first, each once, at
      most `limit`. Ties (same second) go A–Z by id. */
  function recentTopics(memory, limit = RECENT_LIMIT) {
    const habits = ((memory && memory.habits) || []).filter((h) => h.recent && h.recent.length)
      .sort((a, b) => (b.recent[0] - a.recent[0]) || compare(a.categoryID, b.categoryID));
    const out = [];
    for (const h of habits) {
      if (out.includes(h.categoryID)) continue;
      out.push(h.categoryID);
      if (out.length === limit) break;
    }
    return out;
  }

  /** The wheel's list: the lead (or "Not filed yet"), then `alsoGuess`
      (✨, editing a save whose filing differs from today's guess), then up
      to `recentLimit` of `recents` that are in `topics`, then every other
      topic A–Z by name. Each topic once. → [{topicID, mark}] */
  function wheelList({ lead, alsoGuess = null, recents = [], topics = [], recentLimit = RECENT_LIMIT }) {
    const out = [];
    const seen = new Set();
    if (lead && lead.kind !== "unfiled" && lead.topicID) {
      out.push({ topicID: lead.topicID, mark: lead.kind === "yours" ? "yours" : "guess" });
      seen.add(lead.topicID);
    } else {
      out.push({ topicID: null, mark: "none" });
    }
    if (alsoGuess && !seen.has(alsoGuess)) {
      seen.add(alsoGuess);
      out.push({ topicID: alsoGuess, mark: "guess" });
    }
    const known = new Set(topics.map((t) => t.id));
    let added = 0;
    for (const id of recents) {
      if (added >= recentLimit || !known.has(id) || seen.has(id)) continue;
      seen.add(id);
      out.push({ topicID: id, mark: "none" });
      added++;
    }
    const rest = topics.filter((t) => !seen.has(t.id))
      .sort((a, b) => (a.name === b.name ? 0 : azCompare(a.name, b.name)) || compare(a.id, b.id));
    for (const t of rest) {
      if (seen.has(t.id)) continue;
      seen.add(t.id);
      out.push({ topicID: t.id, mark: "none" });
    }
    return out;
  }

  /** wheelList straight from a ranking and a memory: the usual call. */
  function wheelListFor(ranking, memory, topics) {
    // Two spare, for the lead and an alsoGuess that wheelList drops.
    return wheelList({ lead: wheelLead(ranking), recents: recentTopics(memory, RECENT_LIMIT + 2), topics });
  }

  return Object.freeze({
    LIKELY_LIMIT, RECENT_LIMIT, TAG_LENGTH, TAG_LIMIT, MESSAGES,
    subtopicRail, preselectedSubtopic, postSubtopics,
    tagRail, shortTagRail, tagEntry, tagLibrary, outcome,
    filter, railOrder,
    wheelLead, wheelGuess, recentTopics, wheelList, wheelListFor,
    // Shared with TagLedger and the tests.
    key, trim, cleanTag, isSiteName, azCompare, compare, fold,
  });
})();

if (typeof globalThis === "object") globalThis.FilingOrder = FilingOrder;
if (typeof module === "object" && module.exports) module.exports = { FilingOrder };
