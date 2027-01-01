// An isolated PostgreSQL with bookmarker's real schema and triggers, stopping
// just before 0024. Only Supabase's own parts are stand-ins.
import { PGlite } from "@electric-sql/pglite";
import fs from "node:fs";

const file = (name) => fs.readFileSync(new URL(`../supabase/migrations/${name}`, import.meta.url), "utf8");
export const PLANS_SQL = file("0024_plans.sql");

export async function makeDatabase() {
  const db = new PGlite();
  await db.exec(`
    create role anon; create role authenticated; create role service_role bypassrls; create role auth_admin;
    create schema auth; create schema vault; create schema net; create schema cron; create schema storage;
    create table auth.users(id uuid primary key default gen_random_uuid(), created_at timestamptz not null default now());
    create function auth.uid() returns uuid language sql stable as
      $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
    create table storage.buckets(id text primary key, name text, public boolean, file_size_limit bigint, allowed_mime_types text[]);
    create table vault.decrypted_secrets(name text, decrypted_secret text);
    create table net.calls(url text, headers jsonb, body jsonb);
    create function net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds int) returns bigint language sql as
      $$ insert into net.calls values (url, headers, body); select 1::bigint $$;
    create table cron.job(jobname text primary key, schedule text, command text);
    create table cron.job_run_details(end_time timestamptz);
    create function cron.schedule(n text, s text, c text) returns bigint language sql as
      $$ insert into cron.job values (n, s, c) on conflict (jobname) do update set schedule = s, command = c; select 1::bigint $$;
    create function cron.unschedule(n text) returns boolean language sql as $$ delete from cron.job where jobname = n; select true $$;
    -- Supabase's own defaults: new tables and functions are open unless a migration closes them.
    alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
    alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;
    grant usage on schema public, auth to anon, authenticated, service_role;
    grant usage on schema auth to auth_admin; grant select, delete on auth.users to auth_admin;
  `);
  for (const name of ["0001_init.sql", "0004_bookmarks_image_url.sql", "0008_thumbs.sql", "0016_enrichment_provenance.sql", "0021_post_content.sql"]) {
    await db.exec(file(name).replace(/^create extension.*$/gm, ""));
  }

  const one = async (sql, args) => (await db.query(sql, args)).rows[0];
  /** Run as someone, the way PostgREST does, and always step back out. */
  const as = async (role, user, work) => {
    await db.exec(`select set_config('request.jwt.claim.sub', '${user ?? ""}', false); set role ${role}`);
    try { return await work(); } finally { await db.exec("reset role; select set_config('request.jwt.claim.sub', '', false)"); }
  };
  const person = async (createdAt = new Date()) => {
    const { id } = await one("insert into auth.users(created_at) values ($1) returning id", [createdAt]);
    await db.query("insert into profiles(id, handle) values ($1, $2)", [id, "u" + id.replaceAll("-", "").slice(0, 20)]);
    return id;
  };
  return { db, one, as, person, planOf: (user) => as("authenticated", user, async () => (await one("select my_plan() as plan")).plan) };
}
