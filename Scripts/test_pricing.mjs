#!/usr/bin/env node
/* The pricing page's promises: one set of prices everywhere, old links still
   land, the signed-in line is right and never signs anyone out, and no page
   still promises what stopped being true when Pro went on sale.

     node Scripts/test_pricing.mjs   (Node 22) */
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const DOCS = fileURLToPath(new URL("../docs", import.meta.url));
const read = (f) => readFileSync(join(DOCS, f), "utf8");
let n = 0;
const test = async (name, fn) => { await fn(); n++; console.log(`ok  ${name}`); };
const lds = (html) => [...html.matchAll(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/g)].map((m) => JSON.parse(m[1]));
const pages = readdirSync(DOCS, { recursive: true }).filter((f) => f.endsWith(".html") && !f.startsWith("lab/"));

const js = read("pricing/pricing.js");
const price = (plan) => js.match(new RegExp(`${plan}: \\{ price: "\\$([\\d.]+)"`))[1];
const PRICES = ["0", price("monthly"), price("yearly"), price("lifetime")];

await test("structured data on every page carries the page's own prices", () => {
  let seen = 0;
  for (const f of pages) for (const d of lds(read(f))) {
    if (!d.offers) continue;
    seen++;
    assert.deepEqual(d.offers.map((o) => o.price), PRICES, f);
    assert.ok(d.offers.every((o) => o.priceCurrency === "USD" && o.url === "https://bookmarker.lol/pricing/"), f);
  }
  assert.ok(seen >= 10, `only ${seen} pages carry offers`);
});

await test("every dollar price in the public copy is a real one", () => {
  const ok = new Set(["$0", ...PRICES.slice(1).map((p) => `$${p}`), "$2.50"]);
  for (const f of [...pages.filter((f) => !/^(palace|c)\//.test(f)), "llms.txt"])
    for (const [m] of read(f).replace(/<script\b[\s\S]*?<\/script>/g, " ").matchAll(/\$\d+(?:\.\d+)?/g)) assert.ok(ok.has(m), `${f}: ${m}`);
});

await test("the pricing page's FAQ data matches what it shows", () => {
  const html = read("pricing/index.html");
  const plain = (h) => h.replace(/<[^>]+>/g, "").replace(/\s+/g, " ").trim();
  const shown = [...html.matchAll(/<details><summary>(.*?)<\/summary>\s*<p>([\s\S]*?)<\/p>/g)].map((m) => [plain(m[1]), plain(m[2])]);
  const faq = lds(html).find((d) => d["@type"] === "FAQPage");
  assert.deepEqual(faq.mainEntity.map((q) => [q.name, q.acceptedAnswer.text]), shown);
});

await test("no page keeps a promise Pro made untrue", () => {
  const stale = [/no paid tier/i, /nothing in it\s+costs money/i, /no payment required/i, /free of charge/i, /makes (it|the library)\s+unlimited, back/i,
    /sign.?in (for|makes it) unlimited/i, /20-save limit/i, /founding.member/i, /founders? price/i, /isn.t on sale yet/i, /hold (my|that|its) price/i,
    /\$9\.99|\$69\.99/, /a free (bookmark manager|iPhone)/i, /href="\/(lifetime|pro)\b(?!\?from=web-)/];
  for (const f of [...pages, "llms.txt", "llms-full.txt", "sitemap.xml"]) {
    const s = read(f);
    for (const re of stale) assert.ok(!re.test(s), `${f}: ${s.match(re)?.[0]}`);
  }
});

const landing = (file, search, hash = "") => {
  const script = read(file).match(/<script>([\s\S]*?)<\/script>/)[1];
  let to; new Function("location", script)({ search, hash, replace: (u) => { to = u; } });
  return to;
};
await test("old links land on the pricing page with their query", () => {
  assert.equal(landing("pro/index.html", "?plan=monthly&from=app-you"), "/pricing/?plan=monthly&from=app-you");
  assert.equal(landing("pro/index.html", ""), "/pricing/");
  assert.equal(landing("lifetime.html", ""), "/pricing/?plan=lifetime&from=web-lifetime");
  assert.equal(landing("lifetime.html", "?from=x&utm_source=y"), "/pricing/?from=x&utm_source=y&plan=lifetime");
});

await import("../docs/plan.js");
await import("../docs/pricing/account.js");
const { Plan, PricingAccount } = globalThis;
const NOW = Date.parse("2027-02-01T12:00:00Z");
const mem = (init = {}) => { const m = new Map(Object.entries(init)); return { m, getItem: (k) => m.get(k) ?? null, setItem: (k, v) => m.set(k, v), removeItem: (k) => m.delete(k) }; };
const session = (over = {}) => JSON.stringify({ access_token: "a1", refresh_token: "r1", expires_at: NOW + 3600_000, user_id: "u1", email: "e@example.com", ...over });
const free = { unlimited: false, reason: "free", limit: 100, live_ids: ["a", "b"], waiting: 0, sales_on: true };
const server = (routes) => { const calls = []; return { calls, fetch: async (u, o) => {
  const path = u.replace("https://s", ""); calls.push([path.split("?")[0], o.headers.Authorization || ""]);
  const r = routes[path.split("?")[0]]; if (!r) throw new TypeError("offline");
  return { ok: r.status === 200, status: r.status, json: async () => r.body };
} }; };
const ask = (storage, routes) => { const s = server(routes); return PricingAccount.plan({ Plan, url: "https://s", key: "k", storage, fetch: s.fetch, now: () => NOW }).then((plan) => ({ plan, calls: s.calls })); };
const RPC = "/rest/v1/rpc/my_plan", AUTH = "/auth/v1/token";

await test("signed out: nothing is asked and nothing is said", async () => {
  const { plan, calls } = await ask(mem(), {});
  assert.equal(plan, null); assert.equal(calls.length, 0); assert.equal(PricingAccount.answer(Plan, plan), null);
});
await test("signed in: the server's answer, in the web app's words", async () => {
  const { plan, calls } = await ask(mem({ "bm.session": session() }), { [RPC]: { status: 200, body: free } });
  assert.deepEqual(calls, [[RPC, "Bearer a1"]]);
  assert.deepEqual(PricingAccount.answer(Plan, plan), { line: "You're on the free plan: 2 of 100 bookmarks.", manage: null, buys: true });
});
await test("early and Pro have nothing to buy; a subscription can be managed", () => {
  const say = (p) => PricingAccount.answer(Plan, Plan.parse({ unlimited: true, sales_on: true, ...p }), NOW);
  assert.equal(say({ reason: "early" }).buys, false);
  assert.equal(say({ reason: "early" }).manage, null);
  assert.equal(say({ reason: "purchase", plan: "yearly", expires_at: "2027-09-01T00:00:00Z", auto_renew: true }).manage, Plan.MANAGE_URL);
  assert.equal(say({ reason: "purchase", plan: "lifetime" }).manage, null);
});
await test("a spent session is refreshed and handed back to the web app", async () => {
  const s = mem({ "bm.session": session({ expires_at: NOW - 1 }) });
  const { plan, calls } = await ask(s, { [AUTH]: { status: 200, body: { access_token: "a2", refresh_token: "r2", expires_in: 3600, user: { id: "u1" } } }, [RPC]: { status: 200, body: free } });
  assert.deepEqual(calls.map((c) => c[1]), ["", "Bearer a2"]);
  assert.deepEqual(JSON.parse(s.m.get("bm.session")), { access_token: "a2", refresh_token: "r2", expires_at: NOW + 3600_000, user_id: "u1", email: "e@example.com" });
  assert.equal(plan.limit, 100);
});
await test("when nothing can be read: the last known plan, and still signed in", async () => {
  const old = session({ expires_at: NOW - 1 });
  for (const routes of [{}, { [AUTH]: { status: 400, body: {} } }]) {
    const s = mem({ "bm.session": old, "bm.plan": JSON.stringify({ owner: "u1", plan: free }) });
    assert.equal((await ask(s, routes)).plan.limit, 100);
    assert.equal(s.m.get("bm.session"), old);
  }
  assert.equal((await ask(mem({ "bm.session": session() }), { [RPC]: { status: 404, body: {} } })).plan, null);
  assert.equal((await ask(mem({ "bm.session": session(), "bm.plan": JSON.stringify({ owner: "u2", plan: free }) }), {})).plan, null);
});

console.log(`\n${n} passed`);
