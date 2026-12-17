// categorize's optional `about` line (supabase/functions/_shared/about.mjs):
// bounded and cleaned, null when missing or junk, and wired into the one
// existing model call without loosening the rest of the validation.
//   node Scripts/test_categorize_about.mjs
import assert from "node:assert/strict";
import fs from "node:fs";
import { ABOUT_MAX, ABOUT_RULE, cleanAbout } from "../supabase/functions/_shared/about.mjs";

let checks = 0;
const ok = (fn) => { fn(); checks++; };

// ── An answer without `about` (every model reply before this change) is fine
ok(() => {
  assert.equal(cleanAbout(undefined), null);
  assert.equal(cleanAbout(null), null);
});

// ── Kept as given when it is a plain sentence within the bound
ok(() => {
  assert.equal(cleanAbout("Sourdough needs 24 hours to proof, not 4."), "Sourdough needs 24 hours to proof, not 4.");
  assert.equal(cleanAbout("  \"A rooftop orchard, three years in.\"  "), "A rooftop orchard, three years in.");
  assert.equal(cleanAbout("Line one\nline two"), "Line one line two");
  assert.equal(cleanAbout("Planting dwarf apples on a roof https://t.co/abc123"), "Planting dwarf apples on a roof");
});

// ── Wrong types and empty answers are null
ok(() => {
  for (const v of [17, true, {}, ["a sentence about soil"], "", "   ", "null", "None", "N/A", "unknown", "…", "short"]) {
    assert.equal(cleanAbout(v), null, JSON.stringify(v));
  }
});

// ── Bounded: never longer than ABOUT_MAX, cut on a word, marked with …
ok(() => {
  assert.equal(ABOUT_MAX, 110);
  const long = "How a small team planted a rooftop orchard of dwarf apples, what the wind did to it, and the three changes that saved it in year two";
  const got = cleanAbout(long);
  assert.ok(got.length <= ABOUT_MAX, `${got.length}`);
  assert.ok(got.endsWith("…"));
  assert.ok(long.startsWith(got.slice(0, -1)));
  assert.ok(!/\s…$/.test(got));
  const word = cleanAbout("x".repeat(300));
  assert.equal(word.length, ABOUT_MAX);
  assert.equal(cleanAbout("y".repeat(ABOUT_MAX)), "y".repeat(ABOUT_MAX));
});

// ── The prompt asks for it, plainly, from the given text only
ok(() => {
  assert.match(ABOUT_RULE, /at most 110 characters/);
  assert.match(ABOUT_RULE, /only the text given/);
  assert.match(ABOUT_RULE, /null when the text is too thin/);
});

// ── categorize: same single call, `about` added to the prompt, schema and answer
ok(() => {
  const src = fs.readFileSync(new URL("../supabase/functions/categorize/index.ts", import.meta.url), "utf8");
  assert.match(src, /import \{ ABOUT_RULE, cleanAbout \} from "\.\.\/_shared\/about\.mjs";/);
  assert.match(src, /\$\{ABOUT_RULE\}/);
  assert.match(src, /"reason": string, "about": string\|null \}/);
  assert.equal((src.match(/completeJSON\(/g) || []).length, 1, "one model call");
  assert.match(src, /completeJSON\("categorize", SYSTEM, facts, 400, TEMPERATURE\)/, "same budget and temperature");
  assert.match(src, /about: cleanAbout\(parsed\.about\),/);
  assert.match(src, /reason: null, about: null \}\)/, "the empty answer carries about: null");
  // The old checks are untouched.
  assert.match(src, /TOPIC_IDS\.has\(parsed\.topic\)/);
  assert.match(src, /confidence !== "low"/);
  assert.match(src, /reason: typeof parsed\.reason === "string" \? parsed\.reason\.slice\(0, 160\) : null,/);
  // Every worked example shows the field.
  const examples = src.match(/→ \{[^\n]*\}/g);
  assert.equal(examples.length, 6);
  for (const e of examples) assert.match(e, /"about": (null|"[^"]{8,110}")/);
});

console.log(`categorize about: ${checks} groups passed (absent, kept, junk → null, bounded to ${ABOUT_MAX}, prompt rule, wiring and old checks).`);
