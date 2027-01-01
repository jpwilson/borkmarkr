#!/usr/bin/env node
/**
 * A headless walk over the plan states in the web app (docs/plan.js): today's
 * server, a full free plan, Pro and "early", against the fixture library.
 *
 *     PORT=4961 node Scripts/walk_plan.mjs [--shots=<folder>]
 *
 * Needs Node 22. Skips (exit 0) without Chrome. Fails on a failed check, a
 * page exception, or a page that scrolls sideways at 1280, 820, 390 or 320.
 */
import { spawn } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const SHOTS = (process.argv.find((a) => a.startsWith("--shots=")) || "").slice(8) || null;
const PORT = Number(process.env.PORT) || 4961, CDP = Number(process.env.CDP_PORT) || PORT + 4448, O = `http://127.0.0.1:${PORT}`;
const CHROME = process.env.CHROME || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
if (!fs.existsSync(CHROME)) { console.log(`skip: no Chrome at ${CHROME}`); process.exit(0); }
if (SHOTS) fs.mkdirSync(SHOTS, { recursive: true });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let pass = 0, fail = 0;
const check = (name, actual, expected) => {
  const ok = JSON.stringify(actual) === JSON.stringify(expected);
  ok ? pass++ : fail++;
  console.log(ok ? `  ok   ${name}` : `  FAIL ${name}\n       expected ${JSON.stringify(expected)}\n       actual   ${JSON.stringify(actual)}`);
};

const server = spawn(process.execPath, [path.join(ROOT, "Scripts/preview_web_fixture.mjs")], { cwd: ROOT, env: { ...process.env, PORT: String(PORT) }, stdio: "ignore" });
const profile = fs.mkdtempSync(path.join(os.tmpdir(), "bookmarker-planwalk-"));
const chrome = spawn(CHROME, ["--headless=new", `--remote-debugging-port=${CDP}`, `--user-data-dir=${profile}`, "--no-first-run", "--hide-scrollbars", "--mute-audio", "about:blank"], { stdio: "ignore" });
process.on("exit", () => { try { chrome.kill(); } catch {} try { server.kill(); } catch {} try { fs.rmSync(profile, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 }); } catch {} });

try {
  for (let i = 0; i < 50; i++) { try { await fetch(`http://127.0.0.1:${CDP}/json/version`); await fetch(O + "/favicon.png"); break; } catch { await sleep(200); } }
  const page = (await (await fetch(`http://127.0.0.1:${CDP}/json`)).json()).find((t) => t.type === "page");
  const ws = new WebSocket(page.webSocketDebuggerUrl);
  await new Promise((r) => (ws.onopen = r));
  let id = 0; const pending = new Map();
  ws.onmessage = (m) => {
    const d = JSON.parse(m.data);
    if (d.id && pending.has(d.id)) { pending.get(d.id)(d.result); pending.delete(d.id); }
    else if (d.method === "Runtime.exceptionThrown") { fail++; console.log("  FAIL page exception: " + d.params.exceptionDetails.exception?.description); }
  };
  const send = (method, params = {}) => new Promise((r) => { const i = ++id; pending.set(i, r); ws.send(JSON.stringify({ id: i, method, params })); });
  const ev = async (expression) => {
    const r = await send("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true });
    if (r.exceptionDetails) { fail++; console.log("  FAIL walk: " + r.exceptionDetails.exception?.description?.split("\n")[0]); }
    return r.result?.value;
  };
  const post = (route, body = {}) => fetch(`${O}/fixture-api${route}`, { method: "POST", body: JSON.stringify(body) });
  await send("Page.enable"); await send("Runtime.enable"); await send("Network.enable");
  await send("Network.setBlockedURLs", { urls: ["*posthog*"] });
  const view = async (w, h) => {
    await send("Emulation.setDeviceMetricsOverride", { width: w, height: h, deviceScaleFactor: w < 500 ? 2 : 1, mobile: w < 500 });
    await send("Emulation.setEmulatedMedia", { features: [{ name: "prefers-reduced-motion", value: "reduce" }] });
  };
  /* A fresh browser, signed in to the fixture, on `hash`. */
  const open = async (hash = "") => {
    await send("Page.navigate", { url: O + "/favicon.png" }); await sleep(200);
    await ev(`localStorage.clear();localStorage.setItem("bm.internal","1");localStorage.setItem("bm.pro-nudge","done");localStorage.setItem("bm.session",JSON.stringify({access_token:"local-fixture-only",refresh_token:"local-fixture-only",expires_at:Date.now()+86400000,user_id:"11111111-1111-4111-8111-111111111111",email:"fixture@example.test"}))`);
    await send("Page.navigate", { url: O + "/" + hash }); await sleep(2200);
  };
  const go = async (tab) => { await ev(`setTab(${JSON.stringify(tab)})`); await sleep(350); };
  const shoot = async (name) => {
    for (const [k, w, h] of [["1280", 1280, 900], ["820", 820, 1100], ["390", 390, 844], ["320", 320, 640]]) {
      await view(w, h); await sleep(450);
      check(`${name} at ${k}: nothing scrolls sideways`, await ev("document.documentElement.scrollWidth-document.documentElement.clientWidth"), 0);
      if (!SHOTS) continue;
      const r = await send("Page.captureScreenshot", { format: "png" });
      fs.writeFileSync(path.join(SHOTS, `${name}-${k}.png`), Buffer.from(r.data, "base64"));
    }
    await view(1280, 900); await sleep(300);
  };
  const stats = () => ev(`[live().length,allSaves().length,document.querySelectorAll("#grid-library .is-waiting").length]`);
  const notice = () => ev(`(()=>{const e=document.querySelector(".lib-waiting");return e?[e.querySelector("b").textContent,e.querySelector("span").textContent,e.querySelector("a")?.getAttribute("href")||null]:null})()`);
  const you = () => ev(`(()=>{const e=document.querySelector("#you-plan .you-card");return [e.querySelector("b").textContent,e.querySelector(".you-pro-text span").textContent,e.getAttribute("href")]})()`);

  // 103 bookmarks: the fixture's own, and older ones to make up the number.
  const have = await (await fetch(`${O}/fixture-api/rest/v1/bookmarks`)).json();
  await post("/rest/v1/bookmarks", Array.from({ length: 103 - have.length }, (_, i) => ({ ...have[i % 40], id: `older-${i}`, url: `https://example.test/older/${i}`, title: `${have[i % 40].title} (${i + 2})`, saved_at: new Date(Date.now() - (30 + i) * 86400000).toISOString() })));

  console.log("Today's server (no my_plan):");
  await view(1280, 900); await open();
  check("all 103 count, nothing is greyed, no notice", [await stats(), await notice()], [[103, 103, 0], null]);
  await go("you");
  check("the You page keeps its row and its /pro link", await you(), ["bookmarker Pro", "Unlimited saves, for people who save a lot.", "/pro?from=web-you"]);
  check("no plan was kept", await ev(`localStorage.getItem("bm.plan")`), null);

  console.log("Pro live, limits off, not on sale:");
  await post("/__plan", { unlimited: true, reason: "limits_off" }); await open("#you");
  check("nothing changes", [await stats(), await you()], [[103, 103, 0], ["bookmarker Pro", "Unlimited saves, for people who save a lot.", "/pro?from=web-you"]]);

  console.log("A free plan, 103 saved:");
  await post("/__plan", { reason: "free", sales_on: true, limit: 100 }); await open();
  check("100 count, 3 wait, and all are in the feed", await stats(), [100, 103, 3]);
  check("the notice says so and links to pricing", await notice(), ["3 bookmarks waiting", "Your 100 are full. Go Pro or make room.", "/pricing/?from=web-limit"]);
  check("the count, and All's chip, leave them out", await ev(`[document.querySelector(".lib-hello p").textContent.split(" · ")[0],document.querySelector("#platform-chips .n").textContent]`), ["100 bookmarks", "100"]);
  check("a greyed card says Waiting, to a screen reader too", await ev(`(()=>{const c=document.querySelector("#grid-library .is-waiting");return [c.querySelector(".sc-waiting").textContent,/\\. Waiting\\. /.test(c.getAttribute("aria-label"))]})()`), ["Waiting", true]);
  const waitingID = await ev(`document.querySelector("#grid-library .is-waiting").dataset.id`);
  await shoot("library");
  for (const d of ["compact", "list"]) { await ev(`document.querySelector('[data-density=${d}]').click()`); await shoot("library-" + d); }
  await ev(`document.querySelector('[data-density=cards]').click()`);
  await ev(`selectStart("library");document.querySelector("#grid-library .is-waiting").click();document.querySelector("#grid-library .card:not(.is-waiting)").click()`);
  check("a waiting one cannot be picked for a collection", await ev(`[sel().ids.size,selectedRows().length]`), [1, 1]);
  await ev("selectEnd()");
  check("search, topics and Revisit leave it out", await ev(`(()=>{const id=${JSON.stringify(waitingID)},t=borks.get(id).title;setTab("browse");query=t.toLowerCase();render();const s=!!document.querySelector('#grid-search [data-id="'+id+'"]');clearQuery();setTab("revisit");const r=!!document.querySelector('#revisit-sections [data-id="'+id+'"]');const b=browseTiles(live()).reduce((n,x)=>n+x[1],0)+sortSummary(live()).unfiled;setTab("library");return [s,r,b]})()`), [false, false, 100]);
  await ev(`openEdit(${JSON.stringify(waitingID)})`); await sleep(500);
  check("it opens", await ev(`document.querySelector("dialog.ss[open] .ss-h").textContent.endsWith("· Waiting")`), true);
  await shoot("open-waiting");
  await ev(`SaveSheet.close("x")`); await sleep(500);
  await go("you"); await shoot("you-free");
  check("the You page says 100 of 100", await you(), ["Free plan", "100 of 100 bookmarks · 3 waiting", "/pricing/?from=web-you"]);
  await go("library");
  await ev(`(()=>{const id=plans.current().live_ids[0],r=borks.get(id);commit({...r,deleted_at:new Date().toISOString()},r)})()`);
  check("deleting a live one lets one in at once", await stats(), [100, 102, 2]);
  await sleep(900);
  check("…and the server agrees", [await stats(), await ev("plans.current().waiting")], [[100, 102, 2], 2]);
  await ev(`deleteBork(document.querySelector("#grid-library .is-waiting").dataset.id)`); await sleep(1200);
  check("a waiting one can be deleted", await stats(), [100, 101, 1]);
  await ev(`openAdd();document.getElementById("add-url").value="https://example.test/one-more";saveAdd()`); await sleep(900);
  check("saving past the limit is kept, and says it is waiting", [await stats(), await ev(`document.querySelector("dialog.ss[open] .ss-h").textContent`)], [[100, 102, 2], "✓ Saved, waiting"]);
  await shoot("save-waiting");
  await ev(`SaveSheet.close("x")`); await sleep(400);
  check("the save reached the server", (await (await fetch(`${O}/fixture-api/rest/v1/bookmarks`)).json()).some((r) => r.url.includes("one-more")), true);
  await ev(`(async()=>{openImport("walk");const c=Array.from({length:12},(_,i)=>({id:"imp-"+i,url:"https://example.test/import/"+i,title:"Imported "+i,savedAt:null,text:null,author:null}));importState={rows:await fileCandidates(c),format:"csv",skipped:0,capped:false,name:"x.csv"};renderImportReview();importStage("review")})()`);
  check("an import says first how many will wait", await ev(`document.getElementById("import-waiting").textContent`), "Your free plan is full. All 12 are kept, and they will be marked Waiting until there's room.");
  await shoot("import");
  await ev("runImport()"); await sleep(1500);
  check("…and then they do", await stats(), [100, 114, 14]);

  console.log("Pro, and early:");
  await post("/__plan", { unlimited: true, reason: "purchase", plan: "yearly", expires_at: "2028-01-03T12:00:00Z", auto_renew: true, sales_on: true });
  await ev(`closeDlg(document.getElementById("import-dialog"));refreshPlan()`); await sleep(700);
  check("going Pro brings every one in", [await stats(), await notice()], [[114, 114, 0], null]);
  await go("you"); await shoot("you-pro");
  check("the You page shows the renewal and how to manage it", (await you()).filter((_, i) => i !== 1), ["bookmarker Pro", "https://apps.apple.com/account/subscriptions"]);
  await post("/__plan", { unlimited: true, reason: "early", sales_on: true }); await open("#you");
  check("early: unlimited, with nothing to buy", [await you(), await stats()], [["Your plan", "Unlimited, free, because you were early.", null], [114, 114, 0]]);
  await shoot("you-early");
  await post("/__plan"); await ev("plans.missingUntil=0;refreshPlan({force:true})"); await sleep(500);
  check("the function going away keeps the last plan", await ev("plans.current().reason"), "early");
  await ev("signOut()"); await sleep(300);
  check("signing out forgets it", await ev(`localStorage.getItem("bm.plan")`), null);
} catch (e) { fail++; console.log("  FAIL " + (e.stack || e)); }
console.log(`\n${pass} passed, ${fail} failed.`);
process.exit(fail ? 1 : 0);
