#!/usr/bin/env node
/* docs/plan.js: what my_plan() means for the library, and that a server which
   cannot answer changes nothing.   node Scripts/test_plan.mjs */
import fs from "node:fs";
import vm from "node:vm";
import assert from "node:assert/strict";

const context = vm.createContext({ Date, JSON });
vm.runInContext(fs.readFileSync(new URL("../docs/plan.js", import.meta.url), "utf8"), context);
const { Plan } = context;
let n = 0;
const test = async (name, fn) => { await fn(); n++; console.log(`  ok   ${name}`); };
const same = (a, b, m) => assert.deepEqual(JSON.parse(JSON.stringify(a ?? null)), b, m);

const row = (i, extra = {}) => ({ id: `b${String(i).padStart(4, "0")}`, deleted_at: null,
  arrived_at: new Date(Date.UTC(2027, 0, 1) + i * 60_000).toISOString(), saved_at: "2020-01-01T00:00:00Z", ...extra });
const ids = (from, to) => Array.from({ length: to - from }, (_, k) => row(from + k).id);
const free = (live_ids, extra = {}) => Plan.parse({ unlimited: false, reason: "free", limit: 100, live_ids, waiting: 0,
  plan: null, expires_at: null, auto_renew: null, sales_on: true, ...extra });
const unlimited = (extra = {}) => Plan.parse({ unlimited: true, reason: "limits_off", limit: null, live_ids: null, waiting: 0,
  plan: null, expires_at: null, auto_renew: null, sales_on: false, ...extra });
const waiting = (plan, rows) => [...Plan.waitingIDs(plan, rows)].sort();

console.log("Waiting");
const lib = Array.from({ length: 103 }, (_, i) => row(i));
await test("no plan, or an unlimited one: nothing waits, whatever the size", () => {
  same(waiting(null, lib), []); same(waiting(unlimited(), lib), []);
});
await test("past the limit, exactly the ones the server left out wait", () =>
  same(waiting(free(ids(0, 100)), lib), ids(100, 103)));
await test("a save the server has not heard of is live while there is room", () =>
  same(waiting(free(ids(0, 99)), [...lib.slice(0, 99), row(500, { arrived_at: undefined })]), []));
await test("…and waits when there is none", () =>
  same(waiting(free(ids(0, 100)), [...lib.slice(0, 100), row(500, { arrived_at: undefined })]), ["b0500"]));
await test("deleting a live one lets the longest-waiting in, by arrival and not by saved date", () => {
  const rows = lib.map((r, i) => i === 7 ? { ...r, deleted_at: "2027-01-02T00:00:00Z" } : i === 102 ? { ...r, saved_at: "1999-01-01T00:00:00Z" } : r);
  same(waiting(free(ids(0, 100)), rows), ids(101, 103));
});
await test("…and Undo puts it back where it was", () => same(waiting(free(ids(0, 100)), lib), ids(100, 103)));
await test("a delete makes room for the queue before a brand-new save", () => {
  const rows = [...lib.map((r, i) => i === 7 ? { ...r, deleted_at: "x" } : r), row(1, { id: "a-new", arrived_at: undefined })];
  same(waiting(free(ids(0, 100)), rows), ["a-new", "b0101", "b0102"]);
});
await test("a live bookmark this browser has not loaded yet still holds its place", () =>
  same(waiting(free(ids(0, 100)), lib.slice(50)), ids(100, 103)));
await test("how many of an import would wait", () => {
  assert.equal(Plan.wouldWait(free([]), 90, 400), 390); assert.equal(Plan.wouldWait(free([]), 100, 3), 3);
  assert.equal(Plan.wouldWait(free([]), 10, 5), 0); assert.equal(Plan.wouldWait(unlimited(), 5000, 5000), 0); assert.equal(Plan.wouldWait(null, 5000, 1), 0);
});

console.log("Words");
await test("the notice links to pricing only while Pro is on sale", () => {
  same(Plan.notice(free([]), 1), { title: "1 bookmark waiting", line: "Your 100 are full. Go Pro or make room.", href: "/pricing/?from=web-limit", go: "See plans" });
  assert.equal(Plan.notice(free([], { sales_on: false }), 3).href, null);
  same([Plan.notice(free([]), 0), Plan.notice(unlimited(), 3), Plan.notice(null, 3)], [null, null, null]);
});
await test("the You row stays as it is until Pro is on sale", () => {
  same([Plan.youRow(null), Plan.youRow(unlimited()), Plan.youRow(free([], { sales_on: false }))], [null, null, null]);
});
await test("free, early, and no limit right now", () => {
  const f = Plan.youRow(free([]), { live: 42, waiting: 0 });
  assert.equal(f.line, "42 of 100 bookmarks"); assert.equal(f.href, "/pricing/?from=web-you");
  assert.equal(Plan.youRow(free([]), { live: 100, waiting: 3 }).line, "100 of 100 bookmarks · 3 waiting");
  const e = Plan.youRow(unlimited({ reason: "early", sales_on: true }));
  assert.equal(e.line, "Unlimited, free, because you were early."); assert.equal(e.href, null);
  assert.equal(Plan.youRow(unlimited({ sales_on: true })).href, null);
});
await test("Pro says when it renews, ends or is overdue, and who paid sees it even with sales off", () => {
  const now = Date.UTC(2027, 0, 1), at = "2027-02-03T12:00:00Z", on = new Date(at).toLocaleDateString(undefined, { day: "numeric", month: "short", year: "numeric" });
  const pro = (x) => unlimited({ reason: "purchase", plan: "yearly", expires_at: at, auto_renew: true, ...x });
  assert.equal(Plan.youRow(pro(), {}, now).line, `Yearly. Renews ${on}.`);
  assert.equal(Plan.youRow(pro({ auto_renew: false, plan: "monthly" }), {}, now).line, `Monthly. Ends ${on}.`);
  assert.match(Plan.youRow(pro(), {}, Date.UTC(2027, 1, 5)).line, /Was due .* Apple/);
  const life = Plan.youRow(pro({ plan: "lifetime", expires_at: null, auto_renew: null }), {}, now);
  assert.equal(life.line, "Lifetime. Nothing to renew."); assert.equal(life.href, null);
  assert.equal(Plan.youRow(pro(), {}, now).href, Plan.MANAGE_URL);
});

console.log("Reading the plan");
function store({ answer, saved = {}, user = "u1" }) {
  const s = { saved, user, calls: 0, now: 1e12, answer };
  s.plans = new Plan.PlanStore({ session: () => s.user ? { user_id: s.user } : null,
    request: async (path, o) => { s.calls++; assert.equal(path, "/rest/v1/rpc/my_plan"); assert.equal(o.method, "POST"); return s.answer(); },
    read: (k) => saved[k] ?? null, write: (k, v) => { saved[k] = v; }, remove: (k) => { delete saved[k]; }, clock: () => s.now });
  return s;
}
const raw = { unlimited: false, reason: "free", limit: 100, live_ids: ["a"], waiting: 2, plan: null, expires_at: null, auto_renew: null, sales_on: true };
const fail = (status) => () => { throw Object.assign(new Error("no"), { status }); };
await test("today's server (no such function): unlimited, and not asked again for half an hour", async () => {
  const s = store({ answer: fail(404) });
  assert.equal(await s.plans.refresh(), false); assert.equal(s.plans.current(), null);
  await s.plans.refresh(); assert.equal(s.calls, 1);
  s.now += 31 * 60_000; await s.plans.refresh(); assert.equal(s.calls, 2); same(s.saved, {});
});
await test("offline, a server error or a garbled answer keeps the last plan", async () => {
  const s = store({ answer: () => raw });
  assert.equal(await s.plans.refresh(), true);
  for (const bad of [fail(0), fail(500), fail(404), () => null, () => "x", () => [], () => ({}), () => ({ unlimited: "no" }), () => ({ unlimited: false, limit: 100 }), () => ({ ...raw, live_ids: [1] })]) {
    s.answer = bad; s.now += 31 * 60_000;
    assert.equal(await s.plans.refresh(), false); assert.equal(s.plans.current().limit, 100);
  }
});
await test("the plan survives a reload, belongs to one account, and goes at sign-out", async () => {
  const s = store({ answer: () => raw }); await s.plans.refresh();
  assert.equal(store({ answer: fail(0), saved: s.saved }).plans.current().limit, 100);
  assert.equal(store({ answer: fail(0), saved: s.saved, user: "u2" }).plans.current(), null);
  s.user = "u2"; assert.equal(s.plans.current(), null);
  s.plans.forget(); same(s.saved, {});
});
await test("an answer that lands after the account changed is dropped", async () => {
  let go; const s = store({ answer: () => new Promise((r) => { go = () => r(raw); }) });
  const p = s.plans.refresh(); s.user = "u2"; s.plans.current(); go();
  assert.equal(await p, false); assert.equal(s.plans.current(), null); same(s.saved, {});
});
await test("a change made while it is being read is read again", async () => {
  const s = store({ answer: async () => ({ ...raw, live_ids: s.calls > 1 ? ["a", "b"] : ["a"] }) });
  const p = s.plans.refresh(); s.plans.refresh(); s.plans.refresh();
  assert.equal(await p, true); assert.equal(s.calls, 2); assert.equal(s.plans.current().live_ids.length, 2);
});
await test("an unlimited plan is not re-read on every pull", async () => {
  const s = store({ answer: () => ({ ...raw, unlimited: true, reason: "early", limit: null, live_ids: null }) });
  await s.plans.refresh(); await s.plans.refresh(); assert.equal(s.calls, 1);
  await s.plans.refresh({ force: true }); assert.equal(s.calls, 2);
});
console.log(`\n${n} checks passed.`);
