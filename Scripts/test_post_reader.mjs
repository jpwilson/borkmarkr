// PostReader (docs/post-reader.js) with a fake fetch and a fake preview:
// oEmbed then preview merged; oEmbed down → preview only; 401/429 thrown on;
// nothing shorter or emptier overwrites what a save holds.
//   node Scripts/test_post_reader.mjs
import assert from "node:assert/strict";
import fs from "node:fs";
import { createRequire } from "node:module";
const require = createRequire(import.meta.url);
const { PostReader: R } = require("../docs/post-reader.js");

const fx = (name) => JSON.parse(fs.readFileSync(new URL(`./fixtures/post_content/${name}`, import.meta.url), "utf8"));
let checks = 0;
const ok = async (fn) => { await fn(); checks++; };
const TW = "https://pbs.twimg.com";
const LONG_URL = "https://x.com/fx_miraships/status/2126693642138554385";
const AVATAR = `${TW}/profile_images/1/fx_miraships_400x400.jpg`;

const calls = [];
const fakeFetch = (answer, status = 200) => async (url, init) => {
  calls.push({ url, init });
  if (answer instanceof Error) throw answer;
  return { ok: status >= 200 && status < 300, status, json: async () => answer };
};
const err = (status) => Object.assign(new Error(`HTTP ${status}`), { status });

// ── oEmbed, then preview, merged
await ok(async () => {
  calls.length = 0;
  const row = { url: LONG_URL, platform: "x", title: "Mira Okafor on X", author: "@fx_miraships", body_text: null, image_url: null };
  const patch = await R.read(row, {
    fetch: fakeFetch(fx("oembed_long.json")), oembedBase: "http://local.test/oembed",
    preview: async () => ({ title: "Mira Okafor (@fx_miraships) on X", author: "X", description: "I gave three AI agents one repo and a written plan", image_url: AVATAR, duration_seconds: null }),
  });
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, `http://local.test/oembed?url=${encodeURIComponent(LONG_URL)}&omit_script=1&dnt=true`);
  assert.equal(calls[0].init.credentials, "omit");
  assert.ok(patch.body_text.startsWith("I gave three AI agents"));
  assert.ok(patch.body_text.endsWith("could read when…"));      // oEmbed's words beat the shorter description
  assert.equal(patch.truncated, true);
  assert.equal(patch.image_url, AVATAR);
  assert.ok(!("author" in patch));                               // one is stored
  assert.ok(!("title" in patch));                                // not empty, not the address's
});

// ── A longer description completes oEmbed's cut words (the newer server's full text)
await ok(async () => {
  const full = "I gave three AI agents one repo and a written plan: a planner, two builders and a reviewer. Nobody on the team wrote code by hand for a week.\n\nWhat surprised me was not the speed. It was how much the plan mattered: the agents were exactly as good as the handover notes they could read when they started each task.";
  const patch = await R.read({ url: LONG_URL, platform: "x" }, {
    fetch: fakeFetch(fx("oembed_long.json")), oembedBase: "http://local.test/oembed",
    preview: async () => ({ description: full, truncated: false, avatar_url: AVATAR, author_handle: "fx_miraships", posted_at: "2026-11-28T15:00:00Z", quoted: null }),
  });
  assert.equal(patch.body_text, full);
  assert.equal(patch.truncated, false);
  assert.equal(patch.avatar_url, AVATAR);
  assert.equal(patch.posted_at, "2026-11-28T15:00:00Z");
  assert.equal(patch.author, "Mira Okafor (@fx_miraships)");
  assert.ok(!("quoted" in patch));
});

// ── oEmbed down (throws, 404, slow) → preview only
await ok(async () => {
  const preview = async () => ({ description: "Words from the page itself, long enough.", image_url: `${TW}/media/a.jpg` });
  for (const f of [fakeFetch(new TypeError("Failed to fetch")), fakeFetch({ error: "Not found" }, 404)]) {
    const patch = await R.read({ url: LONG_URL, platform: "x" }, { fetch: f, oembedBase: "http://local.test/oembed", preview });
    assert.equal(patch.body_text, "Words from the page itself, long enough.");
    assert.equal(patch.image_url, `${TW}/media/a.jpg`);
  }
  const slow = (url, init) => new Promise((_, reject) => init.signal.addEventListener("abort", () => reject(new Error("aborted"))));
  const t0 = Date.now();
  assert.equal(await R.oembed(LONG_URL, { fetch: slow, base: "http://local.test/oembed", timeoutMs: 50 }), null);
  assert.ok(Date.now() - t0 < 1000);
});

// ── Not an X post: no oEmbed call at all
await ok(async () => {
  calls.length = 0;
  const patch = await R.read({ url: "https://notes.example/a", platform: "web", title: "" }, {
    fetch: fakeFetch(fx("oembed_long.json")), fallbackTitle: "Link from notes.example",
    preview: async () => ({ title: "A field guide", description: "Which small open models hold up.", image_url: null }),
  });
  assert.equal(calls.length, 0);
  assert.deepEqual(patch, { body_text: "Which small open models hold up.", title: "A field guide" });
});

// ── 401 and 429 from preview are thrown on, even when oEmbed answered
await ok(async () => {
  for (const s of [401, 429]) {
    await assert.rejects(R.read({ url: LONG_URL, platform: "x" }, {
      fetch: fakeFetch(fx("oembed_long.json")), oembedBase: "http://local.test/oembed", preview: async () => { throw err(s); },
    }), (e) => e.status === s);
  }
  // Another preview failure with oEmbed's words: keep the words.
  const patch = await R.read({ url: LONG_URL, platform: "x" }, {
    fetch: fakeFetch(fx("oembed_long.json")), oembedBase: "http://local.test/oembed", preview: async () => { throw err(500); },
  });
  assert.ok(patch.body_text.startsWith("I gave"));
  // …and with nothing from oEmbed, the failure is the caller's.
  await assert.rejects(R.read({ url: "https://notes.example/a", platform: "web" }, { preview: async () => { throw err(500); } }));
});

// ── Nothing shorter or emptier overwrites
await ok(async () => {
  const stored = { url: LONG_URL, platform: "x", title: "Eval checklist to reuse", title_edited: true, author: "Grace (@fx_grace)",
    body_text: "A whole stored post that is not cut short at all, with every word.", image_url: `${TW}/media/own.jpg`, duration_seconds: 30 };
  const patch = await R.read(stored, {
    fetch: fakeFetch(fx("oembed_short.json")), oembedBase: "http://local.test/oembed",
    preview: async () => ({ title: "Other (@fx_other) on X", author: "Other", description: "", image_url: AVATAR, duration_seconds: 99 }),
  });
  assert.equal(patch, null);
  // A cut stored text is completed by a longer one that starts the same.
  const cut = { url: "https://notes.example/b", platform: "web", body_text: "Which small open models hold up past 100k tokens of context, measured…" };
  const longer = await R.read(cut, { preview: async () => ({ description: "Which small open models hold up past 100k tokens of context, measured on three ordinary tasks." }) });
  assert.equal(longer.body_text, "Which small open models hold up past 100k tokens of context, measured on three ordinary tasks.");
  // A login wall is not words.
  assert.equal(await R.read({ url: "https://notes.example/c", platform: "web" }, { preview: async () => ({ description: "Log in to Instagram to see more" }) }), null);
  // The post's own picture replaces an avatar.
  const up = await R.read({ url: LONG_URL, platform: "x", image_url: AVATAR, body_text: "Words already here." }, { fetch: fakeFetch(null, 404), oembedBase: "http://local.test/oembed", preview: async () => ({ image_url: `${TW}/media/own.jpg` }) });
  assert.equal(up.image_url, `${TW}/media/own.jpg`);
});

// ── skipPreview: oEmbed alone, the preview function never called
await ok(async () => {
  let previews = 0;
  const patch = await R.read({ url: LONG_URL, platform: "x" }, {
    fetch: fakeFetch(fx("oembed_long.json")), oembedBase: "http://local.test/oembed", skipPreview: true,
    preview: async () => { previews++; return { image_url: AVATAR }; },
  });
  assert.equal(previews, 0);
  assert.ok(patch.body_text.startsWith("I gave"));
  assert.ok(!("image_url" in patch));
  assert.equal(await R.read({ url: LONG_URL, platform: "x" }, { fetch: fakeFetch(null, 404), oembedBase: "http://local.test/oembed", skipPreview: true, preview: async () => { previews++; return {}; } }), null);
  assert.equal(previews, 0);
});

// ── TikTok: the host and the page's own name give way; a person's title doesn't
await ok(async () => {
  const pv = { title: "Five tools #ai", author: "@maker", description: "Five tools #ai", image_url: null };
  const url = "https://vt.tiktok.com/ZSabc123/";
  const read = (row) => R.read({ url, platform: "tiktok", ...row }, { fallbackTitle: "@ZSabc123 on TikTok", preview: async () => pv });
  assert.deepEqual(await read({ title: "@ZSabc123 on TikTok", author: "vt.tiktok.com" }), { body_text: "Five tools #ai", author: "@maker", title: "Five tools #ai" });
  assert.equal((await read({ title: "TikTok - Make Your Day" })).title, "Five tools #ai");
  assert.ok(!("title" in await read({ title: "My name for it", author: "@me" })));
  assert.ok(!("author" in await read({ title: "My name for it", author: "@me" })));
});

console.log(`Post reader: ${checks} groups passed (merge, oEmbed down, non-X, 401/429, no shorter overwrite).`);
