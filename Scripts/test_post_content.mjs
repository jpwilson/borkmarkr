// PostContent (docs/post-content.js): faces, words, leads, authors, dates,
// titles and X's oEmbed read as text. Synthetic rows only.
//   node Scripts/test_post_content.mjs
import assert from "node:assert/strict";
import fs from "node:fs";
import vm from "node:vm";
import { createRequire } from "node:module";
const require = createRequire(import.meta.url);
const { PostContent: P } = require("../docs/post-content.js");

// The same file as a classic browser script defines the same global.
const ctx = vm.createContext({});
vm.runInContext(fs.readFileSync("docs/post-content.js", "utf8") + ";globalThis.PC=PostContent", ctx);
assert.equal(typeof ctx.PC.face, "function");

const fx = (name) => JSON.parse(fs.readFileSync(new URL(`./fixtures/post_content/${name}`, import.meta.url), "utf8"));
let checks = 0;
const ok = (fn) => { fn(); checks++; };
const TW = "//pbs.twimg.com";
const NOW = Date.UTC(2026, 11, 16, 12);

// ── Faces
ok(() => {
  const poster = { platform: "x", kind: "thread", url: "https://x.com/fx_a/status/2127329955804094481", image_url: `https:${TW}/amplify_video_thumb/1/img/a.jpg`, body_text: "Watch it." };
  assert.equal(P.face(poster), "video");
  assert.equal(P.face({ platform: "x", image_url: `https:${TW}/ext_tw_video_thumb/1/pu/img/b.jpg` }), "video");
  assert.equal(P.face({ platform: "x", image_url: `https:${TW}/media/Fx1.jpg` }), "picture");
  assert.equal(P.face({ platform: "web", kind: "article", image_url: "https://example.test/hero.jpg" }), "picture");
  assert.equal(P.face({ platform: "youtube", kind: "video", image_url: "https://example.test/t.jpg" }), "video");
  assert.equal(P.face({ platform: "web", kind: "article", image_url: "https://example.test/t.jpg", duration_seconds: 90 }), "video");
  const avatarOnly = { platform: "x", image_url: `https:${TW}/profile_images/1/fx_400x400.jpg`, body_text: "The best prompt I wrote this year was a checklist." };
  assert.equal(P.face(avatarOnly), "words");
  assert.equal(P.face({ ...avatarOnly, body_text: "Too short" }), "bare");
  assert.equal(P.face({ platform: "x", url: "https://x.com/fx_a/status/2131293233345486865", title: "Sam Field on X" }), "bare");
  assert.equal(P.face({ platform: "web", title: "", body_text: "" }), "bare");
  assert.equal(P.face({ platform: "instagram", kind: "reel", image_url: null, body_text: "3 prompts I use every morning: plan my day #ai" }), "words");
  // A picture the page saw fail is not a picture.
  assert.equal(P.face({ platform: "instagram", kind: "post", image_url: "https://cdn.example.test/dead.jpg", body_text: "A caption long enough to read." }, { isBad: () => true }), "words");
  // X/Threads: only X's media is the post's own picture.
  assert.equal(P.face({ platform: "threads", image_url: "https://cdn.example.test/p.jpg" }), "bare");
  // A title-only X post with line breaks has words.
  assert.equal(P.face({ platform: "x", title: 'Theo Lind on X: "Prompt caching cut our bill by 70%.\n\nHere is the one change that did it."' }), "words");
});

// ── Words
ok(() => {
  assert.equal(P.words({ body_text: "Line one &amp; more.\n\n\n\nLine   two https://t.co/abc pic.twitter.com/xyz" }), "Line one & more.\n\nLine two");
  assert.equal(P.words({ body_text: "Ends with a cut… https://t.co/fx1" }), "Ends with a cut…");
  assert.equal(P.words({ title: 'Theo Lind on X: "First line.\n\nSecond line."' }), "First line.\n\nSecond line.");
  assert.equal(P.words({ title: "Theo Lind (@fx_theo) on X: plain words here" }), "plain words here");
  assert.equal(P.words({ title: 'Pia on Instagram: "3 prompts I use"' }), "3 prompts I use");
  assert.equal(P.words({ title: "Mira Okafor on X" }), "");
  assert.equal(P.words({ body_text: "Log in to Instagram to see more" }), "");
  assert.equal(P.words({}), "");
  // A headline that merely ends "on Instagram" is not a social title.
  assert.equal(P.words({ title: "Why I stopped posting: a year off on Instagram" }), "");
});

// ── Lead
ok(() => {
  assert.equal(P.lead("Short one. Second sentence here. Third is left out."), "Short one. Second sentence here.");
  const long = "This is a very long first sentence that keeps going and going well past the limit of what a card can show in two lines of text without wrapping again and again.";
  const l = P.lead(long);
  assert.ok(l.length <= 140, l.length);
  assert.ok(l.endsWith("…"));
  assert.ok(!/\s…$/.test(l));
  assert.equal(P.lead("Read this https://t.co/abc now.   #ai #productivity"), "Read this now.");
  assert.equal(P.lead("Line one\n\nline two"), "Line one line two");
  assert.equal(P.lead(""), "");
  assert.equal(P.lead("#only #tags"), "");
});

// ── leadFor never repeats the title
ok(() => {
  const row = { platform: "x", title: 'Theo Lind on X: "Prompt caching cut our bill by 70%."', body_text: "Prompt caching cut our bill by 70%. Here is the change." };
  assert.equal(P.leadFor(row, "Prompt caching cut our bill by 70%."), "");
  assert.equal(P.leadFor({ platform: "web", title: "Small models, big context", body_text: "Which small models hold up past 100k tokens." }), "Which small models hold up past 100k tokens.");
  assert.equal(P.leadFor({ platform: "x", title: "Mira on X", body_text: "Agents need smaller jobs." }), "Agents need smaller jobs.");
});

// ── Author
ok(() => {
  assert.deepEqual(P.author({ author: "Mira Okafor (@fx_mira)" }), { name: "Mira Okafor", handle: "fx_mira", avatar: "" });
  assert.deepEqual(P.author({ author: "@fx_mira" }), { name: "", handle: "fx_mira", avatar: "" });
  assert.deepEqual(P.author({ author: "Analog Hours" }), { name: "Analog Hours", handle: "", avatar: "" });
  assert.deepEqual(P.author({ author: "X", title: "Mira Okafor on X", platform: "x", url: "https://x.com/fx_mira/status/2126693642138554385" }), { name: "Mira Okafor", handle: "fx_mira", avatar: "" });
  assert.deepEqual(P.author({ title: "Theo Lind (@fx_theo) on X: words" }), { name: "Theo Lind", handle: "fx_theo", avatar: "" });
  assert.deepEqual(P.author({ platform: "tiktok", url: "https://www.tiktok.com/@fx_walks/video/7312345678001" }), { name: "", handle: "fx_walks", avatar: "" });
  assert.deepEqual(P.author({ platform: "instagram", url: "https://www.instagram.com/fx_pia/reel/C9fx/" }), { name: "", handle: "fx_pia", avatar: "" });
  assert.equal(P.author({ platform: "instagram", url: "https://www.instagram.com/reel/C9fx/" }).handle, "");
  const av = `https:${TW}/profile_images/1/fx_400x400.jpg`;
  assert.equal(P.author({ image_url: av }).avatar, av);
  assert.equal(P.author({ image_url: `https:${TW}/media/a.jpg` }).avatar, "");
  assert.equal(P.author({ avatar_url: "https://example.test/a.jpg" }).avatar, "https://example.test/a.jpg");
  assert.deepEqual(P.author({}), { name: "", handle: "", avatar: "" });
});

// ── Posted at
ok(() => {
  // An X ID built for a known moment decodes to that moment.
  const at = Date.UTC(2026, 10, 28, 15, 30, 0, 123);
  const id = ((BigInt(at) - 1288834974657n) << 22n) + 12345n;
  assert.equal(P.postedAt({ url: `https://x.com/fx_a/status/${id}` }, NOW).getTime(), at);
  assert.equal(P.postedAt({ url: `https://twitter.com/fx_a/status/${id}?s=20` }, NOW).getTime(), at);
  const tt = Date.UTC(2026, 5, 1, 8) / 1000;
  const tid = (BigInt(tt) << 32n) + 777n;
  assert.equal(P.postedAt({ url: `https://www.tiktok.com/@fx/video/${tid}` }, NOW).getTime(), tt * 1000);
  assert.equal(P.postedAt({ url: "https://www.tiktok.com/@fx/video/7312345678001" }, NOW), null); // decodes to 1970
  assert.equal(P.postedAt({ url: "https://x.com/fx/status/20" }, NOW), null);                     // a pre-2010 counter
  const future = ((BigInt(NOW + 30 * 86_400_000) - 1288834974657n) << 22n);
  assert.equal(P.postedAt({ url: `https://x.com/fx/status/${future}` }, NOW), null);
  assert.equal(P.postedAt({ url: "https://example.test/status/2126693642138554385" }, NOW), null);
  assert.equal(P.postedAt({ url: "not a url" }, NOW), null);
  assert.equal(P.postedAt({ posted_at: "2026-12-01T10:00:00Z", url: `https://x.com/fx_a/status/${id}` }, NOW).toISOString(), "2026-12-01T10:00:00.000Z");
  assert.equal(P.postedAt({ posted_at: "soon", url: `https://x.com/fx_a/status/${id}` }, NOW).getTime(), at);
});

// ── Truncation
ok(() => {
  assert.equal(P.isTruncated("could read when… https://t.co/fxA1b2"), true);
  assert.equal(P.isTruncated("and then..."), true);
  assert.equal(P.isTruncated("A full stop."), false);
  assert.equal(P.isTruncated(""), false);
  const cut = "I gave three AI agents one repo and a written plan: a planner, two… https://t.co/x";
  assert.equal(P.completes(cut, "I gave three AI agents one repo and a written plan: a planner, two builders and a reviewer."), true);
  assert.equal(P.completes(cut, "Something else entirely, and longer than the stored text by a lot."), false);
  assert.equal(P.completes("Short…", "Short and complete."), false); // under 40 characters is never a stem
  // The same cut text with a link after it is not longer.
  assert.equal(P.completes("I gave three AI agents one repo and a written plan: a planner, two…", "I gave three AI agents one repo and a written plan: a planner, two… https://t.co/fx1"), false);
  assert.equal(P.completes("A whole post with no ellipsis at the end of it at all.", "A whole post with no ellipsis at the end of it at all. More."), false);
});

// ── Titles
ok(() => {
  assert.equal(P.titleFor({ platform: "x", title: "Eval checklist to reuse", title_edited: true, body_text: "Before you ship a prompt change." }), "Eval checklist to reuse");
  assert.equal(P.titleFor({ platform: "x", title: "Mira Okafor on X", body_text: "Words of the post." }), "Mira Okafor on X");
  assert.equal(P.titleFor({ platform: "x", title: "Mira Okafor (@fx_mira) on X", body_text: "Words." }), "Mira Okafor on X");
  assert.equal(P.titleFor({ platform: "x", title: 'Theo Lind on X: "Prompt caching cut our bill."' }), "Theo Lind on X");
  assert.equal(P.titleFor({ platform: "x", title: "Prompt caching cut our bill by 70%", body_text: "Prompt caching cut our bill by 70%. Here is how.", url: "https://x.com/fx_theo/status/2129176569443270673" }), "@fx_theo on X");
  assert.equal(P.titleFor({ platform: "x", title: "@fx_theo on X", url: "https://x.com/fx_theo/status/2129176569443270673" }), "@fx_theo on X");
  assert.equal(P.titleFor({ platform: "x", title: "", url: "https://x.com/i/status/2129176569443270673" }), "Post on X");
  assert.equal(P.titleFor({ platform: "web", title: "Small models, big context: a field guide", body_text: "Which small open models hold up." }), "Small models, big context: a field guide");
  assert.equal(P.titleFor({ platform: "web", title: "", url: "https://notes.example/a" }), "notes.example");
  assert.equal(P.host({ url: "https://www.notes.example/x" }), "notes.example");
  assert.equal(P.host({ url: "nope" }), "");
});

// ── X's oEmbed, as text
ok(() => {
  const long = P.parseXOEmbed(fx("oembed_long.json"));
  assert.equal(long.name, "Mira Okafor");
  assert.equal(long.handle, "fx_miraships");
  assert.equal(long.truncated, true);
  assert.equal(long.hasMedia, false);
  assert.ok(long.words.startsWith("I gave three AI agents one repo"));
  assert.ok(long.words.includes("for a week.\n\nWhat surprised me"));
  assert.ok(long.words.endsWith("could read when…"), long.words);

  const media = P.parseXOEmbed(fx("oembed_media.json"));
  assert.equal(media.hasMedia, true);
  assert.equal(media.truncated, false);
  assert.equal(media.words, "Watch an agent team ship a feature end to end: planner, two builders, one reviewer. 1:53, no cuts.");

  const short = P.parseXOEmbed(fx("oembed_short.json"));
  assert.deepEqual(short, { words: "Prompt caching cut our bill by 70%.\n\nHere is the one change that did it & why it's \"boring\".", name: "Theo Lindqvist", handle: "fx_theolind", truncated: false, hasMedia: false });

  const hostile = P.parseXOEmbed(fx("oembed_hostile.json"));
  assert.equal(hostile.words, "Short words here.");
  assert.equal(hostile.name, "Sam Field");
  assert.equal(hostile.handle, "fx_samfield");

  assert.equal(P.parseXOEmbed(null), null);
  assert.equal(P.parseXOEmbed({}), null);
  assert.equal(P.parseXOEmbed({ html: 42 }), null);
  assert.equal(P.parseXOEmbed({ html: "<div></div>" }), null);
  // The browser copy reads the same answers the same way.
  for (const f of ["oembed_long.json", "oembed_media.json", "oembed_short.json", "oembed_hostile.json"])
    assert.equal(JSON.stringify(ctx.PC.parseXOEmbed(fx(f))), JSON.stringify(P.parseXOEmbed(fx(f))));
});

console.log(`Post content: ${checks} groups passed (faces, words, lead, author, dates, truncation, titles, oEmbed).`);
