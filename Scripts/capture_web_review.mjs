#!/usr/bin/env node
/**
 * Capture every web page of the design review, at phone and desktop size.
 *
 *     node Scripts/capture_web_review.mjs <output-folder> [names...] [--only=mobile|desktop]
 *
 * Starts its own fixture server (Scripts/preview_web_fixture.mjs, a synthetic
 * synthetic library; nothing reaches Supabase) on PORT (default 4886) and its own
 * headless Chrome over the DevTools protocol (CDP_PORT, default PORT + 4448,
 * so 9334 for 4886; a throw-away profile), so it never disturbs anything
 * already running and two builders on two ports never share a Chrome. PostHog
 * is blocked, light mode and reduced motion are forced.
 *
 * Page exceptions and console errors are collected per shot and printed at
 * the end; any at all and the script exits 1. (Failed network loads, such as
 * the fixture's two deliberately dead covers and the blocked PostHog, are
 * counted separately and do not fail the run.)
 *
 * Sizes: mobile 390×844 @2x with an iPhone UA, desktop 1440×900 @1x (and,
 * only when named in --only, desktop-1920 at 1920×1080, desktop-1180 at 1180×800). File
 * names match the 1.3 baseline (`current/web/NN-name-mobile.png`,
 * `-desktop.png`, and `-full-` for the long pages). Pass names (e.g.
 * `02-library 04-browse`) to shoot only those. CHROME= overrides the binary.
 */
import { spawn } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

// Needs Node ≥ 22 (global WebSocket). Under an older node, re-run under a
// newer one if the machine has it (NODE22=/path/to/node to choose).
if (typeof WebSocket === "undefined") {
  const { spawnSync } = await import("node:child_process");
  const candidates = [process.env.NODE22, "/opt/homebrew/bin/node", "/usr/local/bin/node"].filter(Boolean);
  const newer = candidates.find((bin) => {
    const v = spawnSync(bin, ["-p", "typeof WebSocket"], { encoding: "utf8" });
    return v.status === 0 && v.stdout.trim() === "function";
  });
  if (!newer) { console.error("capture_web_review needs Node 22+ (global WebSocket). Set NODE22=/path/to/node."); process.exit(2); }
  const r = spawnSync(newer, [fileURLToPath(import.meta.url), ...process.argv.slice(2)], { stdio: "inherit" });
  process.exit(r.status ?? 1);
}
const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
const OUT = args.find((a) => !a.startsWith("--"));
if (!OUT) { console.error("usage: node Scripts/capture_web_review.mjs <output-folder> [names...] [--only=mobile|desktop]"); process.exit(2); }
const ONLY = args.filter((a) => !a.startsWith("--")).slice(1);
const VIEWPORTS = (args.find((a) => a.startsWith("--only=")) || "--only=mobile,desktop").slice(7).split(",");
const PORT = Number(process.env.PORT) || 4886, CDP = Number(process.env.CDP_PORT) || PORT + 4448;
const O = `http://127.0.0.1:${PORT}`;
const CHROME = process.env.CHROME || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
fs.mkdirSync(OUT, { recursive: true });

// Page scripts the shots share. Each runs in the page after load.
const density = (k) => `(()=>{const b=document.querySelector('[data-density="${k}"]');b&&b.click();return !!b})()`;
const openCard = (id) => `(()=>{const c=document.querySelector('.card[data-id="${id}"]');c&&c.scrollIntoView({block:"center"});c&&c.click();return !!c})()`;
// A fresh status ID each time: the fixture keeps what is saved, so a fixed
// link would come back as "Already in your library" on the second size.
const X_PASTE = `"https://x.com/lenamarsh/status/2133"+String(Date.now()).slice(-12)+"001"`;
const PASTE_BODY = (link) => `const b=[document.getElementById("add-mobile"),document.getElementById("add-desktop")].find(x=>x&&x.offsetParent);b&&b.click();await new Promise(r=>setTimeout(r,500));const i=document.getElementById("add-url");if(!i)return false;i.value=${link};i.dispatchEvent(new InputEvent("input",{bubbles:true,inputType:"insertFromPaste"}))`;
const pasteLink = (link) => `(async()=>{${PASTE_BODY(link)};return true})()`;
// The save sheet's tag field (docs/filing-panel.js, in dialog.ss), brought into view.
const TYPE_TAG = `const t=document.querySelector("dialog.ss .fp-tagfield input");if(!t)return false;t.scrollIntoView({block:"center"});t.focus();t.value="cro";t.dispatchEvent(new InputEvent("input",{bubbles:true,inputType:"insertText",data:"o"}))`;

// What to shoot. signedIn pages get the fixture session; js runs after load.
const PLAN = [
  { name: "01-home-signed-out", path: "/", full: true },
  { name: "02-library", path: "/", signedIn: true },
  // The fixture server keeps what is saved, so each size pastes a link of its
  // own; a fixed link came out as "Already in your library" the second time.
  { name: "03-add-quick-file-dial", path: "/", signedIn: true, after: 3500,
    js: `(async()=>{const b=[document.getElementById("add-mobile"),document.getElementById("add-desktop")].find(x=>x&&x.offsetParent);b&&b.click();await new Promise(r=>setTimeout(r,500));const i=document.getElementById("add-url");if(!i)return false;i.value="https://www.tiktok.com/@kaylawalks/video/7299"+String(Date.now()).slice(-6);i.dispatchEvent(new InputEvent("input",{bubbles:true,inputType:"insertFromPaste"}));return true})()` },
  { name: "04-browse", path: "/#browse", signedIn: true },
  { name: "05-topic-fitness", path: "/#browse/fitness", signedIn: true },
  { name: "06-side-quests", path: "/#browse/quests", signedIn: true },
  { name: "07-revisit", path: "/#revisit", signedIn: true },
  { name: "08-you", path: "/#you", signedIn: true },
  { name: "09-help", path: "/#help", signedIn: true },
  { name: "10-collections", path: "/#collections", signedIn: true },
  { name: "11-pro-yearly", path: "/pricing/?plan=yearly", full: true },
  { name: "12-app", path: "/app/", full: true },
  { name: "13-faq", path: "/faq", full: true },
  { name: "14-lifetime", path: "/pricing/?plan=lifetime", full: true },
  { name: "15-what-is-bookmarker", path: "/what-is-bookmarker", full: true },
  // The web upscale's shots (release/web-upscale). They may show today's UI
  // until the step that builds each one re-takes it.
  { name: "16-cards-grid", path: "/", signedIn: true, js: density("cards") },
  { name: "17-cards-compact", path: "/", signedIn: true, js: density("compact") },
  { name: "18-cards-list", path: "/", signedIn: true, js: density("list") },
  { name: "19-topic-ai", path: "/#browse/ai", signedIn: true },
  // A subtopic, then a tag inside it: the chips' on state and the results line.
  { name: "20-topic-ai-filtered", path: "/#browse/ai", signedIn: true,
    js: `(async()=>{const s=document.querySelector('[data-refine="sub"][data-value="Agents"]')||document.querySelector('[data-refine="sub"].c-chip:not(.quiet)');if(!s)return false;s.click();await new Promise(r=>setTimeout(r,400));const t=document.querySelector('[data-refine="tag"].c-chip:not(.quiet)');t&&t.click();return !!t})()` },
  // fixture-60 is the long X post, fixture-61 the one with a video.
  { name: "21-detail-x-long", path: "/", signedIn: true, js: openCard("fixture-60") },
  { name: "22-detail-x-video", path: "/", signedIn: true, js: openCard("fixture-61") },
  // Open mode with "Change topic" pressed: the wheel unfolds in place.
  { name: "c1-wheel-unfolded", path: "/", signedIn: true, after: 1200,
    js: `(async()=>{${openCard("fixture-60")};await new Promise(r=>setTimeout(r,600));const b=document.querySelector("dialog.ss .fp-change");b&&b.click();return !!b})()` },
  // Adding a bookmark (step C2): the entry dialog's paste, then the save sheet
  // in its new mode. A made-up X link the fixture reads 1.5 s late: shot
  // while reading, then read; then the tag field filtering, and Enter adding.
  { name: "23-add-reading", path: "/", signedIn: true, isolated: true, js: pasteLink(X_PASTE), after: 300 },
  { name: "24-add-read", path: "/", signedIn: true, isolated: true, js: pasteLink(X_PASTE), after: 4000 },
  { name: "25-tags-search", path: "/", signedIn: true, isolated: true, after: 800,
    js: `(async()=>{${PASTE_BODY(X_PASTE)};await new Promise(r=>setTimeout(r,4000));${TYPE_TAG}})()` },
  { name: "26-tag-added", path: "/", signedIn: true, isolated: true, after: 800,
    js: `(async()=>{${PASTE_BODY(X_PASTE)};await new Promise(r=>setTimeout(r,4000));${TYPE_TAG};await new Promise(r=>setTimeout(r,300));t.dispatchEvent(new KeyboardEvent("keydown",{key:"Enter",bubbles:true}));return true})()` },
  // The Library's side quests with the ⓘ popover open (on a phone, the strip
  // in the feed, scrolled into view first).
  { name: "27-side-quest-help", path: "/", signedIn: true, after: 800,
    js: `(async()=>{const b=[...document.querySelectorAll('[data-quest-help]')].find(x=>x.offsetParent);if(!b)return false;const r=b.getBoundingClientRect();if(r.top<90||r.bottom>innerHeight-320){(b.closest("section")||b).scrollIntoView({block:"start"});window.scrollBy(0,-90)}await new Promise(r=>setTimeout(r,400));b.click();return true})()` },
].filter((s) => !ONLY.length || ONLY.includes(s.name));

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const problems = []; let networkErrors = 0, current = "(start)";
const server = spawn(process.execPath, [path.join(ROOT, "Scripts/preview_web_fixture.mjs")],
  { cwd: ROOT, env: { ...process.env, PORT: String(PORT) }, stdio: "ignore" });
const profile = fs.mkdtempSync(path.join(os.tmpdir(), "bookmarker-webshots-"));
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
  await send("Emulation.setEmulatedMedia", { features: [{ name: "prefers-color-scheme", value: "light" }, { name: "prefers-reduced-motion", value: "reduce" }] });
  const VP = {
    mobile: { width: 390, height: 844, deviceScaleFactor: 2, mobile: true,
      ua: "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1" },
    desktop: { width: 1440, height: 900, deviceScaleFactor: 1, mobile: false,
      ua: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36" },
  };
  // Other desktop sizes, only when asked for (--only=desktop-1920,desktop-1180).
  VP["desktop-1920"] = { ...VP.desktop, width: 1920, height: 1080 };
  VP["desktop-1180"] = { ...VP.desktop, width: 1180, height: 800 };
  const go = async (url, wait = 2500) => { await send("Page.navigate", { url }); await sleep(wait); };
  async function shot(name, full = false) {
    let p = { format: "png" };
    if (full) {
      const m = await send("Page.getLayoutMetrics");
      p = { format: "png", captureBeyondViewport: true,
        clip: { x: 0, y: 0, width: Math.ceil(m.cssContentSize.width), height: Math.ceil(m.cssContentSize.height), scale: 1 } };
    }
    const r = await send("Page.captureScreenshot", p);
    fs.writeFileSync(path.join(OUT, name + ".png"), Buffer.from(r.data, "base64"));
    console.log("  " + name + ".png");
  }
  async function session(on) {
    await go(O + "/favicon.png", 300);
    await ev(on
      ? `localStorage.clear();localStorage.setItem("bm.internal","1");localStorage.setItem("bm.session",JSON.stringify({access_token:"local-fixture-only",refresh_token:"local-fixture-only",expires_at:Date.now()+86400000,user_id:"11111111-1111-4111-8111-111111111111",email:"fixture@example.test"}))`
      : `localStorage.clear();localStorage.setItem("bm.internal","1")`);
  }

  console.log(`Capturing to ${OUT}`);
  for (const vp of VIEWPORTS) {
    const v = VP[vp]; if (!v) continue;
    await send("Emulation.setDeviceMetricsOverride", { width: v.width, height: v.height, deviceScaleFactor: v.deviceScaleFactor, mobile: v.mobile });
    await send("Emulation.setTouchEmulationEnabled", { enabled: v.mobile });
    await send("Emulation.setUserAgentOverride", { userAgent: v.ua });
    for (const s of PLAN) {
      current = `${s.name}-${vp}`;
      // A shot that saves a link leaves the library as it found it.
      if (s.isolated) await fetch(O + "/fixture-api/__checkpoint", { method: "POST" });
      await session(!!s.signedIn);
      await go(O + s.path, s.wait || 3000);
      if (s.js) { await ev(s.js); await sleep(s.after || 2500); }
      await shot(`${s.name}-${vp}`);
      if (s.full) await shot(`${s.name}-full-${vp}`, true);
      if (s.isolated) { await go(O + "/favicon.png", 300); await fetch(O + "/fixture-api/__rollback", { method: "POST" }); }
    }
  }
  ws.close();
} finally {
  stop();
}
if (networkErrors) console.log(`${networkErrors} failed network load(s) (dead covers, blocked analytics); not counted as errors.`);
if (problems.length) {
  console.error(`${problems.length} page error(s):`);
  for (const p of problems) console.error("  " + p);
  process.exit(1);
}
console.log("No page exceptions or console errors.");
process.exit(0);
