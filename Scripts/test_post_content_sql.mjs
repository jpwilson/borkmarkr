// Migration 0021_post_content.sql: a static check against 0016 (same
// signature, security and grants; the coalesce rules) and a run in PGlite
// (0016 then 0021 twice), with the truncation rule written once in JS and
// checked against what PostgreSQL does on the same cases.
//   node Scripts/test_post_content_sql.mjs
import assert from "node:assert/strict";
import fs from "node:fs";
import { PGlite } from "@electric-sql/pglite";

const read = (f) => fs.readFileSync(new URL(`../supabase/migrations/${f}`, import.meta.url), "utf8");
const m16 = read("0016_enrichment_provenance.sql");
const m21 = read("0021_post_content.sql");
const m23 = read("0023_tiktok_author.sql");
let checks = 0;
const ok = (fn) => { fn(); checks++; };

/* The rule, once, mirroring bookmark_text_norm() and bookmark_body_completes()
   in 0021. */
const APOS = "'";
function norm(t) {
  return String(t ?? "")
    .replaceAll("&quot;", '"').replaceAll("&#39;", APOS).replaceAll("&#x27;", APOS).replaceAll("&apos;", APOS)
    .replaceAll("&lt;", "<").replaceAll("&gt;", ">").replaceAll("&nbsp;", " ").replaceAll("&amp;", "&")
    .replace(/[“”„‟″]/g, '"').replace(/[‘’‚‛′]/g, APOS).replace(/ /g, " ")
    .replace(/https?:\/\/\S+/gi, "<link>")
    .replace(/\s+/g, " ").trim();
}
const len = (t) => [...t].length;
function bodyCompletes(stored, next) {
  if (stored == null || next == null) return false;
  const cut = stored.replace(/(\s*(https?:\/\/t\.co\/\S*|(https?:\/\/)?pic\.(twitter|x)\.com\/\S*))+\s*$/i, "").replace(/\s+$/, "");
  const raw = cut.endsWith("…") ? cut.slice(0, -1) : cut.endsWith("...") ? cut.slice(0, -3) : null;
  if (raw === null) return false;
  const stem = norm(raw), whole = norm(next);
  return len(stem) >= 40 && len(whole) > len(norm(cut)) && whole.startsWith(stem);
}
/* What apply_bookmark_preview does with body_text. */
const truncationReplaces = (stored, next) => (!stored ? !!next : bodyCompletes(stored, next || null));

// ── Static: no other migration redefines the function; same header and grants
ok(() => {
  const definers = fs.readdirSync(new URL("../supabase/migrations/", import.meta.url))
    .filter((f) => /create or replace function public\.apply_bookmark_preview/.test(read(f)));
  assert.deepEqual(definers, ["0016_enrichment_provenance.sql", "0021_post_content.sql"]);
  const header = (s) => s.match(/create or replace function public\.apply_bookmark_preview\([^)]*\)\s*returns[^$]*\$\$/)[0].replace(/\s+/g, " ");
  assert.equal(header(m21), header(m16), "same signature, return type, language, security invoker, search_path");
  for (const line of [
    "revoke all on function public.apply_bookmark_preview(text,timestamptz,jsonb) from public;",
    "grant execute on function public.apply_bookmark_preview(text,timestamptz,jsonb) to authenticated;",
  ]) { assert.ok(m16.includes(line)); assert.ok(m21.includes(line)); }
  assert.doesNotMatch(m21, /security definer/i);
});

// ── Static: every 0016 assignment except body_text is kept verbatim; the new ones coalesce
ok(() => {
  const sets = (s) => s.split("\n").map((l) => l.trim()).filter((l) => /^(title|image_url|author|enrichment_\w+|updated_at|enrichment_attempted_at) =/.test(l));
  for (const line of sets(m16)) assert.ok(m21.includes(line), `0021 keeps: ${line}`);
  assert.ok(m21.includes("where owner_id = auth.uid() and id = p_id and updated_at = p_expected and deleted_at is null"), "same compare-and-set");
  assert.match(m21, /posted_at = coalesce\(posted_at,/);
  assert.match(m21, /avatar_url = coalesce\(avatar_url, nullif\(p_preview->>'avatar_url',''\)\)/);
  assert.match(m21, /when nullif\(body_text,''\) is null then nullif\(p_preview->>'body_text',''\)/);
  assert.match(m21, /when public\.bookmark_body_completes\(body_text, nullif\(p_preview->>'body_text',''\)\)/);
  for (const f of ["bookmark_text_norm(text)", "bookmark_body_completes(text,text)"]) {
    assert.ok(m21.includes(`revoke all on function public.${f} from public;`));
    assert.ok(m21.includes(`grant execute on function public.${f} to authenticated;`));
  }
  assert.match(m21, /add column if not exists summary_source text check \(summary_source in \('post','ai'\)\)/);
  for (const c of ["posted_at timestamptz", "avatar_url text", "summary text"]) assert.ok(m21.includes(`add column if not exists ${c}`));
});

// ── The rule in JS
const LEAD = "Three things I learned planting a tiny orchard on a city roof";   // 62 characters
const OEMBED = `${LEAD}:\n\n"Soil depth matters more than pot size, wind is…  https://t.co/demoAbc12 pic.twitter.com/demoXyz34`;
const FULL = `${LEAD}:\n\n"Soil depth matters more than pot size, wind is the real enemy, and dwarf apples don't mind the cold."`;
const CASES = [
  // stored, next, replaces?
  [null, "Fresh text", true],                                              // empty: filled as before
  ["", "Fresh text", true],
  [`${LEAD}…`, `${LEAD} and what the wind did to it`, true],
  [`${LEAD}...`, `${LEAD} and what the wind did to it`, true],
  [`${LEAD}…`, LEAD, false],                                               // not longer
  [`${LEAD}…`, "Something else entirely, and much much longer than the stored text was", false],
  [LEAD, `${LEAD} and what the wind did to it`, false],                    // does not look cut
  [`${LEAD}…`, null, false],
  [`${LEAD}…`, `${LEAD}…`, false],
  [`Short… but ${LEAD}`, `Short… but ${LEAD}, and more`, false],          // ellipsis not at the end
  // iPhone-stored oEmbed text: t.co and pic.twitter.com tokens after the ellipsis
  [OEMBED, FULL, true],
  [OEMBED, FULL.replace(/\n/g, " "), true],                                // whitespace collapsed by the web
  [`${LEAD}:\n\n"Soil depth matters more than pot size, wind is… https://t.co/demoAbc12`, FULL, true],  // one trailing link
  [`${LEAD}… pic.x.com/demoXyz34`, `${LEAD} and more`, true],
  [`${LEAD} https://t.co/demoAbc12 pic.twitter.com/demoXyz34`, FULL, false],  // ends in links, no ellipsis
  [OEMBED, `Another post entirely: ${FULL}`, false],                       // prefix does not match
  [`${LEAD.slice(0, 30)}… https://t.co/demoAbc12`, `${LEAD} and more`, false],  // under the 40-character floor
  [`${LEAD.slice(0, 39)}…`, `${LEAD} and more`, false],                     // 39: still under
  [`${LEAD.slice(0, 40)}…`, `${LEAD} and more`, true],                      // 40: enough
  // Tolerated: the same words rendered differently by oEmbed and the page
  [`${LEAD}: &quot;soil &amp; wind…`, `${LEAD}: "soil & wind are the enemies"`, true],
  [`${LEAD}: “soil’s depth…`, `${LEAD}: "soil's depth matters"`, true],
  [`${LEAD}: see https://t.co/demoMid1 for…`, `${LEAD}: see https://example.com/guide for the guide`, true],
];
ok(() => { for (const [s, n, want] of CASES) assert.equal(truncationReplaces(s, n), want, JSON.stringify([s, n])); });

// ── PostgreSQL: 0016, then 0021 twice
const OWNER = "11111111-1111-4111-8111-111111111111";
const db = new PGlite();
await db.exec(`create role authenticated; create schema auth; create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
create table bookmarks(id text,owner_id uuid,title text,body_text text,image_url text,author text,updated_at timestamptz,deleted_at timestamptz,category_id text,tags text[],note_text text);
alter table bookmarks enable row level security; create policy own on bookmarks for all to authenticated using(owner_id=auth.uid()) with check(owner_id=auth.uid());
grant usage on schema public,auth to authenticated; grant select,update on bookmarks to authenticated;`);
await db.exec(m16);
await db.exec(m23);   // 0021 is optional: 0023 must work on 0016 alone
{
  const { prosrc, prosecdef } = (await db.query("select prosrc, prosecdef from pg_proc where proname='apply_bookmark_preview'")).rows[0];
  assert.equal(prosecdef, false);
  assert.ok(prosrc.includes("tiktok"));
}
await db.exec(m21);
await db.exec(m21);
await db.exec(m23);
await db.exec(m23);
checks++;

const cols = (await db.query("select column_name from information_schema.columns where table_name='bookmarks'")).rows.map((r) => r.column_name);
ok(() => { for (const c of ["posted_at", "avatar_url", "summary", "summary_source"]) assert.ok(cols.includes(c), c); });
await assert.rejects(db.exec(`insert into bookmarks(id,owner_id,summary_source) values('bad','${OWNER}','robot')`));
checks++;

let n = 0;
async function apply(row, preview, { expected = "2026-09-12" } = {}) {
  const id = `r${n++}`;
  await db.exec("reset role");
  await db.query("insert into bookmarks(id,owner_id,title,body_text,image_url,author,updated_at,title_edited,posted_at,avatar_url,category_id,tags,note_text) values($1,$2,$3,$4,$5,$6,'2026-09-12',$7,$8,$9,'health',array['mine'],'private')",
    [id, OWNER, row.title ?? "Mine", row.body_text ?? null, row.image_url ?? null, row.author ?? null, row.title_edited ?? null, row.posted_at ?? null, row.avatar_url ?? null]);
  await db.exec(`set role authenticated; select set_config('request.jwt.claim.sub','${OWNER}',false);`);
  const rows = (await db.query("select * from apply_bookmark_preview($1,$2,$3)", [id, expected, JSON.stringify(preview)])).rows;
  return rows[0] ?? null;
}

// The truncation rule: SQL agrees with JS on every case.
for (const [stored, next, want] of CASES) {
  const got = await apply({ body_text: stored }, { body_text: next, enrichment_version: 3 });
  const expect = want ? next : (stored || null);
  assert.equal(got.body_text, expect, `SQL on ${JSON.stringify([stored, next])}`);
  assert.equal(truncationReplaces(stored, next), want);
}
checks++;

// Old clients' payload (no new keys): exactly the 0016 behaviour.
{
  const old = { title: "Automatic", body_text: "Captured text", image_url: "https://img.example/new.jpg", author: "Someone", enrichment_version: 2 };
  const a = await apply({ title: "Mine", title_edited: true, body_text: "Kept", image_url: "https://img.example/old.jpg", author: "Me" }, old);
  assert.equal(a.title, "Mine"); assert.equal(a.body_text, "Kept"); assert.equal(a.image_url, "https://img.example/new.jpg");
  assert.equal(a.author, "Me"); assert.equal(a.enrichment_version, 2); assert.equal(a.enrichment_attempts, 1);
  assert.equal(a.posted_at, null); assert.equal(a.avatar_url, null);
  assert.equal(a.category_id, "health"); assert.equal(a.note_text, "private"); assert.deepEqual(a.tags, ["mine"]);
  const b = await apply({ title: null, body_text: null }, old);
  assert.equal(b.title, "Automatic"); assert.equal(b.body_text, "Captured text"); assert.equal(b.author, "Someone");
  // Compare-and-set: a stale stamp writes nothing.
  assert.equal(await apply({}, old, { expected: "2026-09-11" }), null);
  checks++;
}

// posted_at and avatar_url: filled when empty, never replaced; junk dates ignored, not an error.
{
  const p = { posted_at: "2026-11-02T09:15:00.000Z", avatar_url: "https://pbs.twimg.com/profile_images/1/a_400x400.jpg", enrichment_version: 3 };
  const a = await apply({}, p);
  assert.equal(new Date(a.posted_at).toISOString(), "2026-11-02T09:15:00.000Z");
  assert.equal(a.avatar_url, p.avatar_url);
  const b = await apply({ posted_at: "2020-01-01T00:00:00Z", avatar_url: "https://old.example/a.jpg" }, p);
  assert.equal(new Date(b.posted_at).toISOString(), "2020-01-01T00:00:00.000Z");
  assert.equal(b.avatar_url, "https://old.example/a.jpg");
  for (const junk of ["2026-02-30T00:00:00Z", "soon", "12:00:00", "", 17]) {
    const c = await apply({}, { posted_at: junk, avatar_url: "", enrichment_version: 3 });
    assert.equal(c.posted_at, null, `junk ${JSON.stringify(junk)}`);
    assert.equal(c.avatar_url, null);
  }
  const d = await apply({}, { posted_at: "2026-11-02T10:15:00+01:00", enrichment_version: 3 });
  assert.equal(new Date(d.posted_at).toISOString(), "2026-11-02T09:15:00.000Z");
  checks++;
}

// 0023: a TikTok host gives way to the creator; a person, or an empty answer, never does.
{
  const author = async (was, next) => (await apply({ author: was }, { author: next, enrichment_version: 2 })).author;
  assert.equal(await author("vt.tiktok.com", "@maker"), "@maker");
  assert.equal(await author("tiktok.com", "@maker"), "@maker");
  assert.equal(await author("vt.tiktok.com", ""), "vt.tiktok.com");
  assert.equal(await author("@someone", "@maker"), "@someone");
  assert.equal(await author("nottiktok.com", "@maker"), "nottiktok.com");
  checks++;
}

// Another user still cannot write.
{
  await db.exec("reset role");
  await db.exec(`insert into bookmarks(id,owner_id,title,updated_at) values('theirs','${OWNER}','x','2026-09-12')`);
  await db.exec("set role authenticated; select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);");
  const rows = (await db.query("select * from apply_bookmark_preview('theirs','2026-09-12',$1)", [JSON.stringify({ title: "Hijack", enrichment_version: 3 })])).rows;
  assert.equal(rows.length, 0);
  checks++;
}
await db.close();
console.log(`Migration 0021: ${checks} checks passed (same signature/grants as 0016, columns idempotent, summary_source check, truncation rule JS = SQL on ${CASES.length} cases, old payloads unchanged, CAS, posted_at/avatar_url fill-only, junk dates ignored, owner isolation).`);
