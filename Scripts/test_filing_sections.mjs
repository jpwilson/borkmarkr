#!/usr/bin/env node
/**
 * Holds the web's filing-panel rules to the iPhone's.
 *
 *     node Scripts/test_filing_sections.mjs
 *
 * Scripts/fixtures/filing_sections_cases.json is what Core/QuickFile/
 * TagLedger.swift, FilingOrder.swift and QuickFileWheelList.swift answer,
 * written by Scripts/gen_filing_sections_fixture.swift --write (CI checks it is
 * current with --check). This runs docs/tag-ledger.js and docs/filing-order.js
 * over the same inputs and compares every field: the ledger's state after
 * every step, the rails, preselection, the tag field's outcomes and their
 * words, the tag library, the search, RailOrder, recent topics, the wheel's
 * list and the subtopics about a post. It also checks docs/words.js says the
 * tag field's three lines exactly as the Swift does.
 *
 * Loaded the way the browser loads them (classic scripts in one vm context):
 * taxonomy.js, the page's helper block, import.js and filing-suggest.js (for
 * postSubtopics, which ranks), then words.js, filing-order.js, tag-ledger.js.
 * One line per failure; exits 1 on any drift. It changes nothing.
 */
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (p) => fs.readFileSync(path.join(ROOT, p), "utf8");

function pageHelpers() {
  const html = read("docs/index.html");
  const from = html.indexOf("const ENT = {");
  const to = html.indexOf("/* ── Session ── */");
  if (from < 0 || to < 0 || to < from) {
    throw new Error("docs/index.html: couldn't find the helper block (const ENT … /* ── Session ── */) filing-suggest.js needs.");
  }
  return html.slice(from, to);
}

const ctx = vm.createContext({ TextDecoder, URL, Intl, console });
for (const [file, code] of [
  ["taxonomy.js", read("docs/taxonomy.js")],
  ["index.html helpers", pageHelpers()],
  ["import.js", read("docs/import.js")],
  ["filing-suggest.js", read("docs/filing-suggest.js")],
  ["words.js", read("docs/words.js")],
  ["filing-order.js", read("docs/filing-order.js")],
  ["tag-ledger.js", read("docs/tag-ledger.js")],
]) vm.runInContext(code, ctx, { filename: file });
const { FilingOrder, TagLedger, FilingMemory, FilingKeys, FilingSuggest, Words } =
  vm.runInContext("({ FilingOrder, TagLedger, FilingMemory, FilingKeys, FilingSuggest, Words })", ctx);

const doc = JSON.parse(read("Scripts/fixtures/filing_sections_cases.json"));
const NOW = doc.now; // seconds

/* JSON through and back, keys sorted, so objects from the vm compare by value. */
function canon(value) {
  if (Array.isArray(value)) return value.map(canon);
  if (value && typeof value === "object") {
    const out = {};
    for (const key of Object.keys(value).sort()) out[key] = canon(value[key]);
    return out;
  }
  return value === undefined ? null : value;
}
const J = (v) => JSON.stringify(canon(JSON.parse(JSON.stringify(v ?? null))));

let failures = 0, checks = 0, cases = 0;
function eq(actual, expected, message) {
  checks++;
  const a = J(actual), b = J(expected);
  if (a === b) return;
  failures++;
  const clip = (s) => (s.length > 600 ? s.slice(0, 600) + "…" : s);
  console.log(`FAIL ${message}\n     Swift ${clip(b)}\n     JS    ${clip(a)}`);
}

/* ── Constants and words ── */
eq(FilingOrder.LIKELY_LIMIT, doc.constants.likelyLimit, "likely limit");
eq(FilingOrder.RECENT_LIMIT, doc.constants.recentLimit, "recent limit");
eq(FilingOrder.TAG_LENGTH, doc.constants.tagLength, "tag length");

/* ── TagLedger ── */
function ledgerState(l, probes) {
  const probe = {};
  for (const raw of probes) {
    const e = l.entry(raw);
    probe[raw] = { isOn: l.isOn(raw), isAutomatic: l.isAutomatic(raw), origin: e ? e.origin : null };
  }
  return {
    on: l.on, removed: l.removed, suggested: l.suggested, yours: l.yours,
    automatic: l.entries.map((e) => e.tag).filter((t) => l.isAutomatic(t)),
    selected: l.selected, anyChange: l.anyChange,
    entries: l.entries.map(({ tag, origin, on, touched, held, wasOn }) => ({ tag, origin, on, touched, held, wasOn })),
    probes: probe,
  };
}

for (const c of doc.ledger) {
  cases++;
  const probes = c.probes || [];
  const fresh = () => TagLedger.make({ existing: c.existing || [], selected: c.selected ?? null });
  eq(ledgerState(fresh(), probes), c.expect.initial, `ledger "${c.name}": initial`);
  const l = fresh();
  c.steps.forEach((step, i) => {
    let result = null;
    const switchOn = step.switchOn ?? true;
    switch (step.op) {
      case "offer": result = l.offer(step.tags, step.origin, { switchOn }); break;
      case "offerByTopic": result = l.offerByTopic(step.byTopic, { switchOn }); break;
      case "select": result = l.selectionChanged(step.topic ?? null, { byPerson: step.byPerson ?? true }); break;
      case "noteChange": l.noteChange(); break;
      case "toggle": l.toggle(step.tag); break;
      case "enter": {
        const o = l.enter(step.raw, step.library || []);
        result = { kind: o.kind, tag: o.tag, message: o.message };
        break;
      }
      default: throw new Error(`unknown op ${step.op}`);
    }
    eq({ ...ledgerState(l, probes), result }, c.expect.steps[i], `ledger "${c.name}": step ${i + 1} (${step.op})`);
  });
  // clone() is independent: changing the copy leaves the original alone.
  const copy = l.clone();
  copy.toggle("zz-clone-probe");
  eq(l.isOn("zz-clone-probe"), false, `ledger "${c.name}": clone is independent`);
}

/* ── FilingOrder ── */
for (const c of doc.subtopicRail) {
  cases++;
  const rail = FilingOrder.subtopicRail(c.all, c.evidence, c.used);
  eq({ rail, preselected: FilingOrder.preselectedSubtopic(rail) }, c.expect, `subtopicRail "${c.name}"`);
}
for (const c of doc.shortTagRail) {
  cases++;
  const rail = FilingOrder.tagRail(c.on, c.suggested, c.recent, c.library);
  eq(FilingOrder.shortTagRail(rail, new Set(c.keep), c.limit).map((x) => x.tag), c.expect, `shortTagRail "${c.name}"`);
}
for (const c of doc.tagRail) {
  cases++;
  eq(FilingOrder.tagRail(c.on, c.suggested, c.recent, c.library), c.expect, `tagRail "${c.name}"`);
}
const wordsFor = { added: Words.tagAdded, switchedOn: Words.tagSwitchedOn, alreadyOn: Words.tagAlreadyOn };
for (const c of doc.tagEntry) {
  cases++;
  const on = new Set(c.on), yours = new Set(c.yours);
  const o = FilingOrder.tagEntry(c.raw, (t) => on.has(t), (t) => yours.has(t));
  eq({ kind: o.kind, tag: o.tag, message: o.message }, c.expect, `tagEntry "${c.name}"`);
  if (c.expect.message !== null) {
    eq(wordsFor[c.expect.kind](c.expect.tag), c.expect.message, `docs/words.js says "${c.expect.kind}" as the Swift does`);
  }
}
for (const c of doc.tagLibrary) {
  cases++;
  eq(FilingOrder.tagLibrary(c.lists, c.cap ?? null), c.expect, `tagLibrary "${c.name}"`);
}
for (const c of doc.filter) {
  cases++;
  eq(FilingOrder.filter(c.items, c.query), c.expect, `filter "${c.name}"`);
}
for (const c of doc.railOrder) {
  cases++;
  const order = FilingOrder.railOrder();
  const got = c.steps.map((step) => {
    if (step.op === "order") return order.order(step.fresh, step.key);
    if (step.op === "insertFirst") { order.insertFirst(step.id, step.key); return null; }
    const r = step.rail;
    return order.arrange(FilingOrder.tagRail(r.on, r.suggested, r.recent, r.library), step.key, (chip) => chip.tag).map((chip) => chip.tag);
  });
  eq(got, c.expect, `railOrder "${c.name}"`);
}

/* ── The wheel's list ── */
const memoryOf = (filings) => FilingMemory.build(
  filings.map(([categoryID, subcategory, hoursAgo]) => ({ categoryID, subcategory, creator: null, domain: null, at: (NOW - hoursAgo * 3600) * 1000 })),
  { now: NOW * 1000 });
const topicsOf = (c) => [...doc.taxonomy, ...(c.extraTopics || [])];

for (const c of doc.recentTopics) {
  cases++;
  const memory = memoryOf(c.filings);
  eq(c.limit === undefined ? FilingOrder.recentTopics(memory) : FilingOrder.recentTopics(memory, c.limit), c.expect, `recentTopics "${c.name}"`);
}
for (const c of doc.wheelList) {
  cases++;
  const lead = { kind: c.lead.kind, topicID: c.lead.topicID ?? null };
  eq(FilingOrder.wheelList({ lead, alsoGuess: c.alsoGuess ?? null, recents: c.recents, topics: topicsOf(c),
    recentLimit: c.recentLimit ?? FilingOrder.RECENT_LIMIT }), c.expect, `wheelList "${c.name}"`);
}
for (const c of doc.wheelFromRanking) {
  cases++;
  const ranking = { candidates: c.candidates, preselect: c.preselect ?? null };
  const guess = FilingOrder.wheelGuess(ranking);
  eq({ lead: FilingOrder.wheelLead(ranking), guess: guess ? guess.categoryID : null,
    entries: FilingOrder.wheelListFor(ranking, memoryOf(c.filings), topicsOf(c)) }, c.expect, `wheelFromRanking "${c.name}"`);
}

/* ── Subtopics about this post (ranks with the web's FilingSuggest) ── */
for (const c of doc.postSubtopics) {
  cases++;
  const items = c.history.map((h) => ({
    categoryID: h.categoryID, subcategory: h.subcategory ?? null,
    creator: h.url ? FilingKeys.creator(null, h.url) : null, domain: null,
    at: (NOW - h.hoursAgo * 3600 - 60) * 1000,
  }));
  const memory = FilingMemory.build(items, { now: NOW * 1000 });
  eq(FilingOrder.postSubtopics(c.input, memory, { ai: c.ai ?? null, now: NOW * 1000, suggest: FilingSuggest }), c.expect,
    `postSubtopics "${c.name}"`);
}

console.log(failures === 0
  ? `ok   filing sections: ${cases}/${doc.ledger.length + doc.subtopicRail.length + doc.tagRail.length + doc.shortTagRail.length + doc.tagEntry.length + doc.tagLibrary.length + doc.filter.length + doc.railOrder.length + doc.recentTopics.length + doc.wheelList.length + doc.wheelFromRanking.length + doc.postSubtopics.length} cases, ${checks} checks match the iPhone`
  : `\n${failures} of ${checks} checks failed.`);
process.exit(failures === 0 ? 0 : 1);
