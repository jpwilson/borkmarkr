#!/usr/bin/env node
/* The save sheet's pure helpers (docs/save-sheet.js): links in a post's text,
   the date line, what "Read the post again" says, and what Undo writes.
   The sheet itself is walked by Scripts/walk_save_sheet.mjs. */
import { createRequire } from "node:module";
import assert from "node:assert/strict";

const require = createRequire(import.meta.url);
globalThis.PostContent = require("../docs/post-content.js").PostContent;
const { SaveSheet } = require("../docs/save-sheet.js");

let n = 0;
const ok = (name, fn) => { fn(); n++; console.log(`  ok  ${name}`); };

ok("linkify keeps text as text and makes http(s) links anchors", () => {
  const out = SaveSheet.linkify("Read https://example.com/a/b?c=1. Then <b>bold</b> stays text");
  assert.deepEqual(out, [
    { text: "Read " },
    { href: "https://example.com/a/b?c=1", label: "example.com/a/b?c=1" },
    { text: ". Then <b>bold</b> stays text" },
  ]);
});
ok("linkify never makes a javascript: or data: link", () => {
  const out = SaveSheet.linkify("javascript:alert(1) data:text/html,x");
  assert.ok(out.every((p) => !p.href));
});
ok("linkify adds https to www links and cuts long labels", () => {
  const out = SaveSheet.linkify("see www.example.org/" + "x".repeat(60));
  assert.equal(out[1].href.startsWith("https://www.example.org/"), true);
  assert.equal(out[1].label.length, 36);
  assert.ok(out[1].label.endsWith("…"));
});
ok("linkify on empty text", () => assert.deepEqual(SaveSheet.linkify(""), []));

const NOW = Date.parse("2026-12-16T12:00:00Z");
ok("dateLine: posted (from the X status ID) with its year, saved without this year", () => {
  const row = { platform: "x", url: "https://x.com/miraships/status/2126693642138554385", saved_at: "2026-12-16T09:00:00Z" };
  assert.equal(SaveSheet.dateLine(row, NOW), "Posted 28 Nov 2026 · Saved 16 Dec");
});
ok("dateLine: a web page has only its saved date; another year shows it", () => {
  assert.equal(SaveSheet.dateLine({ platform: "web", url: "https://a.example/x", saved_at: "2025-03-02T09:00:00Z" }, NOW), "Saved 2 Mar 2025");
  assert.equal(SaveSheet.dateLine({ platform: "web", url: "https://a.example/x" }, NOW), "");
});

const before = { platform: "x", url: "https://x.com/a/status/2131293233345486865", title: "A on X", body_text: null, image_url: null };
ok("readMessage: words and a picture", () => {
  const after = { ...before, body_text: "Twenty words or so, read from the post itself, nothing cut.", image_url: "https://pbs.twimg.com/media/abc.jpg" };
  assert.equal(SaveSheet.readMessage(before, after, { updated: 1 }, "X"), "Got the post's words and picture.");
});
ok("readMessage: words only (an avatar is not the post's picture)", () => {
  const after = { ...before, body_text: "Twenty words or so, read from the post itself, nothing cut.", image_url: "https://pbs.twimg.com/profile_images/1/a_400x400.jpg" };
  assert.equal(SaveSheet.readMessage(before, after, { updated: 1 }, "X"), "Got the post's words.");
});
ok("readMessage: a cut X post says the rest is on X", () => {
  const after = { ...before, body_text: "The start of a long post that X cut off right about here when…" };
  assert.equal(SaveSheet.readMessage(before, after, { updated: 1 }, "X"), "X shares only the start of long posts. The rest is on X.");
});
ok("readMessage: nothing came back, or the queue was busy", () => {
  assert.equal(SaveSheet.readMessage(before, before, { updated: 0, failed: 1 }, "X"), "X didn't answer. Your bookmark is unchanged.");
  assert.equal(SaveSheet.readMessage(before, before, { busy: true }, "X"), "Another read is running. Try again in a moment.");
});

ok("undoPatch writes back only what the sheet touched, as the row had it", () => {
  const original = { title: "Eval checklist to reuse", title_edited: true, note_text: null, note_date: null, tags: ["evals"], category_id: "ai" };
  const touched = new Set(["title", "note_text", "note_date", "tags_removed", "quest_ids"]);
  assert.deepEqual(SaveSheet.undoPatch(original, touched, ["q1"]),
    { title: "Eval checklist to reuse", note_text: null, note_date: null, quest_ids: ["q1"] });
  assert.deepEqual(SaveSheet.undoPatch(original, new Set(), []), {});
});
ok("monogram", () => {
  assert.equal(SaveSheet.monogram("@miraships"), "M");
  assert.equal(SaveSheet.monogram(""), "•");
});
ok("the open mode is defined, and a mode can be added", () => {
  assert.ok(SaveSheet.MODES.open);
  assert.equal(SaveSheet.MODES.open.wheelOpen, false);
  SaveSheet.defineMode("probe", { header: () => "x", menu: () => [], panel: () => ({ mode: "new" }), finish: () => "" });
  assert.equal(SaveSheet.MODES.probe.toastAlways, true);
  delete SaveSheet.MODES.probe;
});
console.log(`test_save_sheet: ${n} passed`);
