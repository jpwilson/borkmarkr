// The X post reader `preview` uses (supabase/functions/_shared/x-post.mjs),
// over synthetic fixtures shaped like what X served on 16 Dec 2026.
//   node Scripts/test_x_post.mjs
import assert from "node:assert/strict";
import fs from "node:fs";
import * as X from "../supabase/functions/_shared/x-post.mjs";

const fx = (name) => fs.readFileSync(new URL(`./fixtures/x_post/${name}`, import.meta.url), "utf8");
let checks = 0;
const ok = (fn) => { fn(); checks++; };

const LONG = "https://x.com/mquint_demo/status/1990000000000000123";
const pageLong = X.parsePage(fx("page_long.html"), LONG);
const pageNoH1 = X.parsePage(fx("page_no_h1.html"), LONG);
const pageText = X.parsePage(fx("page_text_only.html"), "https://x.com/odo_demo/status/1734");
const syndVideo = X.parseSyndication(fx("synd_video_article.json"));
const syndText = X.parseSyndication(fx("synd_text_only.json"));
const syndPhoto = X.parseSyndication(fx("synd_photo_quote.json"));

// ── Which links are X posts
ok(() => {
  assert.equal(X.statusId(LONG), "1990000000000000123");
  assert.equal(X.statusId("https://twitter.com/a/status/20?s=46"), "20");
  assert.equal(X.statusId("https://mobile.twitter.com/a/status/20/photo/1"), "20");
  assert.equal(X.statusId("https://www.x.com/i/web/status/1990000000000000123"), "1990000000000000123");
  assert.equal(X.statusId(new URL("https://x.com/a/statuses/42")), "42");
  assert.equal(X.statusId("https://x.com/mquint_demo"), null);
  assert.equal(X.statusId("https://notx.com/a/status/1"), null);
  assert.equal(X.statusId("https://x.com.evil.example/a/status/1"), null);
  assert.equal(X.statusId("not a url"), null);
});

// ── Token and URL (the formula matched the live endpoint on 16 Dec 2026; this pins it)
ok(() => {
  assert.equal(X.syndicationToken("1990000000000000123"), "4tnrp481eua");
  assert.match(X.syndicationToken("20"), /^[0-9a-z]+$/);
  assert.equal(X.syndicationURL("20"), `https://cdn.syndication.twimg.com/tweet-result?id=20&lang=en&token=${X.syndicationToken("20")}`);
});

// ── Snowflake dates; pre-2010 IDs carry none
ok(() => {
  assert.equal(X.postedFromId("1990000000000000123"), "2025-11-16T10:12:27.069Z");
  assert.equal(X.postedFromId("20"), null);
  assert.equal(X.postedFromId("abc"), null);
});

// ── Page with the sr-only h1: the full text, entities decoded, newlines kept
ok(() => {
  assert.equal(pageLong.title, "Marla Quint (@mquint_demo) on X");
  assert.equal(pageLong.name, "Marla Quint");
  assert.equal(pageLong.handle, "mquint_demo");
  assert.equal(pageLong.posted_at, "2026-11-02T09:15:00.000Z");
  assert.ok(pageLong.text.startsWith("Three things I learned planting a tiny orchard on a city roof:\n\n\"Soil depth"));
  assert.ok(pageLong.text.includes("don't mind the cold"));
  assert.ok(pageLong.text.includes("circle & choke"));
  assert.ok(pageLong.text.endsWith("Read the full write-up below ↓"));
  assert.ok(pageLong.text.length > 400);
  assert.ok(X.endsTruncated(pageLong.description), "og:description is the cut version");
  assert.equal(pageLong.image, "https://pbs.twimg.com/amplify_video_thumb/1990000000000000001/img/demoPoster01?format=webp&name=large");
  // The cut og:description is a prefix of the full text: migration 0021's rule.
  assert.ok(pageLong.text.replace(/\s+/g, " ").startsWith(pageLong.description.replace(/…$/, "").replace(/\s+/g, " ")));
});

// ── Page without the h1
ok(() => {
  assert.equal(pageNoH1.text, null);
  assert.equal(pageNoH1.name, "Marla Quint");
  assert.ok(pageNoH1.description.endsWith("don't mi…"));
  assert.equal(pageNoH1.image, "https://pbs.twimg.com/media/DemoPhoto01.jpg?name=large");
});

// ── Syndication: video, duration, avatar, quoted article, note_tweet = long
ok(() => {
  assert.equal(syndVideo.name, "Marla Quint");
  assert.equal(syndVideo.handle, "mquint_demo");
  assert.equal(syndVideo.text, "Three things I learned planting a tiny orchard on a city roof:\n\n\"Soil depth matters more than");
  assert.equal(syndVideo.long, true);
  assert.equal(syndVideo.posted_at, "2026-11-02T09:15:00.000Z");
  assert.deepEqual(syndVideo.media, { url: "https://pbs.twimg.com/amplify_video_thumb/1990000000000000001/img/demoPoster01.jpg", type: "video", duration: 96 });
  assert.deepEqual(syndVideo.quoted, { title: "Rooftop Orchards: A Field Guide for Small Spaces", author: "Pell Garden Notes (@pell_demo)" });
});

// ── Syndication: photos and a quoted plain post (its words are the title)
ok(() => {
  assert.equal(syndPhoto.media.url, "https://pbs.twimg.com/media/DemoPhoto02.jpg");
  assert.equal(syndPhoto.media.duration, null);
  assert.equal(syndPhoto.text, "Year three harvest. Not bad for a roof.");
  assert.deepEqual(syndPhoto.quoted, { title: "Dwarf apples on a roof & they survived?!", author: "Tam Rees (@tamrees_demo)" });
  assert.equal(syndPhoto.long, false);
});

// ── No data: {}, an HTML 404, junk, wrong types
ok(() => {
  assert.equal(X.parseSyndication(fx("synd_empty.json")), null);
  assert.equal(X.parseSyndication(fx("synd_malformed.txt")), null);
  assert.equal(X.parseSyndication("{\"text\":"), null);
  assert.equal(X.parseSyndication("[1,2]"), null);
  assert.equal(X.parseSyndication("null"), null);
  assert.equal(X.parseSyndication(JSON.stringify({ __typename: "TweetTombstone", text: "gone" })), null);
  assert.equal(X.parseSyndication(JSON.stringify({ user: { screen_name: "bad handle!" , profile_image_url_https: "javascript:alert(1)" } })), null);
  const p = X.parsePage("", LONG);
  assert.equal(p.text, null); assert.equal(p.title, null);
  assert.equal(X.buildXPreview({}), null);
  assert.equal(X.buildXPreview({ page: X.parsePage("<html></html>", LONG), synd: null }), null);
});

// ── The response: long post with video and a quoted article
const OLD_KEYS = ["title", "author", "description", "image_url", "duration_seconds"];
const NEW_KEYS = ["avatar_url", "author_handle", "posted_at", "quoted", "truncated"];
ok(() => {
  const r = X.buildXPreview({ id: "1990000000000000123", page: pageLong, synd: syndVideo });
  assert.deepEqual(Object.keys(r), [...OLD_KEYS, ...NEW_KEYS]);
  assert.equal(r.title, "Marla Quint (@mquint_demo) on X", "title keeps its old meaning (og:title)");
  assert.equal(r.author, "Marla Quint (@mquint_demo)");
  assert.equal(r.description, pageLong.text, "words: page h1 first");
  assert.equal(r.truncated, false);
  assert.equal(r.image_url, "https://pbs.twimg.com/amplify_video_thumb/1990000000000000001/img/demoPoster01.jpg");
  assert.equal(r.duration_seconds, 96);
  assert.equal(r.avatar_url, "https://pbs.twimg.com/profile_images/1990000000000000099/demoAvatar_400x400.jpg");
  assert.equal(r.author_handle, "mquint_demo");
  assert.equal(r.posted_at, "2026-11-02T09:15:00.000Z");
  assert.deepEqual(r.quoted, { title: "Rooftop Orchards: A Field Guide for Small Spaces", author: "Pell Garden Notes (@pell_demo)" });
});

// ── Fallbacks: no h1 → syndication text (marked truncated) → og:description
ok(() => {
  const r = X.buildXPreview({ id: "1990000000000000123", page: pageNoH1, synd: syndVideo });
  assert.equal(r.description, syndVideo.text);
  assert.equal(r.truncated, true);
  const r2 = X.buildXPreview({ id: "1990000000000000123", page: pageNoH1, synd: null });
  assert.equal(r2.description, pageNoH1.description);
  assert.equal(r2.truncated, true);
  assert.equal(r2.image_url, "https://pbs.twimg.com/media/DemoPhoto01.jpg?name=large", "page photo when syndication says nothing");
  assert.equal(r2.avatar_url, null);
  assert.equal(r2.duration_seconds, null);
  assert.equal(r2.quoted, null);
  const r3 = X.buildXPreview({ id: "1990000000000000123", page: null, synd: syndPhoto });
  assert.equal(r3.title, "Marla Quint (@mquint_demo) on X", "same shape as og:title when only syndication answered");
  assert.equal(r3.description, "Year three harvest. Not bad for a roof.");
  assert.equal(r3.truncated, false);
  assert.equal(r3.image_url, "https://pbs.twimg.com/media/DemoPhoto02.jpg");
  assert.equal(r3.posted_at, "2026-11-05T07:30:00.000Z");
  // Neither gave a date: the snowflake ID does.
  const r4 = X.buildXPreview({ id: "1990000000000000123", page: null, synd: { ...syndPhoto, posted_at: null } });
  assert.equal(r4.posted_at, "2025-11-16T10:12:27.069Z");
});

// ── Text-only post: the avatar stays in image_url (old clients), and is avatar_url
ok(() => {
  const r = X.buildXPreview({ id: "1734", page: pageText, synd: syndText });
  assert.equal(r.description, "rain on the tin roof again");
  assert.equal(r.truncated, false);
  assert.equal(r.image_url, "https://pbs.twimg.com/profile_images/1990000000000000077/demoOdo_400x400.jpg");
  assert.equal(r.avatar_url, "https://pbs.twimg.com/profile_images/1990000000000000077/demoOdo_400x400.jpg");
  assert.ok(X.isAvatarURL(r.image_url));
  assert.equal(r.duration_seconds, null);
  assert.equal(r.posted_at, "2009-05-04T12:00:00.000Z");
  assert.equal(r.quoted, null);
  // Syndication down: still the avatar, from the page.
  const r2 = X.buildXPreview({ id: "1734", page: pageText, synd: null });
  assert.equal(r2.avatar_url, r2.image_url);
  assert.equal(r2.author, "Odo Brack (@odo_demo)");
});

// ── The function wires it in without changing other links' answers
ok(() => {
  const src = fs.readFileSync(new URL("../supabase/functions/preview/index.ts", import.meta.url), "utf8");
  assert.match(src, /from "\.\.\/_shared\/x-post\.mjs"/);
  assert.match(src, /fetchCapped\(new URL\(syndicationURL\(xId\)\)\)/, "syndication goes through the guarded, capped fetch");
  assert.match(src, /if \(built\) return json\(built\);\s*got = page;/, "no X data → the old Open Graph path");
  assert.match(src, /const empty = \{ title: null, author: null, description: null, image_url: null, duration_seconds: null \};/);
  const mod = fs.readFileSync(new URL("../supabase/functions/_shared/x-post.mjs", import.meta.url), "utf8");
  assert.doesNotMatch(mod, /\bfetch\(|Deno\./, "the parser makes no network calls");
});

console.log(`X post reader: ${checks} groups passed (links, token, dates, page with/without h1, syndication video/photo/quote/empty/malformed, response shape and fallbacks, text-only avatar, wiring).`);
