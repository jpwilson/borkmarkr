import { PGlite } from "@electric-sql/pglite";
import fs from "node:fs";
import assert from "node:assert/strict";

// Run the actual board and open-signal migrations against an isolated Postgres.
const db = new PGlite();
const a = "11111111-1111-4111-8111-111111111111";
const b = "22222222-2222-4222-8222-222222222222";
const login = (id) => db.query("select set_config('request.jwt.claim.sub',$1,false)", [id]);
const sql = async (text) => (await db.query(text)).rows;
const board = async () => (await sql("select bay_board('fitness') as board"))[0].board;
await db.exec(`
  create role authenticated;
  create schema auth;
  create function auth.uid() returns uuid language sql stable as
    $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
  create table public.profiles(id uuid primary key);
  insert into profiles values ('${a}'), ('${b}');
  create table public.bookmarks(
    owner_id uuid references profiles, id text, category_id text, url text default 'https://private.invalid/',
    deleted_at timestamptz, primary key(owner_id,id)
  );
  insert into bookmarks(owner_id,id,category_id) values
    ('${a}','post','fitness'), ('${a}','post2','fitness'), ('${a}','post3','custom.mine'),
    ('${b}','post','fitness');
  alter table bookmarks enable row level security;
  create policy own on bookmarks for all to authenticated using(owner_id = auth.uid());
  grant usage on schema auth,public to authenticated;
  grant select,update on bookmarks to authenticated;
`);
for (const f of ["0015_open_signals", "0020_bookmark_bay"]) {
  await db.exec(fs.readFileSync("supabase/migrations/" + f + ".sql", "utf8"));
}
await db.exec("grant select,insert on bookmark_opens to authenticated; set role authenticated;");
await login(a);
await sql("insert into bay_entries(topic) values ('fitness')");
await assert.rejects(sql("insert into bay_entries(topic) values ('custom.mine')"));
await assert.rejects(sql("insert into bay_entries(topic) values ('coding')"));
await sql("select bay_record('post','2026-01-01',true,'Finished')");
await sql("select bay_record('post','2025-01-01',false,null)");
await assert.rejects(sql("select bay_record('post',null,true,'unexpected')"));
await assert.rejects(sql("select bay_record('unknown',null,true,'Reference')"));
const links = await sql("select * from bay_links");
assert.equal(links[0].shelf, "Finished");
assert.equal(links[0].revisited_at.getUTCFullYear(), 2026);
await sql(
  "insert into bookmark_opens values ('" +
    a +
    "','one','post','phone',3,now(),now(),now()), ('" +
    a +
    "','two','post','tablet',15,now(),now(),now())",
);
assert.deepEqual((await board()).rows[0].scores, [2, 1, 1]);
await login(b);
assert.equal((await board()).total, 0);
assert.deepEqual(await sql("select * from bay_links"), []);
assert.deepEqual(await sql("delete from bay_entries returning *"), []);
await assert.rejects(sql("insert into bay_entries(owner_id,topic) values ('" + a + "','fitness')"));
await sql("insert into bay_entries(topic) values ('fitness')");
await sql("select bay_record('post',null,true,'Favorites')");
const both = await board();
assert.equal(both.total, 2);
assert.deepEqual(both.rows.find((r) => r.mine).ranks, [2, 2, 1]);
for (const secret of [a, b, "Favorites", "Finished", "post", "private.invalid"])
  assert.ok(!JSON.stringify(both).includes(secret));
await sql("select bay_record('post',null,true,null)");
assert.deepEqual((await board()).rows.find((r) => r.mine).scores, [1, 0, 0]);
await sql("delete from bay_entries where topic='fitness'");
assert.equal((await board()).total, 0);
await login(a);
assert.equal((await board()).total, 1);
await sql("update bookmarks set deleted_at=now() where id='post'");
assert.deepEqual((await board()).rows[0].scores, [1, 0, 0]);
await login("");
assert.equal((await board()).total, 0);
await db.close();
console.log(
  "Bookmark Bay SQL passed · private scores, opt-in, distinct opens, ranks, ties, tombstones and withdrawal",
);
