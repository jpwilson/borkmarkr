#!/usr/bin/env node
/**
 * A headless walk over the save sheet's open mode (docs/save-sheet.js) in the
 * fixture library, with real keys and clicks, and optionally its screenshots.
 *
 *     PORT=4931 node Scripts/walk_save_sheet.mjs [--shots=<folder>]
 *
 * Starts the fixture server (Scripts/preview_web_fixture.mjs) on PORT and a
 * headless Chrome on CDP_PORT (default PORT + 4448) with a throw-away profile,
 * the same driver as Scripts/capture_web_review.mjs. Skips (exit 0) when
 * Chrome is missing. Fails on any failed check, page exception or console
 * error. With --shots, writes release/web-upscale step C1's screenshots at
 * 1440 × 900 and 390 × 844 into the folder; --only=a,b takes just those.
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
  const KEYS = { Enter: { code: "Enter", vk: 13, text: "\r" }, Tab: { code: "Tab", vk: 9 }, Escape: { code: "Escape", vk: 27 } };
  async function press(key, { shift = false } = {}) {
    const k = KEYS[key];
    const modifiers = shift ? 8 : 0;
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
    noCapture:d.querySelector(".ss-words").classList.contains("ph-no-capture"), header:t(".ss-h"), open:t(".ss-open")}})()`);
  check("the post's words, author and posted date are on screen; no topic art in the left pane", left,
    { words: true, author: "Mira Okafor", handle: "@miraships", when: left && left.when && left.when.startsWith("Posted 28 Nov 2026 · Saved") ? left.when : "Posted 28 Nov 2026 · Saved …", art: false, cut: true, noCapture: true, header: "Saved from X", open: "Open on X ↗" });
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
  check("…in the visual order: header, topic, subtopics, tags, Title, Note, side quest, Done",
    ["ss-x", "fp-change", "fp-chip/", "fp-chip#", "fp-title", "fp-note", "fp-chip~", "ss-done"].map(at).every((v, i, a) => i === 0 || a[i - 1] < v), true);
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

  /* ── Screenshots ── */
  if (SHOTS) {
    current = "shots";
    console.log("Screenshots:");
    for (const vp of ["desktop", "mobile"]) {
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
