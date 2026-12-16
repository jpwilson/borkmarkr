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
let checks = 0;
const ok = (fn) => { fn(); checks++; };

/* The rule, once: may `next` replace the stored `stored` body text? */
function truncationReplaces(stored, next) {
  if (!stored) return !!next;                       // empty: plain fill, as before
  if (typeof next !== "string") return false;
  const stem = stored.endsWith("…") ? stored.slice(0, -1) : stored.endsWith("...") ? stored.slice(0, -3) : null;
  return stem !== null && [...next].length > [...stored].length && next.startsWith(stem);
}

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
  assert.match(m21, /right\(body_text,1\) = '…' or right\(body_text,3\) = '\.\.\.'/);
  assert.match(m21, /add column if not exists summary_source text check \(summary_source in \('post','ai'\)\)/);
  for (const c of ["posted_at timestamptz", "avatar_url text", "summary text"]) assert.ok(m21.includes(`add column if not exists ${c}`));
});

// ── The rule in JS
const CASES = [
  // stored, next, replaces?
  [null, "Fresh text", true],
  ["", "Fresh text", true],
  ["Three things I learned…", "Three things I learned planting a roof orchard", true],
  ["Three things I learned...", "Three things I learned planting a roof orchard", true],
  ["Three things I learned…", "Three things I learned", false],             // not longer
  ["Three things I learned…", "Something else entirely, and much longer", false],
  ["Three things I learned", "Three things I learned planting a roof orchard", false], // not cut
  ["My own note about this…", null, false],
  ["Three things I learned…", "Three things I learned…", false],
  ["Short… but whole", "Short… but whole, and more", false],                // ellipsis not at the end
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
await db.exec(m21);
await db.exec(m21);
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
