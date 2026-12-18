#!/usr/bin/env node
/**
 * A headless walk over the filing panel lab (docs/lab/filing-panel.html),
 * with real keys and clicks, and optionally its screenshots.
 *
 *     PORT=4922 node Scripts/walk_filing_panel.mjs [--shots=<folder>] [--only=01-new-rest,07-open-rest]
 *
 * Starts the fixture server (Scripts/preview_web_fixture.mjs) on PORT and a
 * headless Chrome on CDP_PORT (default PORT + 4448) with a throw-away
 * profile, the same driver as Scripts/capture_web_review.mjs. Skips (exit 0)
 * when Chrome is missing. Fails on any failed check, page exception or
 * console error. With --shots, writes the step's screenshots at 1440 × 900
 * and 390 × 844 into the folder.
 */
import { spawn } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

if (typeof WebSocket === "undefined") { console.error("walk_filing_panel needs Node 22+ (global WebSocket)."); process.exit(2); }
const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const SHOTS = (process.argv.find((a) => a.startsWith("--shots=")) || "").slice(8) || null;
// --only=01-new-rest,04-tag-added: just those shots (names without the size).
const ONLY = (process.argv.find((a) => a.startsWith("--only=")) || "").slice(7).split(",").filter(Boolean);
const PORT = Number(process.env.PORT) || 4922, CDP = Number(process.env.CDP_PORT) || PORT + 4448;
const O = `http://127.0.0.1:${PORT}`;
const CHROME = process.env.CHROME || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
if (!fs.existsSync(CHROME)) { console.log(`skip: no Chrome at ${CHROME}`); process.exit(0); }
if (SHOTS) fs.mkdirSync(SHOTS, { recursive: true });

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const problems = []; let networkErrors = 0, current = "(start)";
let pass = 0, fail = 0;
function check(name, actual, expected) {
  if (JSON.stringify(actual) === JSON.stringify(expected)) { pass++; console.log(`  ok   ${name}`); return; }
  fail++; console.log(`  FAIL ${name}\n       expected ${JSON.stringify(expected)}\n       actual   ${JSON.stringify(actual)}`);
}

const server = spawn(process.execPath, [path.join(ROOT, "Scripts/preview_web_fixture.mjs")], { cwd: ROOT, env: { ...process.env, PORT: String(PORT) }, stdio: "ignore" });
const profile = fs.mkdtempSync(path.join(os.tmpdir(), "bookmarker-fpwalk-"));
const chrome = spawn(CHROME, ["--headless=new", `--remote-debugging-port=${CDP}`, `--user-data-dir=${profile}`,
  "--no-first-run", "--hide-scrollbars", "--mute-audio", "about:blank"], { stdio: "ignore" });
const stop = () => { try { chrome.kill(); } catch {} try { server.kill(); } catch {} try { fs.rmSync(profile, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 }); } catch {} };
process.on("exit", stop);

try {
  for (let i = 0; i < 50; i++) { try { await fetch(`http://127.0.0.1:${CDP}/json/version`); await fetch(O + "/favicon.png"); break; } catch { await sleep(200); } }
  const page = (await (await fetch(`http://127.0.0.1:${CDP}/json`)).json()).find((t) => t.type === "page");
  const ws = new WebSocket(page.webSocketDebuggerUrl);
  await new Promise((r) => (ws.onopen = r));
  let id = 0; const pending = new Map();
  ws.onmessage = (m) => {
    const d = JSON.parse(m.data);
    if (d.id && pending.has(d.id)) { pending.get(d.id)(d); pending.delete(d.id); return; }
    if (d.method === "Runtime.exceptionThrown") {
      const x = d.params.exceptionDetails;
      problems.push(`${current}: exception: ${x.exception?.description?.split("\n")[0] || x.text} (${x.url || ""}:${x.lineNumber + 1})`);
    } else if (d.method === "Runtime.consoleAPICalled" && (d.params.type === "error" || d.params.type === "assert")) {
      problems.push(`${current}: console.${d.params.type}: ${d.params.args.map((a) => a.value ?? a.description ?? "").join(" ")}`);
    } else if (d.method === "Log.entryAdded" && d.params.entry.level === "error") {
      if (d.params.entry.source === "network") networkErrors++;
      else problems.push(`${current}: ${d.params.entry.source}: ${d.params.entry.text}`);
    }
  };
  const send = (method, params = {}) => new Promise((r) => { const i = ++id; pending.set(i, r); ws.send(JSON.stringify({ id: i, method, params })); })
    .then((d) => { if (d.error) throw new Error(method + ": " + JSON.stringify(d.error)); return d.result; });
  const ev = async (expression) => (await send("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true })).result?.value;

  await send("Network.enable"); await send("Page.enable"); await send("Runtime.enable"); await send("Log.enable");
  await send("Network.setBlockedURLs", { urls: ["*posthog*"] });
  const VP = {
    desktop: { width: 1440, height: 900, deviceScaleFactor: 1, mobile: false },
    mobile: { width: 390, height: 844, deviceScaleFactor: 2, mobile: true },
  };
  async function viewport(name, reduced = false) {
    const v = VP[name];
    await send("Emulation.setDeviceMetricsOverride", { width: v.width, height: v.height, deviceScaleFactor: v.deviceScaleFactor, mobile: v.mobile });
    await send("Emulation.setEmulatedMedia", { features: [{ name: "prefers-color-scheme", value: "light" }, { name: "prefers-reduced-motion", value: reduced ? "reduce" : "no-preference" }] });
  }
  const go = async (query, wait = 1500) => { await send("Page.navigate", { url: `${O}/lab/filing-panel.html${query}` }); await sleep(wait); };
  const KEYS = { Enter: { code: "Enter", vk: 13, text: "\r" }, Tab: { code: "Tab", vk: 9 }, Escape: { code: "Escape", vk: 27 } };
  async function press(key) {
    const k = KEYS[key];
    await send("Input.dispatchKeyEvent", { type: "keyDown", key, code: k.code, windowsVirtualKeyCode: k.vk, ...(k.text ? { text: k.text } : {}) });
    await send("Input.dispatchKeyEvent", { type: "keyUp", key, code: k.code, windowsVirtualKeyCode: k.vk });
    await sleep(120);
  }
  const type = async (text) => { await send("Input.insertText", { text }); await sleep(120); };
  async function clickAt(x, y) {
    for (const type of ["mousePressed", "mouseReleased"]) await send("Input.dispatchMouseEvent", { type, x, y, button: "left", clickCount: 1 });
    await sleep(200);
  }
  /* The centre of an element (after scrolling it into view). */
  const centre = (sel) => ev(`(()=>{const e=document.querySelector(${JSON.stringify(sel)});if(!e)return null;e.scrollIntoView({block:"center"});const r=e.getBoundingClientRect();return [r.left+r.width/2,r.top+r.height/2]})()`);
  async function click(sel) { const c = await centre(sel); if (!c) throw new Error(`no ${sel}`); await clickAt(c[0], c[1]); }
  /* A slab of the dial: slot s sits at s × 45° clockwise from twelve. */
  async function clickSlab(slot) {
    const r = await ev(`(()=>{const d=document.querySelector(".fp-dial .qf-dial");d.scrollIntoView({block:"center"});const b=d.getBoundingClientRect();return [b.left,b.top,b.width]})()`);
    const [l, t, w] = r, cx = l + w / 2, cy = t + w / 2, rad = (w / 200) * 67.7, a = (slot * 45 * Math.PI) / 180;
    await clickAt(cx + rad * Math.sin(a), cy - rad * Math.cos(a));
  }
  const focusTags = () => ev(`(()=>{const i=document.querySelector(".fp-tagfield input");i.scrollIntoView({block:"center"});i.focus();return document.activeElement===i})()`);
  const msg = () => ev(`document.querySelector(".fp-tags .fp-msg").textContent`);
  const tagChip = (t) => ev(`(()=>{const c=document.querySelector('.fp-tags [data-tag="${t}"]');return c?{pressed:c.getAttribute("aria-pressed"),check:!!c.querySelector(".fp-check"),hidden:c.hidden}:null})()`);
  const statusText = () => ev(`document.querySelector(".fp-status-main").textContent`);
  async function shot(name) {
    if (!SHOTS || (ONLY.length && !ONLY.some((n) => name.startsWith(n + "-")))) return;
    const r = await send("Page.captureScreenshot", { format: "png" });
    fs.writeFileSync(path.join(SHOTS, name + ".png"), Buffer.from(r.data, "base64"));
    console.log(`  shot ${name}.png`);
  }

  /* ── The walk (desktop) ── */
  current = "walk";
  console.log("Walk (1440 × 900):");
  await viewport("desktop");
  await go("?mode=new");
  check("the tag field takes focus", await focusTags(), true);
  await type("croc"); await press("Enter");
  check("croc + Enter → Added #croc", await msg(), "Added #croc");
  check("…the chip is on with a ✓", await tagChip("croc"), { pressed: "true", check: true, hidden: false });
  check("…the field keeps focus and is empty", await ev(`(()=>{const i=document.querySelector(".fp-tagfield input");return [document.activeElement===i,i.value]})()`), [true, ""]);
  await type("croc"); await press("Enter");
  check("croc + Enter again → already on", await msg(), "#croc is already on this save.");
  await type("how-to"); await press("Enter");
  check("a library tag + Enter → switched on", await msg(), "#how-to is one of your tags. Switched on.");
  check("…its chip is on", (await tagChip("how-to"))?.pressed, "true");
  await click('.fp-tags [data-tag="croc"]');
  check("click an on chip → off, still in the row, no ✓", await tagChip("croc"), { pressed: "false", check: false, hidden: false });
  await focusTags();
  let tabs = 0, onTitle = false;
  for (; tabs < 40 && !onTitle; tabs++) { await press("Tab"); onTitle = await ev(`document.activeElement?.classList.contains("fp-title")`); }
  check(`Tab from the tag field reaches Title (${tabs} presses)`, onTitle, true);
  await focusTags();
  await type("abc"); await press("Escape");
  check("Esc in the tag field clears it, focus stays", await ev(`(()=>{const i=document.querySelector(".fp-tagfield input");return [i.value,document.activeElement===i]})()`), ["", true]);
  await press("Escape");
  check("Esc again leaves the field for its section, inside the panel", await ev(`document.activeElement?.classList.contains("fp-tags")`), true);
  check("…and never reached the sheet", await ev(`[...document.querySelectorAll("#lab-log li")].some(l=>l.textContent.startsWith("Esc reached"))`), false);

  /* Every chip that is on is in view, whatever the rail and its width: no
     on chip behind "+N" and nothing visible past the second row. */
  const onChipsShown = (width) => ev(`(async()=>{
    ${width ? `document.querySelector(".lab-filing").style.width="${width}px";document.querySelector(".lab-quest").style.width="${width}px";` : ""}
    await new Promise(r=>setTimeout(r,400));
    const out=[];
    for (const box of document.querySelectorAll(".fp-chips")) {
      const items=[...box.children].filter(el=>!el.hidden&&el.offsetParent!==null);
      let row=0,top=items.length?items[0].offsetTop:0;const rowOf=new Map();
      for (const el of items){if(el.offsetTop>top+4){row++;top=el.offsetTop;}rowOf.set(el,row);}
      const clamped=[...box.children].some(el=>el.hidden);
      for (const c of box.querySelectorAll(".fp-chip.is-on")) if (c.hidden||c.offsetParent===null) out.push("hidden: "+c.textContent.trim());
      // Past two rows only when the on chips alone need more room.
      if (clamped && items.some(el=>rowOf.get(el)>1&&!el.classList.contains("is-on")&&!el.classList.contains("fp-more"))) out.push("an off chip past row 2 in "+box.parentElement.className);
    }
    return out;})()`);
  await go("?mode=open&sub=Local%20models");
  check("open, filed under a subtopic far down the A–Z: its chip shows (not behind +N)", await onChipsShown(), []);
  check("…and at 300 px wide", await onChipsShown(300), []);
  await go("?mode=open&sub=Local%20models&ontags=1");
  check("ten tags on, 260 px wide: every on chip shows", await onChipsShown(260), []);
  await go("?mode=open");
  await ev(`(()=>{const t=document.querySelector(".fp-title");t.focus();t.value="My own words";t.dispatchEvent(new Event("input",{bubbles:true}));const n=document.querySelector(".fp-note");return true})()`);
  await press("Escape");
  check("Esc in Title keeps the text and leaves the field", await ev(`[document.querySelector(".fp-title").value,document.activeElement?.classList.contains("fp-title"),labPanel.values().title]`),
    ["My own words", false, "My own words"]);
  await ev(`document.querySelector(".fp-note").focus()`);
  await press("Escape");
  check("Esc in Note keeps the note", await ev(`[document.querySelector(".fp-note").value,document.activeElement?.classList.contains("fp-note")]`), ["Try this on the next project.", false]);

  await go("?mode=new");
  const before = await ev(`labPanel.values().category_id`);
  await clickSlab(2);
  const picked = await ev(`labPanel.values().category_id`);
  check("a slab click chooses another topic", picked !== before && !!picked, true);
  check("…the status says Your pick at once", await statusText(), "Your pick");
  await sleep(8000);
  check("8 s later nothing has closed and it still says Your pick", await ev(`[!!document.querySelector(".lab-sheet .fp-status"),labPanel.closed,document.querySelector(".fp-status-main").textContent]`),
    [true, false, "Your pick"]);

  /* ── Screenshots ── */
  if (SHOTS) {
    for (const vp of ["desktop", "mobile"]) {
      console.log(`Shots (${vp}):`);
      await viewport(vp, true);
      // Desktop scrolls the sheet's body, not the page, so the sheet's header stays in the shot.
      const at = (sel) => ev(`(()=>{const e=document.querySelector(${JSON.stringify(sel)});e&&e.scrollIntoView({block:"start"});${vp === "desktop" ? "window.scrollTo(0,0);" : ""}return !!e})()`);
      current = `01-new-rest-${vp}`; await go("?mode=new", 2000); await shot(current);
      current = `02-after-pick-${vp}`; await clickSlab(2); await sleep(400); if (vp === "mobile") await at("#s-status"); await shot(current);
      current = `03-tag-typing-${vp}`; await go("?mode=new"); await focusTags(); await type("cro"); await sleep(200); if (vp === "mobile") await at("#s-tags"); await shot(current);
      current = `04-tag-added-${vp}`; await type("c"); await press("Enter"); await sleep(200); if (vp === "mobile") await at("#s-tags"); await shot(current);
      current = `05-tags-all-${vp}`; await go("?mode=new&tags=150");
      if (vp === "desktop") await click(".fp-expand"); else { await focusTags(); await type("2"); }
      await sleep(300); await at("#s-subtopics"); await shot(current);
      current = `06-subtopic-search-${vp}`; await go("?mode=new&subs=18"); await click(".fp-find"); await type("co"); await sleep(200); await at("#s-readout"); await shot(current);
      current = `07-open-rest-${vp}`; await go("?mode=open", 2000); await shot(current);
      current = `08-open-wheel-${vp}`; await click(".fp-change"); await sleep(500); await at("#s-status"); await shot(current);
      current = `09-no-guess-${vp}`; await go("?mode=new&guess=none", 2000); await shot(current);
      current = `10-late-ai-chip-${vp}`; await go("?mode=new&late=health:sleep&touch=1", 2800); await at("#s-status"); await shot(current);
      current = `11-subtopics-18-${vp}`; await go("?mode=new&subs=18&quests=0"); await at("#s-subtopics"); await shot(current);
    }
  }
  ws.close();
} finally {
  stop();
}
if (networkErrors) console.log(`${networkErrors} failed network load(s); not counted as errors.`);
if (problems.length) { console.error(`${problems.length} page error(s):`); for (const p of problems) console.error("  " + p); }
console.log(`${fail || problems.length ? "FAILED" : "ok"}: ${pass} passed, ${fail} failed, ${problems.length} page errors`);
process.exit(fail || problems.length ? 1 : 0);
