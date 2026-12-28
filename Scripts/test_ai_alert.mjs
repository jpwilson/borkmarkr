// The owner is told when the AI goes down: node Scripts/test_ai_alert.mjs
import assert from "node:assert/strict";
import fs from "node:fs";
import { aiDownMail, alertAIDown, causeOf } from "../supabase/functions/_shared/ai-alert.mjs";

// Lasting problems have a cause; passing ones don't.
assert.deepEqual([401, 402, 403, 404, 400].map(causeOf), ["key", "credit", "key", "model", "bad-request"]);
for (const s of [429, 500, 502, 503]) assert.equal(causeOf(s), null);

// The alert goes to notify with its token.
const env = (n) => ({ SUPABASE_URL: "https://example.test", NOTIFY_TOKEN: "t" })[n];
const calls = [];
globalThis.fetch = async (url, init) => { calls.push({ url, init }); return new Response("{}"); };
assert.equal(await alertAIDown({ feature: "categorize", cause: causeOf(401), status: 401 }, env), true);
assert.equal(calls[0].url, "https://example.test/functions/v1/notify");
assert.equal(calls[0].init.headers["x-notify-token"], "t");
assert.deepEqual(JSON.parse(calls[0].init.body), { kind: "ai_down", feature: "categorize", cause: "key", status: 401 });

// A passing failure sends nothing, and a broken alert never throws.
assert.equal(alertAIDown({ feature: "categorize", cause: causeOf(503), status: 503 }, env), null);
assert.equal(calls.length, 1);
const quiet = console.error; console.error = () => {};
globalThis.fetch = async () => { throw new Error("down"); };
assert.equal(await alertAIDown({ feature: "insights", cause: "credit" }, env), false);
assert.equal(await alertAIDown({ feature: "insights", cause: "credit" }, () => undefined), false);
console.error = quiet;

// Every cause has an email that says what to do; anything else is refused.
for (const cause of ["key", "credit", "model", "bad-request", "cut-off"]) assert.match(aiDownMail({ cause, feature: "categorize" }).text, /Fix: /);
assert.equal(aiDownMail({ cause: "constructor" }), null);
assert.match(aiDownMail({ cause: "key", feature: "<b>x</b>" }).text, /noticed in: unknown/);

// Both callers use it, and the thinking model gets room to answer.
const read = (f) => fs.readFileSync(new URL(`../supabase/functions/${f}`, import.meta.url), "utf8");
for (const f of ["_shared/openrouter.ts", "_shared/clay.ts"]) assert.match(read(f), /alertAIDown\(\{ feature(: FEATURE)?, cause: causeOf\(response\.status\)/);
assert.match(read("_shared/openrouter.ts"), /answerTokens \+ THINKING_ROOM/);
assert.match(read("notify/index.ts"), /ai-down\/\$\{mail\.cause\}\/\$\{day\}/);
assert.match(read("_shared/openrouter.ts"), /trace_name: feature/);
console.log("ai alert: all passed");
