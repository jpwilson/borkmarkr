#!/usr/bin/env node
/* SaveCard (docs/save-card.js): every bookmark card says what its post is.
   Runs over the preview fixture's own rows (Scripts/preview_web_fixture.mjs,
   read as text, so the server never starts) with a stand-in host.

     node Scripts/test_save_card.mjs */
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const require = createRequire(import.meta.url);
const { PostContent } = require(path.join(ROOT, "docs/post-content.js"));
globalThis.PostContent = PostContent;
const { SaveCard } = require(path.join(ROOT, "docs/save-card.js"));

/* ── The fixture's rows, as the fixture server builds them ── */
const src = fs.readFileSync(path.join(ROOT, "Scripts/preview_web_fixture.mjs"), "utf8");
const from = src.indexOf("const owner="), to = src.indexOf("/* Who the made-up X accounts");
assert.ok(from > 0 && to > from, "fixture: couldn't find the rows (const owner= … /* Who the made-up X accounts)");
const ctx = vm.createContext({});
vm.runInContext(src.slice(from, to) + `
  ;this.rows=[...ROWS.map(([title,platform,kind,url,author,category,sub,tags,image,seconds,filing,body],i)=>({id:"fixture-"+i,url,title,author,body_text:body??null,platform,kind,category_id:category,subcategory:sub,tags,image_url:image,duration_seconds:seconds,note_text:i===0?"note":null,saved_at:new Date(Date.now()-i*6*3600000).toISOString(),enrichment_version:2})),
    ...HONEST.map(([title,platform,kind,url,author,category,sub,tags,image,seconds,filing,body,extra],i)=>({id:"fixture-"+(ROWS.length+i),url,title,author,body_text:body??null,platform,kind,category_id:category,subcategory:sub,tags,image_url:image,duration_seconds:seconds,note_text:null,saved_at:new Date(Date.now()-(i+1)*30*60000).toISOString(),enrichment_version:2,...extra}))];`, ctx);
const rows = ctx.rows;
assert.ok(rows.length >= 68, "fixture: expected the 60 rows and the 8 honest ones");

/* ── A stand-in host: topics with art, a palette, glyphs ── */
const TOPIC_NAMES = { ai: "AI", fitness: "Fitness", marketing: "Marketing", recipes: "Recipes" };
const ART = (t) => t ? `/img/topics/${t.id}.jpg` : "/img/quests/compass.jpg";
SaveCard.use({
  topic: (id) => id ? { id, name: TOPIC_NAMES[id] || id, hue: 3 } : null,
  art: ART,
  palette: () => ({ tint: "#EEE", mid: "#999", deep: "#333" }),
  glyph: (k) => `<svg class="pg" data-g="${k}"></svg>`,
  platformName: (k) => ({ x: "X", instagram: "Instagram", tiktok: "TikTok", youtube: "YouTube", web: "Web" }[k] || "Web"),
  due: (r) => !r.body_text && !r.image_url,
  now: () => Date.UTC(2026, 11, 16),
});
const byId = (id) => rows.find((r) => r.id === id);
const coverOf = (html) => {
  const m = /<div class="cover[^"]*">([\s\S]*?)<\/div>\s*<div class="card-body">/.exec(html);
  assert.ok(m, "a Grid card has a cover then a body");
  return m[1];
};
let checks = 0;
const ok = (cond, msg) => { assert.ok(cond, msg); checks++; };

/* 1. The six X posts filed under AI are six different cards. */
const aiX = rows.filter((r) => r.platform === "x" && r.category_id === "ai");
ok(aiX.length === 6, `six X posts under AI (got ${aiX.length})`);
const covers = aiX.map((r) => coverOf(SaveCard.html(r)));
ok(new Set(covers).size === covers.length, "no two AI X posts render the same cover");
// After the reader has run, the one with nothing read gets its words too, and still differs.
const read65 = { ...byId("fixture-65"), body_text: "Stop asking which automation tool is best. Ask which step of your week you would pay someone to never do again." };
ok(PostContent.face(read65) === "words", "a read bare post becomes a words card");
const coversAfter = aiX.map((r) => coverOf(SaveCard.html(r.id === "fixture-65" ? read65 : r)));
ok(new Set(coversAfter).size === coversAfter.length, "after reading, still six different covers");

/* 2. A words face: the author and the start of the words, and no topic art in its cover. */
for (const id of ["fixture-60", "fixture-62", "fixture-63", "fixture-64"]) {
  const r = byId(id);
  ok(PostContent.face(r) === "words", `${id} is a words card`);
  const html = SaveCard.html(r), cover = coverOf(html);
  const who = PostContent.author(r);
  ok(cover.includes(who.name), `${id}: the cover names ${who.name}`);
  const start = PostContent.words(r).split("\n")[0].slice(0, 30).replace(/&/g, "&amp;").replace(/'/g, "&#39;").replace(/"/g, "&quot;");
  ok(cover.includes(start), `${id}: the cover starts with the post's words`);
  ok(!/\/img\/topics\/|\/img\/quests\//.test(cover), `${id}: no clay art in a words cover`);
  ok(/class="sc-text[^"]*ph-no-capture"/.test(cover), `${id}: the words are kept out of recordings`);
  ok(/class="sc-medal"[^>]*><img src="\/img\/topics\/ai\.jpg"/.test(html), `${id}: the topic's medallion on the filing line`);
}
// The avatar is drawn for the text post whose only picture is one.
ok(/class="sc-av"[^>]*><i>N<\/i><img src="[^"]*profile_images/.test(SaveCard.html(byId("fixture-62"))), "fixture-62: the avatar over its monogram");
ok(/class="sc-av"[^>]*><i>M<\/i><\/span>/.test(SaveCard.html(byId("fixture-60"))), "fixture-60: a monogram without an avatar");
ok(SaveCard.html(byId("fixture-64")).includes(">Eval checklist to reuse<"), "a typed title is the words card's title");
const bodyOf = (html) => /<div class="card-body">([\s\S]*)<\/div>\s*<\/article>/.exec(html)[1];
// A words card with no real title has no title element and no byline in its body.
for (const id of ["fixture-60", "fixture-62", "fixture-63"]) {
  const r = byId(id), body = bodyOf(SaveCard.html(r));
  ok(!/card-title/.test(body), `${id}: a words card without a real title has no title`);
  ok(!body.includes(PostContent.byline(r)) && !/ on X</.test(body), `${id}: no byline in the body`);
  ok(/sc-fit-0/.test(SaveCard.html(r)), `${id}: its cover takes the freed space`);
}
ok(/class="card-title sc-one">Eval checklist to reuse</.test(bodyOf(SaveCard.html(byId("fixture-64")))), "a typed title is one line on a words card");
// The date appears once, on the filing line, short, with the long form in its title.
for (const r of rows) {
  for (const density of ["cards", "list"]) {
    const html = SaveCard.html(r, { density }), dates = html.match(/<span class="date"[^>]*>[^<]*<\/span>/g) || [];
    ok(dates.length === 1, `${r.id} ${density}: one date`);
    ok(/<div class="card-meta">[\s\S]*<span class="date" title="(Posted|Saved) \d{1,2} [A-Z][a-z]{2} \d{4}">\d{1,2} [A-Z][a-z]{2}( \d{4})?<\/span><\/div>/.test(html), `${r.id} ${density}: the date ends the filing line`);
    ok(!/>Saved \d|>Posted \d|Saved \d+ [A-Z][a-z]{2}</.test(html.replace(/title="[^"]*"|aria-label="[^"]*"/g, "")), `${r.id} ${density}: no "Saved"/"Posted" on the face`);
  }
}
ok(/<span class="date" title="Posted 28 Nov 2026">28 Nov<\/span>/.test(SaveCard.html(byId("fixture-60"))), "fixture-60: posted 28 Nov");
ok(/aria-label="[^"]*Posted 28 Nov 2026"/.test(SaveCard.html(byId("fixture-60"))), "the accessible label says when it was posted");
// A byline is never the bold line.
for (const r of rows) {
  for (const density of ["cards", "list", "compact"]) {
    const html = SaveCard.html(r, { density });
    const bold = /class="(?:card-title|tile-t)[^"]*">([^<]*)</.exec(html);
    if (bold && PostContent.face(r) !== "bare") ok(bold[1] !== PostContent.byline(r).replace(/&/g, "&amp;"), `${r.id} ${density}: the bold line is not "${bold[1]}"`);
  }
}
// List: no line repeats another.
for (const r of rows) {
  const html = SaveCard.html(r, { density: "list" });
  const lines = [/class="card-title[^"]*">([^<]*)</, /class="sc-lead[^"]*">([^<]*)</, /class="card-author">[\s\S]*?<\/span><\/span><span>([^<]*)</]
    .map(re => (re.exec(html) || [])[1]).filter(Boolean);
  ok(new Set(lines).size === lines.length, `${r.id}: list lines differ`);
}

// Short posts are set large in the Grid; long ones keep the base size; compact never changes.
{
  const short = byId("fixture-63"), long = byId("fixture-60");
  ok(PostContent.words(short).length <= 90 && /class="sc-text sc-size-l /.test(SaveCard.html(short)), "a short post gets the large type");
  ok(PostContent.words(long).length > 180 && /class="sc-text  ph-no-capture"|class="sc-text ph-no-capture"/.test(SaveCard.html(long)) && !/sc-size-/.test(SaveCard.html(long)), "a long post keeps the base size");
  ok(!/sc-size-/.test(SaveCard.html(short, { density: "compact" })), "compact tiles are unchanged");
  ok((SaveCard.html(short).match(/<p>/g) || []).length === 2, "paragraphs are their own blocks");
}

/* 3. A bare face has the topic's art and says what it is; picture and video keep theirs. */
{
  const r = byId("fixture-65"), html = SaveCard.html(r), cover = coverOf(html);
  ok(PostContent.face(r) === "bare", "fixture-65 is bare");
  ok(cover.includes('src="/img/topics/ai.jpg"'), "a bare cover is the topic's clay art");
  ok(cover.includes(">Post on X<"), "a bare cover says 'Post on X'");
  ok(html.includes(">Not read yet<"), "a bare card still due says 'Not read yet'");
  const web = rows.find((x) => x.platform === "web" && PostContent.face(x) === "bare");
  if (web) ok(coverOf(SaveCard.html(web)).includes(PostContent.host(web)), "a bare web page shows its host");
}
{
  const html = SaveCard.html(byId("fixture-61")), cover = coverOf(html);
  ok(PostContent.face(byId("fixture-61")) === "video", "fixture-61 is a video");
  ok(cover.includes("amplify_video_thumb") && cover.includes('data-fb="remove"'), "a video cover is its poster, with the dead-picture fallback");
  ok(cover.includes("sc-play") && cover.includes(">1:53<"), "a video has its play disc and duration");
  const reel = byId("fixture-67"), rh = SaveCard.html(reel);
  ok(/class="card-title ph-no-capture">3 prompts I use every morning/.test(rh), "a picture card with only a byline for a title shows the post's words in bold");
  ok(/class="sc-lead is-meta">@promptsbypia</.test(rh), "…and who posted it in the grey line");
  const vh = SaveCard.html(byId("fixture-61"));
  ok(/class="card-title ph-no-capture">Watch an agent team ship/.test(vh), "a video whose title would be a byline shows its words in bold");
  ok(/class="sc-lead is-meta">Devon Reyes · @devonbuilds</.test(vh) && !vh.includes("Devon Reyes on X"), "…the author in the grey line, and no byline");
  const yt = rows.find((x) => x.platform === "youtube" && PostContent.face(x) !== "words" && x.title);
  ok(new RegExp(`class="card-title">${yt.title.slice(0, 20).replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}`).test(SaveCard.html(yt).replace(/&#39;/g, "'")), "a real page title stays the bold line");
}
// A dead picture falls back to words, then bare.
{
  const r = byId("fixture-67");
  const dead = SaveCard.html(r, { isBad: (u) => u === r.image_url });
  ok(/data-face="words"/.test(dead), "a dead picture with words falls back to the words face");
  const bare = SaveCard.html({ ...r, body_text: null, title: "Post" }, { isBad: (u) => u === r.image_url });
  ok(/data-face="bare"/.test(bare), "a dead picture without words falls back to bare");
}

/* 4. Every density renders every face without throwing, with the hooks the page needs. */
const faces = new Set();
for (const r of rows) {
  faces.add(PostContent.face(r));
  for (const density of ["cards", "compact", "list"]) {
    const html = SaveCard.html(r, { density, n: 3, also: [] });
    ok(/^<article class="card [^"]*\bsc\b/.test(html), `${r.id} ${density}: a .card article`);
    ok(html.includes(`data-id="${r.id}"`) && html.includes('data-n="3"') && html.includes('role="button" tabindex="0"'), `${r.id} ${density}: id, place and keyboard hooks`);
    if (density === "list") ok(/class="feed-row|\bfeed-row\b/.test(html) && /class="feed-thumb/.test(html), `${r.id}: a list row with its thumb`);
    if (density === "list" && !PostContent.picture(r)) {
      const thumb = /<span class="feed-thumb[\s\S]*?<\/span>/.exec(html)[0];
      ok(!/\/img\/(topics|quests)\//.test(thumb), `${r.id}: a list thumb without a picture is never clay`);
    }
    if (density === "compact") ok(/\btile\b/.test(html), `${r.id}: a compact tile`);
    if (!r.category_id) ok(html.includes('data-triage="one"') && html.includes("Unfiled · File it"), `${r.id} ${density}: unfiled keeps 'File it'`);
  }
  ok(/class="recent-card|\brecent-card\b/.test(SaveCard.html(r, { strip: true, meta: "opened 2×" })), `${r.id}: a strip card`);
  const tri = SaveCard.html(r, { triage: true });
  ok(/^<article class="tri-card /.test(tri) && !/^<article class="card/.test(tri) && tri.includes("tri-cover"), `${r.id}: a triage card`);
}
ok(["picture", "video", "words", "bare"].every((f) => faces.has(f)), "the fixture has all four faces");
// Cross-posts: their badges stack, and the folded ids are kept.
{
  const a = rows[0], b = rows[1];
  const html = SaveCard.html(a, { also: [b] });
  ok(html.includes(`data-also="${b.id}"`) && (html.match(/class="pbadge"/g) || []).length === 2, "a folded card keeps data-also and both badges");
}
// Same height: the Grid lead line is always there.
for (const r of rows) if (PostContent.face(r) !== "words") ok(/class="sc-lead/.test(SaveCard.html(r)), `${r.id}: the Grid card has its grey line`);
ok(SaveCard.estHeight(240, "cards") === 240 * 0.75 + 108 && SaveCard.estHeight(150, "compact") === 150, "estHeight");

console.log(`test_save_card: ${checks} checks passed`);
