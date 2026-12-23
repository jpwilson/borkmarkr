// The welcome email: who gets one, when, and that it can never block a sign-up.
// Isolated PostgreSQL and a stubbed Resend. Nothing is sent.
// Needs Node 22.6+ (run with --experimental-strip-types).
import { PGlite } from "@electric-sql/pglite";
import fs from "node:fs";
import assert from "node:assert/strict";

const db = new PGlite();
await db.exec(`
  create role anon; create role authenticated;
  create schema auth; create schema vault; create schema net;
  create table auth.users(id uuid primary key default gen_random_uuid(), email text, email_confirmed_at timestamptz, raw_app_meta_data jsonb);
  create table vault.decrypted_secrets(name text, decrypted_secret text);
  insert into vault.decrypted_secrets values ('notify_token', 'test-token');
  create table net.calls(url text, headers jsonb, body jsonb);
  create function net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds int) returns bigint language sql as
    $$ insert into net.calls values (url, headers, body); select 1::bigint $$;
  insert into auth.users(email, email_confirmed_at) values ('old@example.com', '2026-10-01');
`);
await db.exec(fs.readFileSync("supabase/migrations/0022_account_welcome.sql", "utf8"));
const calls = async () => (await db.query("select body, headers from net.calls")).rows;

await db.exec("update auth.users set email_confirmed_at = now() where email = 'old@example.com'");
assert.equal((await calls()).length, 0, "an account that already existed is not mailed");
await db.exec("update auth.users set email_confirmed_at = '2026-10-01'");
await db.exec(`insert into auth.users(email, raw_app_meta_data) values ('new@example.com', '{"provider":"email"}')`);
assert.equal((await calls()).length, 0, "asking for a code is not an account yet");
await db.exec("update auth.users set email_confirmed_at = now() where email = 'new@example.com'");
await db.exec("update auth.users set email_confirmed_at = now(), email = 'moved@example.com' where email = 'new@example.com'");
let sent = await calls();
assert.equal(sent.length, 1, "entering the code mails once, and signing in again does not");
assert.equal(sent[0].body.kind, "account");
assert.equal(sent[0].body.email, "new@example.com");
assert.equal(sent[0].headers["x-notify-token"], "test-token");
await db.exec(`insert into auth.users(email, email_confirmed_at, raw_app_meta_data) values ('g@example.com', now(), '{"provider":"google"}')`);
assert.equal((await calls()).length, 2, "Google arrives confirmed");
await db.exec("insert into auth.users(email, email_confirmed_at) select 'u'||i||'@example.com', now() from generate_series(1,40) i");
assert.ok((await calls()).length <= 20, "a busy day leaves room for sign-in codes");
await db.exec("delete from auth.users; drop function net.http_post");
await db.exec("insert into auth.users(email, email_confirmed_at) values ('still@example.com', now())");
assert.equal((await db.query("select * from auth.users")).rows.length, 1, "a broken mailer never blocks a sign-up");

// The function itself.
const env = { NOTIFY_TOKEN: "t", RESEND_API_KEY: "k" };
let handler, out = [], status = () => 200;
globalThis.Deno = { env: { get: (k) => env[k] }, serve: (h) => { handler = h; } };
globalThis.fetch = async (url, init) => { const body = JSON.parse(init.body); out.push({ url, body, once: init.headers["Idempotency-Key"] }); return new Response("{}", { status: status(body) }); };
console.error = () => {};
await import("../supabase/functions/notify/index.ts");
const post = (body, token = "t") => { out = []; return handler(new Request("http://x", { method: "POST", headers: { "x-notify-token": token }, body: JSON.stringify(body) })); };

const account = { kind: "account", user_id: "abc", email: "new@example.com", provider: "google" };
assert.equal((await post(account, "wrong")).status, 401);
assert.equal(out.length, 0, "no token, no mail");
assert.equal((await post(account)).status, 200);
const welcome = out.find((m) => m.body.to[0] === "new@example.com"), alert = out.find((m) => m !== welcome);
assert.equal(out.length, 2);
assert.equal(welcome.once, "welcome/abc");
assert.equal(welcome.body.reply_to, "hello@bookmarker.lol");
assert.ok(Math.abs(new Date(welcome.body.scheduled_at) - Date.now() - 3600e3) < 5000, "an hour from now");
assert.ok(welcome.body.html.includes("Save one thing") && welcome.body.text.includes("Reply \"stop\""));
assert.equal(alert.body.scheduled_at, undefined, "the note to JP goes at once");
assert.ok(alert.body.text.includes("Google"));
assert.equal((await post({ ...account, email: "a@b.co, c@d.co" })).status, 400, "one address only");
status = () => 409;
assert.equal((await post(account)).status, 200, "already sent is fine");
status = (b) => (b.scheduled_at ? 500 : 200);
assert.equal((await post(account)).status, 502);
assert.equal(out.length, 2, "a failed welcome does not stop the note");
status = () => 200;
await post({ kind: "feedback", message: "hi", contact: "c@example.com" });
assert.equal(out.length, 1); assert.equal(out[0].body.reply_to, "c@example.com");
await post({ kind: "signup", email: "b@example.com", source: "beta" });
assert.equal(out.length, 1); assert.ok(out[0].body.subject.includes("beta"));
console.log("account welcome: all checks passed");
