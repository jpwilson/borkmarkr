#!/usr/bin/env node
/**
 * A headless walk over the save sheet (docs/save-sheet.js) in the fixture
 * library, with real keys and clicks, and optionally its screenshots: open
 * mode (a card clicked, step C1), then new mode (adding a bookmark from the
 * paste bar, N, ⌘V and a dropped link; the reading state; "Pick a topic";
 * Done and Undo; step C2), and "Sort your bookmarks" beside it.
 *
 *     PORT=4931 node Scripts/walk_save_sheet.mjs [--shots=<folder>]
 *
 * Starts the fixture server (Scripts/preview_web_fixture.mjs) on PORT and a
 * headless Chrome on CDP_PORT (default PORT + 4448) with a throw-away profile,
 * the same driver as Scripts/capture_web_review.mjs. Skips (exit 0) when
 * Chrome is missing. Fails on any failed check, page exception or console
 * error. With --shots, writes release/web-upscale steps C1's and C2's
 * screenshots at 1440 × 900 and 390 × 844 into the folder; --only=a,b takes
 * just those (C2's are c2-* and 23-* to 26-*); --skip-c1 leaves C1's out.
 */
import { spawn } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

if (typeof WebSocket === "undefined") { console.error("walk_save_sheet needs Node 22+ (global WebSocket)."); process.exit(2); }
const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const SHOTS = (process.argv.find((a) => a.startsWith("--shots=")) || "").slice(8) || null;
const ONLY = ((process.argv.find((a) => a.startsWith("--only=")) || "").slice(7) || "").split(",").filter(Boolean);
const wanted = (name) => !ONLY.length || ONLY.includes(name);
const SKIP_C1 = process.argv.includes("--skip-c1");
const PORT = Number(process.env.PORT) || 4931, CDP = Number(process.env.CDP_PORT) || PORT + 4448;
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
const profile = fs.mkdtempSync(path.join(os.tmpdir(), "bookmarker-sswalk-"));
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
    } else if (d.method === "Runtime.consoleAPICalled" && (d.params.type === "error" || d.params.type === "assert" || d.params.type === "warning")) {
      problems.push(`${current}: console.${d.params.type}: ${d.params.args.map((a) => a.value ?? a.description ?? "").join(" ")}`);
    } else if (d.method === "Log.entryAdded" && d.params.entry.level === "error") {
      if (d.params.entry.source === "network") networkErrors++;
      else problems.push(`${current}: ${d.params.entry.source}: ${d.params.entry.text}`);
    }
  };
  const send = (method, params = {}) => new Promise((r) => { const i = ++id; pending.set(i, r); ws.send(JSON.stringify({ id: i, method, params })); })
    .then((d) => { if (d.error) throw new Error(method + ": " + JSON.stringify(d.error)); return d.result; });
  const ev = async (expression) => {
    const r = await send("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true });
    if (r.exceptionDetails) problems.push(`${current}: walk eval: ${r.exceptionDetails.exception?.description?.split("\n")[0]}`);
    return r.result?.value;
  };

  await send("Network.enable"); await send("Page.enable"); await send("Runtime.enable"); await send("Log.enable");
  const BLOCK = ["*posthog*"];
  await send("Network.setBlockedURLs", { urls: BLOCK });
  const VP = {
    desktop: { width: 1440, height: 900, deviceScaleFactor: 1, mobile: false,
      ua: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36" },
    mobile: { width: 390, height: 844, deviceScaleFactor: 2, mobile: true,
      ua: "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1" },
  };
  async function viewport(name) {
    const v = VP[name];
    await send("Emulation.setDeviceMetricsOverride", { width: v.width, height: v.height, deviceScaleFactor: v.deviceScaleFactor, mobile: v.mobile });
    await send("Emulation.setTouchEmulationEnabled", { enabled: v.mobile });
    await send("Emulation.setUserAgentOverride", { userAgent: v.ua });
    await send("Emulation.setEmulatedMedia", { features: [{ name: "prefers-color-scheme", value: "light" }, { name: "prefers-reduced-motion", value: "reduce" }] });
  }
  /* A fresh library, signed in to the fixture (nothing leaves the machine). */
  async function library({ unread = false } = {}) {
    await send("Page.navigate", { url: O + "/favicon.png" }); await sleep(300);
    await ev(`localStorage.clear();localStorage.setItem("bm.internal","1");localStorage.setItem("bm.session",JSON.stringify({access_token:"local-fixture-only",refresh_token:"local-fixture-only",expires_at:Date.now()+86400000,user_id:"11111111-1111-4111-8111-111111111111",email:"fixture@example.test"}))`);
    // unread: X's oEmbed and the preview function don't answer while the page
    // boots, so the background queue leaves fixture-65 as the phone saved it.
    if (unread) await send("Network.setBlockedURLs", { urls: [...BLOCK, "*fixture-oembed*", "*functions/v1/preview*"] });
    await send("Page.navigate", { url: O + "/" }); await sleep(3000);
    if (unread) { await send("Network.setBlockedURLs", { urls: BLOCK }); await sleep(200); }
  }
  const KEYS = { Enter: { code: "Enter", vk: 13, text: "\r" }, Tab: { code: "Tab", vk: 9 }, Escape: { code: "Escape", vk: 27 }, n: { code: "KeyN", vk: 78, text: "n" } };
  async function press(key, { shift = false, meta = false } = {}) {
    const k = KEYS[key];
    const modifiers = (shift ? 8 : 0) | (meta ? 4 : 0);
    await send("Input.dispatchKeyEvent", { type: "keyDown", key, code: k.code, windowsVirtualKeyCode: k.vk, modifiers, ...(k.text ? { text: k.text } : {}) });
    await send("Input.dispatchKeyEvent", { type: "keyUp", key, code: k.code, windowsVirtualKeyCode: k.vk, modifiers });
    await sleep(140);
  }
  const type = async (text) => { await send("Input.insertText", { text }); await sleep(140); };
  async function clickAt(x, y) {
    for (const t of ["mousePressed", "mouseReleased"]) await send("Input.dispatchMouseEvent", { type: t, x, y, button: "left", clickCount: 1 });
    await sleep(250);
  }
  const centre = (sel) => ev(`(()=>{const e=document.querySelector(${JSON.stringify(sel)});if(!e)return null;e.scrollIntoView({block:"center"});const r=e.getBoundingClientRect();return [r.left+r.width/2,r.top+r.height/2]})()`);
  async function click(sel) { const c = await centre(sel); if (!c) { problems.push(`${current}: walk: nothing matches ${sel}`); return false; } await clickAt(c[0], c[1]); return true; }
  const openCard = async (rowID) => { await click(`.card[data-id="${rowID}"]`); await sleep(500); };
  const sheetOpen = () => ev(`!!document.querySelector("dialog.ss[open]")`);
  const toastText = () => ev(`(()=>{const t=document.getElementById("toast");return t&&t.classList.contains("show")?document.getElementById("toast-msg").textContent+" | "+(document.getElementById("toast-act").hidden?"":document.getElementById("toast-act").textContent):""})()`);
  const tagChip = (t) => ev(`(()=>{const c=document.querySelector('dialog.ss .fp-tags [data-tag="${t}"]');return c?{pressed:c.getAttribute("aria-pressed"),check:!!c.querySelector(".fp-check"),hidden:c.hidden}:null})()`);
  const rowOf = (rid) => ev(`(()=>{const r=borks.get(${JSON.stringify(rid)});return r?{title:r.title,title_edited:r.title_edited??null,note:r.note_text,tags:r.tags,filing_source:r.filing_source,body:r.body_text}:null})()`);
  async function shot(name) {
    if (!SHOTS) return;
    await sleep(250);
    const r = await send("Page.captureScreenshot", { format: "png" });
    fs.writeFileSync(path.join(SHOTS, name + ".png"), Buffer.from(r.data, "base64"));
    console.log(`  shot ${name}.png`);
  }

  /* Step C2's helpers: fresh links, the add flow's state. */
  // A fresh @lenamarsh link each time: the fixture reads it (oEmbed at once, the preview 1.5 s late).
  const freshX = () => `https://x.com/lenamarsh/status/2133${String(Date.now()).slice(-12)}${String(Math.floor(Math.random() * 900) + 100)}`;
  const rowFor = (url) => ev(`(()=>{const r=borks.get(stableID(${JSON.stringify(url)}));return r?{id:r.id,deleted:!!r.deleted_at,category:r.category_id,sub:r.subcategory,source:r.filing_source,tags:r.tags,body:r.body_text||""}:null})()`);
  const liveCount = () => ev(`live().length`);
  const sheetState = () => ev(`(()=>{const d=document.querySelector("dialog.ss[open]");if(!d)return null;const t=s=>d.querySelector(s)?.textContent||"";return {mode:d.dataset.mode,header:t(".ss-h"),reading:!!d.querySelector(".ss-reading:not(.is-failed)"),line:t(".ss-reading-line"),words:t(".ss-words"),author:t(".ss-name"),status:d.querySelector(".fp-status")?.dataset.kind||"",statusText:t(".fp-status-line"),path:t(".fp-path")}})()`);
  const pasteBar = (url) => ev(`(()=>{const i=document.getElementById("paste-url");i.focus();i.value=${JSON.stringify(url)};i.dispatchEvent(new InputEvent("input",{bubbles:true,inputType:"insertFromPaste"}));return true})()`);
  /* A slab of the dial: slot s sits at s × 45° clockwise from twelve; 7 is All topics. */
  async function clickSlab(slot, root = "dialog.ss") {
    const r = await ev(`(()=>{const d=document.querySelector(${JSON.stringify(root + " .qf-dial")});if(!d)return null;d.scrollIntoView({block:"center"});const b=d.getBoundingClientRect();return [b.left,b.top,b.width]})()`);
    if (!r) { problems.push(`${current}: walk: no dial in ${root}`); return; }
    const [l, t, w] = r, cx = l + w / 2, cy = t + w / 2, rad = (w / 200) * 67.7, a = (slot * 45 * Math.PI) / 180;
    await clickAt(cx + rad * Math.sin(a), cy - rad * Math.cos(a));
  }

  /* ── The walk (desktop) ── */
  current = "walk";
  console.log("Walk (1440 × 900):");
  await viewport("desktop");
  await fetch(O + "/fixture-api/__checkpoint", { method: "POST" });
  await library();
  await openCard("fixture-60");
  check("a card opens the sheet", await sheetOpen(), true);
  const left = await ev(`(()=>{const d=document.querySelector("dialog.ss[open]");const t=s=>d.querySelector(s)?.textContent||"";return {
    words:t(".ss-words").startsWith("I gave three AI agents"), author:t(".ss-name"), handle:t(".ss-handle"), when:t(".ss-when"),
    art:!!d.querySelector(".ss-left .ss-bare, .ss-left img.ss-bare-art"), cut:t(".ss-cut").startsWith("X shares only the start"),
    band:(()=>{const b=d.querySelector(".ss-left .ss-band");const i=b&&b.querySelector("img");return b?[Math.round(b.getBoundingClientRect().height),i.getAttribute("src"),!!(b.compareDocumentPosition(d.querySelector(".ss-words"))&4)]:null})(),
    noCapture:d.querySelector(".ss-words").classList.contains("ph-no-capture"), header:t(".ss-h"), open:t(".ss-open"), done:t(".ss-done")}})()`);
  check("the post's words, author and posted date are on screen; a post with no picture has its topic's clay band above the words (not the bare state)", left,
    { words: true, author: "Mira Okafor", handle: "@miraships", when: left && left.when && left.when.startsWith("Posted 28 Nov 2026 · Saved") ? left.when : "Posted 28 Nov 2026 · Saved …", art: false, cut: true,
      band: [140, "/img/topics/ai.jpg", true], noCapture: true, header: "Saved from X", open: "Open on X ↗", done: "Done" });
  check("at 1440 the post takes a third (340–400 px), the filing the rest",
    await ev(`(()=>{const d=document.querySelector("dialog.ss[open]");const l=d.querySelector(".ss-left").getBoundingClientRect().width,r=d.querySelector(".ss-right").getBoundingClientRect().width;return [l>=340&&l<=400, r/(l+r)>=0.6]})()`), [true, true]);
  check("…with the wheel folded, the filing is one column (status, readout, Subtopics, Tags, Side quest)",
    await ev(`(()=>{const d=document.querySelector("dialog.ss[open]");const x=s=>Math.round(d.querySelector(s).getBoundingClientRect().left);return x(".ss-ftopic")===x(".ss-subtopics-slot")&&x(".ss-subtopics-slot")===x(".ss-quest-slot")})()`), true);
  await click("dialog.ss .fp-change");
  check("…and with it unfolded, two columns: the wheel at the left, Subtopics, Tags and Side quest at the right",
    await ev(`(()=>{const d=document.querySelector("dialog.ss[open]");const r=s=>d.querySelector(s).getBoundingClientRect();return [r(".fp-wheel").right<=r(".ss-subtopics-slot").left, r(".ss-subtopics-slot").left===r(".ss-tags-slot").left&&r(".ss-tags-slot").left===r(".ss-quest-slot").left, r(".ss-subtopics-slot").top<r(".fp-wheel").bottom]})()`), [true, true, true]);
  await click("dialog.ss .fp-change");
  check("the post comes first: its words sit above Title and Note, under a YOURS line",
    await ev(`(()=>{const d=document.querySelector("dialog.ss[open]");const w=d.querySelector(".ss-words"),t=d.querySelector(".fp-title"),n=d.querySelector(".fp-note");
      return [!!(w.compareDocumentPosition(t)&4), !!(t.compareDocumentPosition(n)&4), d.querySelector(".ss-yours-h").textContent]})()`), [true, true, "Yours"]);
  check("a byline is not offered as a title: the field is empty, with a placeholder",
    await ev(`(()=>{const t=document.querySelector("dialog.ss .fp-title");return [t.value,t.placeholder]})()`), ["", "Add your own title"]);
  check("…and opening wrote nothing", (await rowOf("fixture-60")).title, "Mira Okafor on X");
  check("a short post is set large, a long one at 16/24", await ev(`document.querySelector("dialog.ss .ss-words").className.includes("is-mid")`), true);
  check("the status says Filed by you (a save the person filed)", await ev(`document.querySelector("dialog.ss .fp-status-main").textContent`), "Filed by you");
  await click('dialog.ss .fp-tags [data-tag="agents"]');
  check("click an on tag → off, no ✓, still in the row", await tagChip("agents"), { pressed: "false", check: false, hidden: false });
  check("…written at once", (await rowOf("fixture-60")).tags, []);
  check("…and a tag alone leaves the filing as it was (still Filed by you)", await ev(`document.querySelector("dialog.ss .fp-status-main").textContent`), "Filed by you");
  await click("dialog.ss .ss-done");
  await sleep(400);
  check("Done closes the sheet", await sheetOpen(), false);
  check("Done's toast offers Undo", await toastText(), "Saved to AI › Agents | Undo");
  await click("#toast-act");
  await sleep(300);
  check("Undo puts the tag back", (await rowOf("fixture-60")).tags, ["agents"]);

  // A typed title is the person's; Undo puts the row back.
  await openCard("fixture-60");
  await click("dialog.ss .fp-title");
  await type("Agents need handover notes");
  await click("dialog.ss .ss-done"); await sleep(500);
  check("a typed title is stored as the person's", await rowOf("fixture-60").then((r) => [r.title, r.title_edited]), ["Agents need handover notes", true]);
  await click("#toast-act"); await sleep(300);
  check("Undo restores the title as it was", await rowOf("fixture-60").then((r) => [r.title, r.title_edited]), ["Mira Okafor on X", null]);
  // Typed, then emptied again: the row as it was.
  await openCard("fixture-60");
  await click("dialog.ss .fp-title");
  await type("x"); await sleep(600);
  await ev(`(()=>{const t=document.querySelector("dialog.ss .fp-title");t.value="";t.dispatchEvent(new InputEvent("input",{bubbles:true,inputType:"deleteContentBackward"}));return true})()`);
  await sleep(600);
  check("emptying the title again goes back to how the row was", await rowOf("fixture-60").then((r) => [r.title, r.title_edited]), ["Mira Okafor on X", null]);
  await click("dialog.ss .ss-done"); await sleep(400);
  await ev(`document.getElementById("toast").classList.remove("show")`);
  // A real title shows as it is.
  await openCard("fixture-66");
  check("a web page keeps its real title", await ev(`document.querySelector("dialog.ss .fp-title").value`), "Small models, big context: a field guide");
  check("a short post is set large", await ev(`document.querySelector("dialog.ss .ss-words").className.includes("is-mid")||document.querySelector("dialog.ss .ss-words").className.includes("is-short")`), true);
  await press("Escape"); await sleep(400);

  // A guess stays a guess when only its tags change (today's dialog made it the person's).
  await openCard("fixture-62");
  check("an automatic filing opens as the app's guess", await ev(`document.querySelector("dialog.ss .fp-status").dataset.kind`), "guess");
  const someTag = await ev(`document.querySelector('dialog.ss .fp-tags .fp-chip[data-tag]:not(.is-on)')?.dataset.tag || null`);
  if (someTag) await click(`dialog.ss .fp-tags [data-tag="${someTag}"]`);
  await click("dialog.ss .ss-done"); await sleep(400);
  check("a tag change alone leaves filing_source automatic", (await rowOf("fixture-62")).filing_source, "automatic");

  // Title and Note, then Esc twice.
  await openCard("fixture-64");
  await click("dialog.ss .fp-title");
  await ev(`(()=>{const i=document.querySelector("dialog.ss .fp-title");i.select();return true})()`);
  await type("Reusable eval checklist");
  await click("dialog.ss .fp-note");
  await type("Run before every prompt change.");
  await press("Escape");
  check("Esc in the note leaves the field and keeps the text", await ev(`(()=>{const a=document.querySelector("dialog.ss .fp-note");return [a.value, document.activeElement!==a, !!document.querySelector("dialog.ss[open]")]})()`),
    ["Run before every prompt change.", true, true]);
  await press("Escape");
  await sleep(400);
  check("the second Esc closes the sheet", await sheetOpen(), false);
  check("…with the toast and Undo", await toastText(), "Saved to AI › Research | Undo");
  check("the row has the new title and note", await rowOf("fixture-64").then((r) => [r.title, r.note]), ["Reusable eval checklist", "Run before every prompt change."]);
  check("the card behind shows the new title", await ev(`document.querySelector('.card[data-id="fixture-64"]')?.textContent.includes("Reusable eval checklist")`), true);
  await click("#toast-act"); await sleep(300);
  check("Undo restores both", await rowOf("fixture-64").then((r) => [r.title, r.note, r.title_edited]), ["Eval checklist to reuse", null, true]);

  // Nothing closes by itself.
  await openCard("fixture-63");
  await click('dialog.ss .fp-subs .fp-chip[data-sub]:not(.is-on)');
  check("after a pick the status says Your pick", await ev(`document.querySelector("dialog.ss .fp-status-main").textContent`), "Your pick");
  await sleep(8000);
  check("8 s after a click the sheet is still open", await sheetOpen(), true);

  // Tab order: every control is reached, in the visual order, and Tab stays in the sheet.
  const order = await (async () => {
    await ev(`document.querySelector("dialog.ss .ss-h").focus()`);
    const seen = [];
    for (let i = 0; i < 60; i++) {
      await press("Tab");
      const k = await ev(`(()=>{const a=document.activeElement;if(!a||!a.closest("dialog.ss"))return "OUT";return (a.className||a.tagName).split(" ").filter(c=>!c.startsWith("is-")).join(".")+(a.dataset.tag?"#"+a.dataset.tag:a.dataset.sub?"/"+a.dataset.sub:a.dataset.quest?"~"+a.dataset.quest:"")})()`);
      if (seen.includes(k)) break;
      seen.push(k);
    }
    return seen;
  })();
  const at = (k) => order.findIndex((x) => x.includes(k));
  console.log("       Tab order: " + order.join(" → "));
  check("Tab never leaves the sheet", order.includes("OUT"), false);
  check("Tab reaches Open, Share, ⋯, ✕, Change topic, a subtopic, the tag field, a tag, Title, Note, a side quest, Done",
    ["ss-open", "ss-share", "ss-more", "ss-x", "fp-change", "fp-chip/", "INPUT", "fp-chip#", "fp-title", "fp-note", "fp-chip~", "ss-done"].filter((k) => at(k) < 0), []);
  check("…in the visual order: header, the post's pane (Title, Note), then the filing (topic, subtopics, tags, side quest), Done",
    ["ss-x", "fp-title", "fp-note", "fp-change", "fp-chip/", "fp-chip#", "fp-chip~", "ss-done"].map(at).every((v, i, a) => i === 0 || a[i - 1] < v), true);
  await click("dialog.ss .ss-x"); await sleep(400);
  check("✕ after a change closes with Undo", (await toastText()).endsWith("| Undo"), true);
  await click("#toast-act"); await sleep(300);

  // The ⋯ menu.
  await ev(`document.getElementById("toast").classList.remove("show")`);
  await openCard("fixture-61");
  await click("dialog.ss .ss-more");
  check("⋯ holds Read the post again, Copy link, Delete bookmark", await ev(`[...document.querySelectorAll("dialog.ss .ss-mi")].map(b=>b.textContent)`),
    ["Read the post again", "Copy link", "Delete bookmark"]);
  await press("Escape");
  check("Esc closes the menu, not the sheet", await ev(`[document.querySelector("dialog.ss .ss-menu").hidden, !!document.querySelector("dialog.ss[open]")]`), [true, true]);
  await press("Escape"); await sleep(400);
  check("Esc with no change closes without a toast", [await sheetOpen(), await toastText()], [false, ""]);

  // Delete from ⋯: the sheet closes, the card goes, the toast offers Undo.
  await openCard("fixture-67");
  await click("dialog.ss .ss-more");
  await click('dialog.ss .ss-mi[data-mi="delete"]');
  await sleep(600);
  check("Delete bookmark closes the sheet and removes the card", [await sheetOpen(), await ev(`!!document.querySelector('.card[data-id="fixture-67"]')`)], [false, false]);
  check("…with Undo", await toastText(), "Bookmark deleted. | Undo");
  await click("#toast-act"); await sleep(400);
  check("Undo brings it back", await ev(`!!document.querySelector('.card[data-id="fixture-67"]')`), true);

  // "Read it now" on the row with nothing read.
  current = "read";
  await fetch(O + "/fixture-api/__rollback", { method: "POST" });
  await library({ unread: true });
  await openCard("fixture-65");
  check("the unread row shows the bare state", await ev(`(()=>{const d=document.querySelector("dialog.ss[open]");return [!!d.querySelector(".ss-bare"), d.querySelector(".ss-bare-line")?.textContent, !d.querySelector(".ss-words")]})()`),
    [true, "This post hasn't been read yet.", true]);
  await click("dialog.ss .ss-readnow");
  await sleep(2500);
  check("Read it now fills its words", await ev(`document.querySelector("dialog.ss .ss-words")?.textContent.startsWith("Stop asking which automation tool")`), true);
  check("…and says what it got (a text-only post: its words; the avatar is not a picture)", await ev(`document.querySelector("dialog.ss .ss-readmsg")?.textContent`), "Got the post's words.");
  check("…and the sheet stayed open", await sheetOpen(), true);
  await click("dialog.ss .ss-done"); await sleep(400);

  /* ── Adding a bookmark: the save sheet's new mode (step C2) ── */
  current = "add";
  console.log("Add (1440 × 900):");
  await fetch(O + "/fixture-api/__rollback", { method: "POST" });
  await library();
  const L1 = freshX();
  const before = await liveCount();
  await pasteBar(L1);
  await sleep(350);
  check("the paste bar saves the link at once", !!(await rowFor(L1)), true);
  check("…one new bookmark", (await liveCount()) - before, 1);
  const reading = await sheetState();
  check("the save sheet opens in new mode, reading the post", reading && [reading.mode, reading.header, reading.reading, reading.line],
    ["new", "✓ Saved to bookmarker", true, "Reading the post on X…"]);
  check("the entry dialog has handed over", await ev(`document.getElementById("add-dialog").open`), false);
  check("Title and Note are usable while it reads", await ev(`(()=>{const d=document.querySelector("dialog.ss[open]");const t=d.querySelector(".fp-title"),n=d.querySelector(".fp-note");return !!t&&!t.disabled&&!!n&&!n.disabled&&!!t.getClientRects().length})()`), true);
  check("the status never says Filed before Done", /Filed/.test(reading ? reading.statusText : ""), false);
  await sleep(2600);
  const read = await sheetState();
  check("the post's words and author appear", read && [read.reading, read.words.startsWith("Agents don't need a smarter model"), read.author], [false, true, "Lena Marsh"]);
  check("the status is the app's guess (or not filed), never Filed", !!read && ["guess", "notFiled"].includes(read.status) && !/Filed/.test(read.statusText), true);
  check("the read is written to the row (its words)", (await rowFor(L1)).body.startsWith("Agents don't need"), true);
  check("the card behind shows the post's words", await ev(`(()=>{const r=borks.get(stableID(${JSON.stringify(L1)}));const c=r&&document.querySelector('.card[data-id="'+r.id+'"]');return !!c&&c.textContent.includes("Agents don't need")})()`), true);
  check("a byline is not offered as a title", await ev(`document.querySelector("dialog.ss .fp-title").value`), "");
  check("new mode's final button says Bookmark (same place and size)", await ev(`(()=>{const b=document.querySelector("dialog.ss .ss-done");const r=b.getBoundingClientRect();return [b.textContent,Math.round(r.width),Math.round(r.height),b.closest(".ss-foot")?true:false]})()`), ["Bookmark", 160, 48, true]);
  check("the post has its topic's clay band (no picture), and the filing has two columns", await ev(`(()=>{const d=document.querySelector("dialog.ss[open]");const r=s=>d.querySelector(s).getBoundingClientRect();return [!!d.querySelector(".ss-left .ss-band img"), r(".fp-wheel").right<=r(".ss-subtopics-slot").left]})()`), [true, true]);
  // 1440 × 900, a typical bookmark (12 subtopics, 3 tags on, the 54-tag
  // library, 3 side quests): everything in the filing pane shows without scrolling.
  for (let i = 0; i < 3; i++) await click("dialog.ss .fp-tags .fp-chip[data-tag]:not(.is-on):not([hidden])");
  await ev(`(()=>{const p=SaveSheet.current().panel;p.setQuests([...liveMissions().map(m=>({id:m.id,title:m.title})),{id:"walk-q1",title:"Learn to cook dal"},{id:"walk-q2",title:"Ship the side project"}]);return true})()`);
  await sleep(300);
  check("…3 tags on, 3 side quests", await ev(`[document.querySelectorAll("dialog.ss .fp-tags .fp-chip.is-on").length, document.querySelectorAll("dialog.ss .fp-quest .fp-chip[data-quest]").length]`), [3, 3]);
  check("at 1440 × 900 the filing pane does not scroll; the last tag row and the side-quest chips are inside it",
    await ev(`(()=>{const d=document.querySelector("dialog.ss[open]");const pane=d.querySelector(".ss-right"),p=pane.getBoundingClientRect();
      const vis=s=>[...d.querySelectorAll(s)].filter(e=>!e.hidden&&e.getClientRects().length);
      const tags=vis(".fp-tags .fp-chip"),quests=vis(".fp-quest .fp-chip, .fp-quest .fp-chip-new"),subs=vis(".fp-subs .fp-chip, .fp-subs .fp-more");
      const inside=e=>{const r=e.getBoundingClientRect();return r.top>=p.top&&r.bottom<=p.bottom-8};
      const rows=new Set(tags.map(e=>Math.round(e.getBoundingClientRect().top))).size;
      return {scrolls:pane.scrollHeight>pane.clientHeight+1,tagsIn:tags.length>0&&tags.every(inside),tagRows:rows,questsIn:quests.length>0&&quests.every(inside),subsIn:subs.every(inside),
        expandIn:inside(d.querySelector(".fp-expand"))}})()`),
    { scrolls: false, tagsIn: true, tagRows: 3, questsIn: true, subsIn: true, expandIn: true });
  await ev(`(()=>{SaveSheet.current().panel.setQuests(liveMissions().map(m=>({id:m.id,title:m.title})));return true})()`);
  await clickSlab(2);
  await sleep(300);
  check("a slab click → Your pick", (await sheetState()).statusText.startsWith("Your pick"), true);
  await sleep(8000);
  check("8 s after the pick the sheet is still open", await sheetOpen(), true);
  // Tags: Enter adds, with a message; Esc with a half-typed tag clears the field, not the sheet.
  await ev(`(()=>{const i=document.querySelector("dialog.ss .fp-tagfield input");i.scrollIntoView({block:"center"});i.focus();return true})()`);
  await type("croc");
  await press("Enter");
  check("croc + Enter → Added #croc, on", [await ev(`document.querySelector("dialog.ss .fp-tags .fp-msg").textContent`), (await tagChip("croc") || {}).pressed], ["Added #croc", "true"]);
  check("…and written", (await rowFor(L1)).tags.includes("croc"), true);
  await type("hal");
  await press("Escape");
  check("Esc with a half-typed tag clears the field and keeps the sheet", [await ev(`document.querySelector("dialog.ss .fp-tagfield input").value`), await sheetOpen()], ["", true]);
  // "All topics": a touch marks, the list stays; the coral button finishes.
  await clickSlab(7);
  await sleep(500);
  check("the wheel's All topics seat opens the topic list", await ev(`document.getElementById("topic-dialog").open`), true);
  const firstSub = await ev(`(()=>{const c=[...document.querySelectorAll("#tp-list [data-tp-sub]")].filter(x=>x.dataset.tpSub&&!x.classList.contains("on"));return c.length>1?[c[0].dataset.tpOf,c[0].dataset.tpSub,c[1].dataset.tpSub]:null})()`);
  check("the list opens on the current topic, with its subtopics", !!firstSub, true);
  if (firstSub) {
    await click(`#tp-list [data-tp-sub="${firstSub[1]}"]`);
    check("a touch marks it and the list stays open", [await ev(`document.getElementById("topic-dialog").open`), await ev(`document.querySelector('#tp-list [data-tp-sub="${firstSub[1]}"]').classList.contains("on")`)], [true, true]);
    await click(`#tp-list [data-tp-sub="${firstSub[2]}"]`);
    const useText = await ev(`document.getElementById("tp-use").textContent`);
    check("a second touch moves the mark; the button says Use …", useText.startsWith("Use ") && useText.endsWith(firstSub[2]), true);
    await click("#tp-use");
    await sleep(500);
    const after = await sheetState();
    check("Use … closes the list and the sheet has the pick", [await ev(`document.getElementById("topic-dialog").open`), after.path.endsWith(firstSub[2]), after.statusText.startsWith("Your pick")], [false, true, true]);
  }
  // Cancel changes nothing.
  const pathBefore = (await sheetState()).path;
  await clickSlab(7); await sleep(500);
  const other = await ev(`(()=>{const c=[...document.querySelectorAll("#tp-list [data-tp-sub]")].find(x=>x.dataset.tpSub&&!x.classList.contains("on"));return c?c.dataset.tpSub:null})()`);
  if (other) await click(`#tp-list [data-tp-sub="${other}"]`);
  await click('#topic-dialog [data-act="tp-cancel"]'); await sleep(500);
  check("Cancel in the list changes nothing", [await ev(`document.getElementById("topic-dialog").open`), (await sheetState()).path], [false, pathBefore]);
  // ⌘Enter is Done: the toast says where, with Undo; Undo takes the save away.
  await ev(`document.querySelector("dialog.ss .ss-h").focus()`);
  await press("Enter", { meta: true });
  await sleep(500);
  check("⌘Enter closes the sheet", await sheetOpen(), false);
  const doneToast = await toastText();
  check("…with the toast Saved to … · Undo", doneToast.startsWith("Saved to ") && doneToast.endsWith("| Undo"), true);
  check("Done makes the filing the person's", (await rowFor(L1)).source, "user");
  await click("#toast-act"); await sleep(500);
  check("Undo removes the save from the Library", [(await rowFor(L1)).deleted, await ev(`(()=>{const r=borks.get(stableID(${JSON.stringify(L1)}));return !!document.querySelector('.card[data-id="'+r.id+'"]')})()`)], [true, false]);

  // N: the entry dialog, then Enter saves and the same sheet opens. Esc keeps an untouched guess a guess.
  await ev(`(()=>{document.getElementById("toast").classList.remove("show");document.activeElement&&document.activeElement.blur&&document.activeElement.blur();return true})()`);
  await press("n");
  await sleep(400);
  check("N opens the entry dialog", await ev(`(()=>{const d=document.getElementById("add-dialog");return [d.open, document.getElementById("add-h").textContent, document.getElementById("add-hint").textContent, document.activeElement===document.getElementById("add-url")]})()`),
    [true, "Bookmark a link", "Paste it and it's saved. Then choose where it goes.", true]);
  const L2 = freshX();
  await type(L2);
  check("a typed link waits for Enter (nothing saved yet)", await rowFor(L2), null);
  await press("Enter");
  await sleep(400);
  check("Enter saves it and the same sheet opens", [(await sheetState() || {}).mode, !!(await rowFor(L2))], ["new", true]);
  await sleep(2600);
  await ev(`document.querySelector("dialog.ss .ss-h").focus()`);
  await press("Escape");
  await sleep(500);
  check("Esc closes it with the toast and Undo", [await sheetOpen(), (await toastText()).endsWith("| Undo")], [false, true]);
  check("…and an untouched guess stays the app's guess", (await rowFor(L2)).source, "automatic");

  // ⌘V on the page.
  await ev(`(()=>{document.getElementById("toast").classList.remove("show");return true})()`);
  const L3 = freshX();
  await ev(`(()=>{document.activeElement&&document.activeElement.blur&&document.activeElement.blur();const dt=new DataTransfer();dt.setData("text/plain",${JSON.stringify(L3)});document.body.dispatchEvent(new ClipboardEvent("paste",{clipboardData:dt,bubbles:true,cancelable:true}));return true})()`);
  await sleep(400);
  check("⌘V on the page saves and opens the same sheet", [(await sheetState() || {}).mode, !!(await rowFor(L3))], ["new", true]);
  await click("dialog.ss .ss-x"); await sleep(400);
  // A dropped link.
  await ev(`(()=>{document.getElementById("toast").classList.remove("show");return true})()`);
  const L4 = freshX();
  await ev(`(()=>{const dt=new DataTransfer();dt.setData("text/uri-list",${JSON.stringify(L4)});for(const t of ["dragenter","dragover","drop"])document.body.dispatchEvent(new DragEvent(t,{dataTransfer:dt,bubbles:true,cancelable:true}));return true})()`);
  await sleep(400);
  check("a dropped link saves and opens the same sheet", [(await sheetState() || {}).mode, !!(await rowFor(L4))], ["new", true]);
  await click("dialog.ss .ss-x"); await sleep(400);

  // A link already in the library: that bookmark, not a second one.
  await ev(`(()=>{document.getElementById("toast").classList.remove("show");return true})()`);
  // (Saved rows are keyed by stableID(url); the fixture's own rows are not, so use one saved above.)
  const have = L2, haveID = (await rowFor(L2)).id;
  const count = await liveCount();
  await pasteBar(have);
  await sleep(400);
  check("a link you have shows that bookmark, and saves nothing", [await ev(`!document.getElementById("add-dupe").hidden`), await ev(`document.getElementById("dupe-title").textContent.length>0`), (await liveCount()) - count, await sheetOpen()], [true, true, 0, false]);
  await click('#add-dialog [data-act="dupe-open"]'); await sleep(600);
  check("Open it opens that bookmark", [(await sheetState() || {}).mode, await ev(`SaveSheet.current()&&SaveSheet.current().id`)], ["open", haveID]);
  await press("Escape"); await sleep(400);

  // Nothing to read: the pane says so, with Open and Try again; the bookmark is saved.
  const L5 = `https://x.com/nobodyknown/status/21339${String(Date.now()).slice(-9)}`;
  await pasteBar(L5);
  await sleep(1500);
  check("a post that shares nothing: the pane says so, with Open on X and Try again",
    await ev(`(()=>{const d=document.querySelector("dialog.ss[open] .ss-reading.is-failed");return d?[d.querySelector(".ss-reading-line").textContent,d.querySelector(".ss-failopen")?.textContent,d.querySelector(".ss-retry")?.textContent]:null})()`),
    ["X didn't share this post's text. The bookmark is saved.", "Open on X ↗", "Try again"]);
  check("…and the bookmark is saved", !!(await rowFor(L5)) && !(await rowFor(L5)).deleted, true);
  await click("dialog.ss .ss-x"); await sleep(400);

  // "Sort your bookmarks": its dial and its More… still file a card through the same list.
  current = "triage";
  await ev(`(()=>{document.getElementById("toast").classList.remove("show");return true})()`);
  await ev(`Triage.open({ deck: "guesses" })`); await sleep(700);
  const triID = await ev(`document.querySelector("dialog[open] article[data-id]")?.dataset.id || null`);
  check("Sort your bookmarks opens on a guess", !!triID, true);
  if (triID) {
    await clickSlab(7, "dialog[open]:not(.ss)"); await sleep(500);
    check("its More… opens the same topic list", await ev(`document.getElementById("topic-dialog").open`), true);
    const tsub = await ev(`(()=>{const c=[...document.querySelectorAll("#tp-list [data-tp-sub]")].find(x=>x.dataset.tpSub&&!x.classList.contains("on"));return c?[c.dataset.tpOf,c.dataset.tpSub]:null})()`);
    if (tsub) {
      await click(`#tp-list [data-tp-sub="${tsub[1]}"]`);
      check("a touch marks; the list stays", await ev(`document.getElementById("topic-dialog").open`), true);
      await click("#tp-use"); await sleep(700);
      check("Use … files that card, as before", await ev(`(()=>{const r=borks.get(${JSON.stringify(triID)});return [r.category_id,r.subcategory,r.filing_source]})()`), [tsub[0], tsub[1], "user"]);
    }
    await ev(`Triage.close()`); await sleep(400);
  }

  /* ── Screenshots ── */
  if (SHOTS) {
    current = "shots";
    console.log("Screenshots:");
    for (const vp of SKIP_C1 ? [] : ["desktop", "mobile"]) {
      await viewport(vp);
      const sfx = `-${vp}`;
      await fetch(O + "/fixture-api/__rollback", { method: "POST" });
      await library();
      const shotOf = async (rid, name, js = null) => {
        if (!wanted(name)) return;
        await openCard(rid);
        if (js) { await ev(js); await sleep(500); }
        await shot(name + sfx);
        await ev(`SaveSheet.isOpen() && SaveSheet.close("x")`); await sleep(400);
        await ev(`(()=>{const t=document.getElementById("toast");t&&t.classList.remove("show");return true})()`);
      };
      await shotOf("fixture-60", "21-detail-x-long");
      await shotOf("fixture-61", "22-detail-x-video");
      await shotOf("fixture-62", "c1-text-only-avatar");
      await shotOf("fixture-66", "c1-web-page");
      await shotOf("fixture-67", "c1-instagram-reel");
      await shotOf("fixture-60", "c1-tags-filtered", `(()=>{const i=document.querySelector("dialog.ss .fp-tagfield input");i.scrollIntoView({block:"center"});i.focus();i.value="mor";i.dispatchEvent(new InputEvent("input",{bubbles:true,inputType:"insertText",data:"o"}));return true})()`);
      await shotOf("fixture-60", "c1-wheel-unfolded", `(()=>{const b=document.querySelector("dialog.ss .fp-change");b.click();return true})()`);
      await shotOf("fixture-60", "c1-menu", `(()=>{document.querySelector("dialog.ss .ss-more").click();return true})()`);
      if (ONLY.length && !wanted("c1-toast-after-done")) continue;
      // The toast after Done.
      await openCard("fixture-60");
      await click("dialog.ss .ss-done"); await sleep(500);
      await shot("c1-toast-after-done" + sfx);
      await ev(`(()=>{document.getElementById("toast").classList.remove("show");return true})()`);
      // The bare row, before and after "Read it now".
      await fetch(O + "/fixture-api/__rollback", { method: "POST" });
      await library({ unread: true });
      await openCard("fixture-65");
      await shot("c1-bare-before-read" + sfx);
      await click("dialog.ss .ss-readnow"); await sleep(2500);
      await shot("c1-bare-after-read" + sfx);
      await ev(`SaveSheet.isOpen() && SaveSheet.close("x")`); await sleep(300);
    }
    /* Step C2: adding a bookmark, at both sizes. */
    const hideToast = () => ev(`(()=>{document.getElementById("toast").classList.remove("show");return true})()`);
    const closeAll = async () => { await ev(`(()=>{SaveSheet.isOpen()&&SaveSheet.close("x");for(const d of document.querySelectorAll("dialog[open]"))d.close();return true})()`); await sleep(400); await hideToast(); };
    // On a phone the sheet is one column: bring a part of it into view before the shot.
    const into = (sel) => ev(`(()=>{const e=document.querySelector(${JSON.stringify(sel)});e&&e.scrollIntoView({block:"start"});return !!e})()`);
    for (const vp of ["desktop", "mobile"]) {
      current = `c2-shots-${vp}`;
      await viewport(vp);
      const sfx = `-${vp}`;
      await fetch(O + "/fixture-api/__rollback", { method: "POST" });
      await library();
      if (wanted("c2-entry")) {
        await ev(`openAdd()`); await sleep(500);
        await shot("c2-entry" + sfx);
        await closeAll();
      }
      // Paste → reading → read → tags.
      const link = freshX();
      await pasteBar(link);
      await sleep(300);
      if (wanted("23-add-reading")) await shot("23-add-reading" + sfx);
      await sleep(2700);
      if (wanted("24-add-read")) await shot("24-add-read" + sfx);
      await ev(`(()=>{const i=document.querySelector("dialog.ss .fp-tagfield input");i.scrollIntoView({block:"center"});i.focus();return true})()`);
      await type("cro");
      if (wanted("25-tags-search")) await shot("25-tags-search" + sfx);
      await type("c"); await press("Enter");
      if (wanted("26-tag-added")) await shot("26-tag-added" + sfx);
      await clickSlab(2); await sleep(400);
      if (vp === "mobile") await into("dialog.ss .ss-status-slot");
      if (wanted("c2-your-pick")) await shot("c2-your-pick" + sfx);
      await clickSlab(7); await sleep(500);
      const sub = await ev(`(()=>{const c=[...document.querySelectorAll("#tp-list [data-tp-sub]")].find(x=>x.dataset.tpSub&&!x.classList.contains("on"));return c?c.dataset.tpSub:null})()`);
      if (sub) await click(`#tp-list [data-tp-sub="${sub}"]`);
      if (wanted("c2-topic-list-marked")) await shot("c2-topic-list-marked" + sfx);
      await click("#tp-use"); await sleep(500);
      await click("dialog.ss .ss-done"); await sleep(600);
      if (wanted("c2-toast-after-done")) await shot("c2-toast-after-done" + sfx);
      await hideToast();
      // A link you have.
      await pasteBar(link); await sleep(500);
      if (wanted("c2-duplicate")) await shot("c2-duplicate" + sfx);
      await closeAll();
      // Nothing to read.
      await pasteBar(`https://x.com/nobodyknown/status/21339${String(Date.now()).slice(-9)}`);
      await sleep(1500);
      if (wanted("c2-read-failed")) await shot("c2-read-failed" + sfx);
      await closeAll();
      // "Sort your bookmarks", unchanged.
      if (wanted("c2-sort-unchanged")) {
        await ev(`Triage.open({ deck: "guesses" })`); await sleep(900);
        await shot("c2-sort-unchanged" + sfx);
        await ev(`Triage.close()`); await sleep(400);
      }
    }
  }
  ws.close();
} finally {
  stop();
}
console.log(`\n${pass} passed, ${fail} failed.`);
if (networkErrors) console.log(`${networkErrors} failed network load(s) (dead covers, blocked analytics, the blocked reads); not counted.`);
if (problems.length) {
  console.error(`${problems.length} page error(s):`);
  for (const p of problems) console.error("  " + p);
}
process.exit(fail || problems.length ? 1 : 0);
