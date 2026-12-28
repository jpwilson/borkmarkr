// The TikTok reader `preview` uses (supabase/functions/_shared/tiktok-post.mjs),
// over a synthetic page shaped like what TikTok served on 28 Dec 2026.
//   node Scripts/test_tiktok_post.mjs
import assert from "node:assert/strict";
import * as T from "../supabase/functions/_shared/tiktok-post.mjs";

const page = (item) => `<title>TikTok - Make Your Day</title><script id="__UNIVERSAL_DATA_FOR_REHYDRATION__" type="application/json">${
  JSON.stringify({ __DEFAULT_SCOPE__: { "webapp.video-detail": { itemInfo: { itemStruct: item } } } })}</script>`;
const item = { id: "77", desc: " Five tools #ai ", createTime: "1792542087", author: { uniqueId: "maker" },
  video: { duration: 62, cover: "https://p16.example/c.jpg" } };
const at = (path, html = page(item)) => T.buildTikTokPreview({ html, finalURL: new URL("https://www.tiktok.com" + path) });

assert.ok(T.isTikTok("https://vt.tiktok.com/ZS1/") && T.isTikTok("https://tiktok.com/@a"));
assert.ok(!T.isTikTok("https://tiktok.com.evil.example/@a") && !T.isTikTok("https://nottiktok.com/") && !T.isTikTok("no"));
assert.deepEqual(at("/@maker/video/77?_r=1"), { title: "Five tools #ai", author: "@maker", description: "Five tools #ai",
  image_url: "https://p16.example/c.jpg", duration_seconds: 62, posted_at: "2026-10-21T00:21:27.000Z" });
// Another post's data, a cut page or no data: the address still names the creator.
const bare = { title: "@else on TikTok", author: "@else", description: null, image_url: null, duration_seconds: null };
assert.deepEqual(at("/@else/video/78"), bare);
assert.deepEqual(at("/@else/video/78", page(item).slice(0, 200)), bare);
assert.deepEqual(at("/@else/video/78", ""), bare);
// Photos have no cover; a shop or the home page has no name to give.
assert.equal(at("/@maker/photo/77", page({ ...item, video: {}, imagePost: { images: [{ imageURL: { urlList: ["https://p16.example/1.jpg"] } }] } })).image_url, "https://p16.example/1.jpg");
assert.equal(at("/").title, null);
assert.equal(at("/@maker/video/77", page({ ...item, video: { cover: "javascript:alert(1)" } })).image_url, null);
console.log("TikTok post: all checks passed.");
