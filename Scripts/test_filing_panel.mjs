#!/usr/bin/env node
/**
 * Tests for the filing panel's state (docs/filing-panel.js), the parts that
 * need no page: the status line, the patches written for each change, the
 * tag field's three answers, honest tags across a topic change, title and
 * note, snapshot/restore, and filing_source on done and dismissed.
 *
 *     node Scripts/test_filing_panel.mjs
 *
 * Loads docs/words.js, docs/filing-order.js, docs/tag-ledger.js and
 * docs/filing-panel.js into one context, as the page does. The DOM half is
 * walked in Chrome by Scripts/walk_filing_panel.mjs.
 */
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const ctx = vm.createContext({ setTimeout, clearTimeout, console, URL });
for (const f of ["docs/words.js", "docs/filing-order.js", "docs/tag-ledger.js", "docs/filing-panel.js"]) {
  vm.runInContext(fs.readFileSync(path.join(ROOT, f), "utf8"), ctx, { filename: f });
}
const { FilingPanel, Words } = vm.runInContext("({ FilingPanel, Words })", ctx);

let pass = 0, fail = 0;
const eq = (a, b) => JSON.stringify(a) === JSON.stringify(b);
function check(name, actual, expected) {
  if (eq(actual, expected)) { pass++; return; }
  fail++;
  console.log(`FAIL ${name}\n  expected ${JSON.stringify(expected)}\n  actual   ${JSON.stringify(actual)}`);
}

/* ── Made-up data ── */
const topics = [
  { id: "ai", name: "AI" }, { id: "tech", name: "Tech" }, { id: "fitness", name: "Fitness" },
  { id: "health", name: "Health" }, { id: "recipes", name: "Recipes" },
];
const SUBS = { ai: ["Agents", "Coding with AI", "Prompting", "Tools"], tech: ["Software", "Gadgets"], fitness: ["Mobility", "Running"], health: ["Sleep", "Stress"], recipes: ["Baking"] };
const cand = (categoryID, subcategory, reasons, extra = {}) => ({ categoryID, subcategory, reasons, altSubs: [], score: 20, creator: null, creatorPicks: 0, matched: null, ...extra });
const guess = { candidates: [cand("ai", "Agents", ["keyword"], { matched: "agents" }), cand("tech", null, ["keyword"], { matched: "repo" })], preselect: 0, evidence: "strong" };
const noGuess = { candidates: [cand("ai", null, ["habit"])], preselect: null, evidence: "none" };
const memory = { creators: {}, domains: {}, habits: [{ categoryID: "fitness", subcategory: "Mobility", recent: [2000] }, { categoryID: "recipes", subcategory: null, recent: [1000] }] };
const library = ["hips", "how-to", "sleep", "claude"];

function make(over = {}) {
  const writes = [], statuses = [];
  const panel = FilingPanel.create({
    mode: "new", createdHere: true,
    row: { id: "r1", url: "https://x.com/lenamarsh/status/1", title: "Lena Marsh on X", title_edited: false,
      category_id: "ai", subcategory: "Agents", filing_source: "automatic", tags: ["claude"], tags_edited: true, note_text: null, note_date: null },
    input: { url: "https://x.com/lenamarsh/status/1", title: "Lena Marsh on X", text: "agents #claude" },
    ranking: guess, memory, topics,
    topic: (id) => ({ id, name: topics.find((t) => t.id === id)?.name || id, hue: null, art: null, subs: SUBS[id] || [] }),
    catalog: { subs: (id) => SUBS[id] || [], used: () => [], recentTags: () => [] },
    libraryTags: library, postTags: ["claude"], guesserTags: { ai: ["orchestration"], tech: ["devtools"] },
    postSubtopics: { ai: ["Agents"] }, quests: [{ id: "q1", title: "Run a faster 10k" }], questIDs: [],
    fallbackTitle: () => "Lena Marsh on X", textPause: 60000,
    onWrite: (patch) => writes.push(patch), onStatus: (s) => statuses.push(s),
    ...over,
  });
  return { panel, writes, statuses, last: () => writes[writes.length - 1] };
}

/* ── Opening ── */
{
  const { panel, writes, statuses } = make();
  const s = panel.status();
  check("new: status is the guess", [s.kind, s.line], ["guess", Words.statusGuess]);
  check("new: the reason is about the post", s.reason, "the title mentions “agents”");
  check("new: onStatus at open", statuses.length, 1);
  check("new: opening tags written (post + this topic's guesser tags)", writes, [{ tags: ["claude", "orchestration"] }]);
  check("new: values", [panel.values().category_id, panel.values().subcategory, panel.values().filing_source], ["ai", "Agents", "automatic"]);
  check("new: wheel lead is the guess", panel.entries[0], { topicID: "ai", mark: "guess" });
  panel.destroy();
}
{
  const { panel } = make({ ranking: noGuess, row: { id: "r1", url: "https://x.com/a/status/1", title: "t", category_id: null, filing_source: "automatic", tags: [] } });
  check("no guess: Not filed yet", [panel.status().kind, panel.status().line], ["notFiled", Words.statusNotFiled]);
  check("no guess: wheel leads with Not filed", panel.entries[0], { topicID: null, mark: "none" });
  check("no guess: dismissed says so", panel.dismissed(), FilingPanel.COPY.notFiledToast);
}

/* ── A pick, then a subtopic ── */
{
  const { panel, writes, last } = make();
  writes.length = 0;
  panel.select("tech", "click");
  check("pick: patch (the new topic's guesser tag comes on, ai's goes off)", last(), { category_id: "tech", subcategory: null, filing_source: "user", tags: ["claude", "devtools"] });
  check("pick: status says Your pick", [panel.status().kind, panel.status().line], ["yours", Words.statusYours]);
  panel.setSubtopic("gadgets");
  check("subtopic: patch, spelt as the topic spells it", last(), { subcategory: "Gadgets" });
  panel.tapSubtopic("Gadgets");
  check("subtopic: tapping the chosen one clears it", last(), { subcategory: null });
  panel.select("ai", "click");
  check("back to the guess: its tags follow, its post subtopic returns", last(), { category_id: "ai", subcategory: "Agents", tags: ["claude", "orchestration"] });
  check("a turn is the person's: status stays Your pick", panel.status().kind, "yours");
  const n = writes.length;
  panel.select("fitness", "wheel");
  check("turning waits for the pause before writing", writes.length, n);
  panel.commitText();
  check("…and then writes", last(), { category_id: "fitness", subcategory: null, tags: ["claude"] });
  panel.destroy();
}

/* ── Tags ── */
{
  const { panel, last } = make();
  panel.toggleTag("claude");
  check("toggle off: patch", last(), { tags: ["orchestration"] });
  panel.toggleTag("hips");
  check("toggle a library tag on", last(), { tags: ["orchestration", "hips"] });
  let out = panel.enterTag("Croc");
  check("enter new", [out.kind, out.message], ["added", Words.tagAdded("croc")]);
  check("enter new: written", last(), { tags: ["orchestration", "hips", "croc"] });
  out = panel.enterTag("#croc");
  check("enter again", [out.kind, out.message], ["alreadyOn", Words.tagAlreadyOn("croc")]);
  out = panel.enterTag("how-to");
  check("enter a library tag", [out.kind, out.message], ["switchedOn", Words.tagSwitchedOn("how-to")]);
  check("enter a library tag: written", last().tags, ["orchestration", "hips", "croc", "how-to"]);
  out = panel.enterTag("desk, ,  sleep ");
  check("commas split; the last answer shows", [out.kind, out.tag], ["switchedOn", "sleep"]);
  check("commas split: both on", panel.values().tags.slice(-2), ["desk", "sleep"]);
  check("empty entry", panel.enterTag("  #  ").kind, "empty");
  check("tags_edited once touched", panel.values().tags_edited, true);
  check("an off chip stays offered: tags_removed", panel.values().tags_removed, ["claude"]);
  panel.destroy();
}
{
  // Honest tags: an untouched automatic tag of another topic goes off on a topic change.
  const { panel, last } = make();
  panel.select("tech", "click");
  check("topic change: ai's untouched guesser tag off, tech's on, the post's stays", last().tags, ["claude", "devtools"]);
  panel.select("ai", "click");
  check("back: ai's untouched guesser tag on again", panel.values().tags, ["claude", "orchestration"]);
  panel.toggleTag("orchestration");
  panel.toggleTag("orchestration");
  panel.select("tech", "click");
  check("a touched tag stays where the person put it", panel.values().tags, ["claude", "orchestration", "devtools"]);
  panel.destroy();
}

/* ── Title, note, side quest ── */
{
  const { panel, writes, last } = make();
  const n = writes.length;
  panel.setTitle("Three agents, one list");
  check("title: not written while typing", writes.length, n);
  panel.commitText();
  check("title: written on pause/blur", last(), { title: "Three agents, one list", title_edited: true });
  panel.setTitle("   ");
  panel.commitText();
  check("title: emptied saves the title made from the link", last(), { title: "Lena Marsh on X" });
  panel.setNote("Try it next sprint");
  panel.commitText();
  const w = last();
  check("note: text and a date", [w.note_text, /^\d{4}-\d\d-\d\d$/.test(w.note_date)], ["Try it next sprint", true]);
  panel.setNoteDate("2026-12-01");
  check("note date: written at once", last(), { note_date: "2026-12-01" });
  panel.setNote("");
  panel.commitText();
  check("note: emptied removes it", last(), { note_text: null, note_date: null });
  panel.toggleQuest("q1");
  check("side quest: on", last(), { quest_ids: ["q1"] });
  panel.toggleQuest("q1");
  check("side quest: off", last(), { quest_ids: [] });
  panel.destroy();
}

/* ── Snapshot and restore (Undo) ── */
{
  const { panel, last } = make();
  const snap = panel.snapshot();
  panel.select("fitness", "click");
  panel.setSubtopic("Running");
  panel.enterTag("croc");
  panel.setTitle("Mine now"); panel.commitText();
  panel.setNote("why"); panel.commitText();
  panel.toggleQuest("q1");
  panel.restore(snap);
  const v = panel.values(); delete v.tags_removed;
  check("restore: values are the snapshot's", v, snap.values);
  check("restore: the write puts each field back", last(), { category_id: "ai", subcategory: "Agents", filing_source: "automatic",
    tags: ["claude", "orchestration"], title: "Lena Marsh on X", title_edited: false, note_text: null, note_date: null, quest_ids: [] });
  check("restore: status is the guess again", panel.status().kind, "guess");
  panel.select("tech", "click");
  check("restore: still works after", panel.values().category_id, "tech");
  panel.destroy();
}

/* ── done and dismissed ── */
{
  const { panel, last } = make();
  check("done on an untouched guess: the toast", panel.done(), Words.savedTo("AI › Agents"));
  check("done makes the shown topic the person's", last(), { filing_source: "user" });
  check("closed: nothing more is written", (panel.select("tech", "click"), panel.values().category_id), "ai");
}
{
  const { panel, writes } = make();
  const n = writes.length;
  check("dismissed: the toast", panel.dismissed(), Words.savedTo("AI › Agents"));
  check("dismissed: an untouched guess stays automatic", [writes.length, panel.values().filing_source], [n, "automatic"]);
}
{
  const { panel, last } = make();
  panel.setTitle("typed");
  panel.dismissed();
  check("dismissed writes what is pending", last(), { title: "typed", title_edited: true });
}

/* ── Open mode ── */
{
  const open = (row, extra = {}) => make({ mode: "open", createdHere: false, row: { id: "r2", url: "https://x.com/a/status/2", title: "Saved", title_edited: true,
    tags_edited: true, note_text: null, ...row }, ...extra });
  let { panel, writes } = open({ category_id: "ai", subcategory: "Agents", filing_source: "user", tags: ["agents"] });
  check("open: filed earlier and unchanged says Filed by you", [panel.status().kind, panel.status().line], ["filedByYou", Words.statusFiledByYou]);
  check("open: nothing written at open; post tags offered, not on", [writes.length, panel.values().tags], [0, ["agents"]]);
  check("open: wheel lead is yours", panel.entries[0], { topicID: "ai", mark: "yours" });
  panel.setSubtopic("Tools");
  check("open: a change is Your pick", panel.status().kind, "yours");
  panel.destroy();
  ({ panel, writes } = open({ category_id: "tech", subcategory: null, filing_source: "automatic", tags: [] }));
  check("open: an automatic filing reads as a guess", panel.status().kind, "guess");
  check("open: today's guess follows the save's own filing", panel.entries.slice(0, 2), [{ topicID: "tech", mark: "guess" }, { topicID: "ai", mark: "guess" }]);
  panel.done();
  check("open: Done confirms it", writes[writes.length - 1], { filing_source: "user" });
}

/* ── Late answers ── */
{
  const { panel } = make();
  const late = { candidates: [cand("health", "Sleep", ["ai"]), ...guess.candidates], preselect: 0, evidence: "strong" };
  panel.applyLate({ ranking: late, ai: { topic: "health", subtopic: "sleep", confidence: "high" } });
  check("late, untouched: the wheel re-deals", [panel.values().category_id, panel.values().subcategory, panel.entries[0].topicID], ["health", "Sleep", "health"]);
  check("late, untouched: no chip (it is what is shown)", panel.status().ai, null);
  check("late, untouched: still the app's guess", panel.values().filing_source, "automatic");
  panel.destroy();
}
{
  const { panel } = make();
  panel.select("tech", "click");
  const late = { candidates: [cand("health", "Sleep", ["ai"])], preselect: 0, evidence: "strong" };
  panel.applyLate({ ranking: late, ai: { categoryID: "health", subcategory: "Sleep", confidence: "high", tags: ["sleep"] } });
  check("late, touched: nothing moves", panel.values().category_id, "tech");
  check("late, touched: the chip", panel.status().ai, { topicID: "health", subtopic: "Sleep", line: "✨ AI suggests Health › Sleep" });
  panel.applySuggestion();
  check("the chip applied: topic, subtopic and its tags", [panel.values().category_id, panel.values().subcategory, panel.values().tags.includes("sleep"), panel.status().ai],
    ["health", "Sleep", true, null]);
  panel.destroy();
}

console.log(`${fail ? "FAILED" : "ok"}: ${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
