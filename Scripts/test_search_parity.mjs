process.env.TZ = "UTC";   // the fixture's days
import fs from "node:fs";
import vm from "node:vm";
import assert from "node:assert/strict";
const html = fs.readFileSync("docs/index.html", "utf8");
const fold = s => String(s || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().trim();
const c = vm.createContext({ fold, topicFor: id => ({ name: id }) });
vm.runInContext(html.slice(html.indexOf("const SCOPES ="), html.indexOf("/* ── Opens")), c);
const row = { _blob: "hip strength mobility cafe", tags: ["mobility"], subcategory: null };
for (const query of ["hip mobility", "MOBILITY  hip", "café", ""]) {
  assert.equal(c.matchesQuery(row, c.searchParts(query), new Set()), true);
}
assert.equal(c.matchesQuery(row, c.searchParts("hip mobility"), new Set(["tags"])), false);
assert.equal(c.matchesQuery(row, c.searchParts("hip unknown"), new Set()), false);
// The shared cases: the iPhone answers the same (Scripts/test_search.swift).
const cases = JSON.parse(fs.readFileSync("Scripts/fixtures/search_cases.json", "utf8"));
const now = new Date(cases.now);
const rows = cases.items.map(i => ({ id: i.id, title: i.title, category_id: i.topic, subcategory: i.subtopic, tags: i.tags,
  note_text: i.note, saved_at: i.saved, _blob: fold([i.title, i.note, i.topic, i.subtopic, ...i.tags].filter(Boolean).join(" ")) }))
  .sort((a, b) => b.saved_at.localeCompare(a.saved_at));
for (const k of cases.cases) {
  const parts = c.searchParts(k.query, now);
  const got = rows.filter(r => c.matchesQuery(r, parts, new Set(k.scopes || []), now))
    .map(r => [c.searchScore(r, parts), r]).sort((a, b) => b[0] - a[0]).map(([, r]) => r.id);
  assert.deepEqual(got, k.expect, `“${k.query}” ${(k.scopes || []).join("+")}`);
}
const selector = {};
c.esc = x => x;
c.TAXONOMY = [{id:"z",name:"Zulu"},{id:"a",name:"Alpha"}];
c.myTopics = () => [{id:"custom.b",name:"Beta"}];
vm.runInContext(html.slice(html.indexOf("function fillTopicSelect("), html.indexOf("function openAdd(")), c);
c.fillTopicSelect(selector, "custom.b");
assert.ok(selector.innerHTML.indexOf(">Alpha<") < selector.innerHTML.indexOf(">Beta<"));
assert.ok(selector.innerHTML.indexOf(">Beta<") < selector.innerHTML.indexOf(">Zulu<"));
assert.match(selector.innerHTML, /custom.b" selected/);
console.log("Search parity and mixed custom/built-in A–Z selector passed.");
