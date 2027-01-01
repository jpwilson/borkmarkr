#!/usr/bin/env node
/**
 * The web app says "bookmark", never "bork" (release/web-upscale DESIGN.md,
 * rule 6). This lint reads the files a person sees words from and fails on
 * any "bork" / "borks" / "borked" / "borking" (whole word, any case) left in
 * visible text: HTML text and attributes, and the strings and templates the
 * scripts draw from.
 *
 *     node Scripts/test_ui_words.mjs
 *
 * Not visible, so not checked: comments, and names in code (variables,
 * functions, `data-*` and CSS names, ids, stored keys, analytics events),
 * which the pattern skips because they touch a letter, `_`, `-`, `.`, `$`,
 * `#` or `/`, or are a key (`borks:`) or a declaration (`let borks`).
 * The brand "bookmarker" and "Bookmark Bay" never match.
 *
 * Out of scope by design: docs/palace/* (Bookmark Bay), the long-tail SEO
 * pages (docs/*.html other than index.html), docs/filing-suggest.js.
 */
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const FILES = ["docs/index.html", "docs/browse.js", "docs/triage.js", "docs/revisit.js",
  "docs/import.js", "docs/quick-file.js", "docs/words.js", "docs/save-card.js", "docs/plan.js"];

/* Every exception, with its reason. A line is excused when it contains the text. */
const ALLOW = [
  // BrowseSort's stored option key (localStorage "bm.browse-sort.*"), not a label.
  { file: "docs/browse.js", text: 'const ALL = ["borks", "recent", "alpha"];' },
  { file: "docs/browse.js", text: 'const FALLBACK = "borks";' },
  // TopicShare's count line is pinned to Core/TopicShare.swift by test_browse
  // and test_topic_share.swift; it changes with the iPhone's wording step.
  { file: "docs/browse.js", text: 'const countedBorks = (n) => `${n} bork${n === 1 ? "" : "s"}`;' },
];

/* Blank out comments, keeping line numbers. `//` only counts after
   whitespace or at the start of a line, so "https://" survives. */
function stripComments(src) {
  const blank = (m) => m.replace(/[^\n]/g, " ");
  return src
    .replace(/<!--[\s\S]*?-->/g, blank)
    .replace(/\/\*[\s\S]*?\*\//g, blank)
    .replace(/(^|[ \t])\/\/[^\n]*/gm, blank);
}

const WORD = /(?<![\w$.\-#/])bork(s|ed|ing)?(?![\w$\-(])/gi;
const failures = [];
let checked = 0;
for (const rel of FILES) {
  const file = path.join(ROOT, rel);
  if (!fs.existsSync(file)) continue;
  checked++;
  const raw = fs.readFileSync(file, "utf8").split("\n");
  const lines = stripComments(raw.join("\n")).split("\n");
  lines.forEach((line, i) => {
    for (const m of line.matchAll(WORD)) {
      const after = line.slice(m.index + m[0].length), before = line.slice(0, m.index);
      if (/^\.[A-Za-z_$]/.test(after)) continue;                               // a member: borks.get
      if (/(^|[{,(])\s*$/.test(before) && /^\s*:/.test(after)) continue;       // a key: { borks: n }
      if (/(^|[;{])\s*$/.test(before) && /^\s*=[^=>]/.test(after)) continue;  // an assignment: borks = …
      if (/\b(let|const|var|function)\s+$/.test(before)) continue;             // a declaration
      if (ALLOW.some((a) => a.file === rel && raw[i].includes(a.text))) continue;
      failures.push(`${rel}:${i + 1}: "${m[0]}" in: ${raw[i].trim().slice(0, 160)}`);
    }
  });
}

/* docs/words.js itself: the noun counts the way a person does. */
const ctx = vm.createContext({});
vm.runInContext(fs.readFileSync(path.join(ROOT, "docs/words.js"), "utf8") + ";globalThis.W=Words", ctx);
const W = ctx.W;
for (const [n, want] of [[0, "0 bookmarks"], [1, "1 bookmark"], [10, "10 bookmarks"]])
  if (W.noun(n) !== want) failures.push(`docs/words.js: Words.noun(${n}) is "${W.noun(n)}", want "${want}"`);
if (W.create !== "Bookmark a link" || W.submit !== "Save") failures.push("docs/words.js: the create action or the submit button changed");
if (W.tagAdded("croc") !== "Added #croc") failures.push("docs/words.js: tagAdded");

if (checked !== FILES.length) {
  console.error(`test_ui_words: expected ${FILES.length} files, found ${checked}.`);
  process.exit(1);
}
if (failures.length) {
  console.error(`${failures.length} visible "bork" left. The word is "bookmark" (DESIGN.md rule 6):`);
  for (const f of failures) console.error("  " + f);
  process.exit(1);
}
console.log(`UI words: no visible "bork" in ${FILES.length} files.`);
