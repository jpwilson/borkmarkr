// 0024 against the real schema and triggers: who is Pro, which saves are live,
// and that running it disturbs nothing. Isolated PostgreSQL, never production.
import assert from "node:assert/strict";
import { makeDatabase, PLANS_SQL } from "./pro_db_fixture.mjs";

const { db, one, as, person, planOf } = await makeDatabase();
const rows = async (sql, args) => (await db.query(sql, args)).rows;
const hours = (n) => new Date(Date.now() + n * 3600e3);

// ── Running it ────────────────────────────────────────────────────────────
// A library from before, saved in one order and written in another, with an
// expiring cover that would wake the thumbnail queue if the row were updated.
const early = await person(hours(-24 * 90));
await db.exec("alter table bookmarks disable trigger user");
for (const [id, saved] of [["b", "2026-09-02"], ["c", "2026-09-03"], ["a", "2026-09-01"], ["later", "2099-01-01"]]) {
  await db.query(`insert into bookmarks(id, owner_id, url, platform, kind, image_url, saved_at, updated_at)
    values ($1, $2, 'https://x.com/1', 'x', 'post', 'https://a.cdninstagram.com/i.jpg?oe=1', $3, '2026-10-01')`, [id, early, saved]);
}
await db.exec("alter table bookmarks enable trigger user");
const snapshot = () => rows("select id, url, title, image_url, saved_at, updated_at, deleted_at from bookmarks order by id");
const before = await snapshot();

await db.exec(PLANS_SQL);
assert.deepEqual(await snapshot(), before, "no existing save changes, updated_at included");
assert.equal((await rows("select * from thumb_jobs")).length, 0, "and no other bookmarks trigger woke up");
assert.equal((await rows("select * from net.calls")).length, 0);
assert.deepEqual((await rows("select id from bookmarks order by arrived_at, id")).map((r) => r.id), ["a", "b", "c", "later"], "oldest save first");
assert.ok((await one("select max(arrived_at) <= now() as ok from bookmarks")).ok, "a save dated in the future doesn't outrank tomorrow's");
const arrived = await rows("select id, arrived_at from bookmarks order by id");

await db.exec("update pro_settings set free_limit = 50, sales_on = true");
await db.exec(PLANS_SQL);
assert.deepEqual(await rows("select id, arrived_at from bookmarks order by id"), arrived, "running it twice moves nothing");
assert.equal((await one("select free_limit from pro_settings")).free_limit, 50, "and keeps the settings");
await db.exec("update pro_settings set free_limit = 100, sales_on = false");

// ── Order of arrival ──────────────────────────────────────────────────────
const fresh = await person();
// What 1.5.1 and the web send: an upsert of the whole row, with no arrived_at.
const save = (user, id, { deleted = null, savedAt = new Date(), arrivedAt } = {}) => as("authenticated", user, () => db.query(
  `insert into bookmarks(id, owner_id, url, platform, kind, title, saved_at, updated_at, deleted_at${arrivedAt ? ", arrived_at" : ""})
   values ($1, $2, 'https://x.com/1', 'x', 'post', $1, $3, now(), $4${arrivedAt ? ", $5" : ""})
   on conflict (owner_id, id) do update set title = excluded.title, saved_at = excluded.saved_at,
     updated_at = excluded.updated_at, deleted_at = excluded.deleted_at${arrivedAt ? ", arrived_at = excluded.arrived_at" : ""}`,
  [id, user, savedAt, deleted, ...(arrivedAt ? [arrivedAt] : [])]));
const at = async (user, id) => (await one("select arrived_at from bookmarks where owner_id = $1 and id = $2", [user, id])).arrived_at.getTime();

await save(fresh, "s000", { arrivedAt: "2001-01-01" });
const first = await at(fresh, "s000");
assert.ok(Math.abs(first - Date.now()) < 60e3, "a client can't choose when it arrived");
await save(fresh, "s000", { savedAt: hours(-9999), arrivedAt: "2001-01-01" });
assert.equal(await at(fresh, "s000"), first, "an edit, a re-save or an import keeps its place");
await as("authenticated", fresh, () => db.exec("update bookmarks set arrived_at = '2001-01-01', note_text = 'x' where id = 's000'"));
assert.equal(await at(fresh, "s000"), first);

// ── Before launch ─────────────────────────────────────────────────────────
const off = await planOf(fresh);
assert.deepEqual(off, { unlimited: true, reason: "limits_off", limit: null, live_ids: null, waiting: 0, plan: null, expires_at: null, auto_renew: null, sales_on: false });
assert.equal((await planOf(early)).reason, "limits_off", "not 'early' until there is something to be early for");
await db.exec("update pro_settings set limits_on = true");
assert.equal((await planOf(fresh)).unlimited, true, "limits without a launch date limit no one");
// App Review's account, before launch.
await db.query("insert into plan_overrides values ($1, 'limited', 'review')", [early]);
assert.equal((await planOf(early)).sales_on, true, "App Review can buy before anyone else can");
assert.equal((await planOf(fresh)).sales_on, false, "and nobody else sees Pro on sale");
assert.deepEqual([(await planOf(early)).reason, (await planOf(early)).limit], ["free", 100]);
await db.query("update plan_overrides set mode = 'unlimited' where user_id = $1", [early]);
assert.equal((await planOf(early)).reason, "override");
await db.exec("delete from plan_overrides");

// ── Launch, and account creation either side of it ────────────────────────
await db.query("update pro_settings set launched_at = $1, limits_on = true, sales_on = true", [hours(-24)]);
assert.equal((await planOf(early)).reason, "early");
assert.equal((await planOf(await person(hours(-24.001)))).reason, "early");
assert.equal((await planOf(await person(hours(-23.999)))).reason, "free");
assert.deepEqual(await planOf(fresh), { unlimited: false, reason: "free", limit: 100, live_ids: ["s000"], waiting: 0, plan: null, expires_at: null, auto_renew: null, sales_on: true });

// ── 101 saves ─────────────────────────────────────────────────────────────
const id = (n) => "s" + String(n).padStart(3, "0");
await as("authenticated", fresh, () => db.exec(`insert into bookmarks(id, owner_id, url, platform, kind, saved_at)
  select 's' || lpad(i::text, 3, '0'), '${fresh}', 'https://x.com/1', 'x', 'post', now() - i * interval '1 day' from generate_series(1, 100) i`));
let plan = await planOf(fresh);
assert.equal(plan.live_ids.length, 100);
assert.equal(plan.waiting, 1);
assert.ok(!plan.live_ids.includes(id(100)), "the last to arrive waits, even in one bulk import with older dates");
assert.equal(Number((await one("select count(*) n from bookmarks where owner_id = $1", [fresh])).n), 101, "and is saved all the same");

await save(fresh, "imported", { savedAt: "2015-01-01" });
plan = await planOf(fresh);
assert.equal(plan.waiting, 2);
assert.ok(!plan.live_ids.includes("imported"), "a backdated import doesn't push anything out");

await save(fresh, id(0), { deleted: new Date() });
plan = await planOf(fresh);
assert.ok(plan.live_ids.includes(id(100)) && !plan.live_ids.includes("imported"), "deleting lets the longest-waiting one in");
await save(fresh, id(0));
plan = await planOf(fresh);
assert.ok(plan.live_ids.includes(id(0)) && !plan.live_ids.includes(id(100)), "Undo gets its place back");
await save(fresh, id(0), { deleted: hours(-2) });
await save(fresh, id(0));
plan = await planOf(fresh);
assert.ok(!plan.live_ids.includes(id(0)) && plan.live_ids.includes(id(100)), "saved again long after, it joins the back");
assert.equal(plan.waiting, 2);

// ── Purchases ─────────────────────────────────────────────────────────────
const record = (over, caller = null, move = false) => one("select apple_purchase_record($1, $2, $3) r", [{
  environment: "Production", original_transaction_id: "1", product_id: "p", plan: "monthly", app_account_token: null,
  expires_at: hours(24 * 30), grace_until: null, auto_renew: true, revoked_at: null, checked_at: new Date(), ...over,
}, caller, move]).then((r) => r.r);

assert.deepEqual(await record({}, fresh), { owner: "caller", active: true });
plan = await planOf(fresh);
assert.deepEqual([plan.unlimited, plan.reason, plan.limit, plan.live_ids, plan.waiting, plan.plan, plan.auto_renew], [true, "purchase", null, null, 0, "monthly", true]);
assert.ok(Date.parse(plan.expires_at) > Date.now());
await record({ expires_at: hours(-23) });
assert.equal((await planOf(fresh)).unlimited, true, "a day's slack for a renewal that is late reaching us");
await record({ expires_at: hours(-25) });
plan = await planOf(fresh);
assert.deepEqual([plan.reason, plan.live_ids.length, plan.waiting, plan.plan], ["free", 100, 2, null], "lapsed: the oldest 100 stay, nothing is lost");
await record({ expires_at: hours(-25), grace_until: hours(48) });
assert.equal((await planOf(fresh)).reason, "purchase", "in grace");
await record({ expires_at: hours(-25) });
await record({ original_transaction_id: "2", plan: "lifetime", expires_at: null, auto_renew: null }, fresh);
plan = await planOf(fresh);
assert.deepEqual([plan.plan, plan.expires_at, plan.auto_renew], ["lifetime", null, null]);
await record({ expires_at: hours(99) });
assert.equal((await planOf(fresh)).plan, "lifetime", "beside a live subscription, lifetime is the one shown");
await record({ original_transaction_id: "2", plan: "lifetime", expires_at: null, revoked_at: new Date() });
assert.equal((await planOf(fresh)).plan, "monthly", "either one is enough");
await record({ expires_at: hours(99), revoked_at: new Date() });
assert.equal((await planOf(fresh)).reason, "free", "refunded");
// A limited reviewer who buys is Pro, or App Review would see a purchase do nothing.
await db.query("insert into plan_overrides values ($1, 'limited')", [fresh]);
await record({ expires_at: hours(99) });
assert.equal((await planOf(fresh)).reason, "purchase");
await db.exec("delete from plan_overrides");
// Billed, and here before launch: shown what they pay for.
await record({ original_transaction_id: "3" }, early);
assert.deepEqual([(await planOf(early)).reason, (await planOf(early)).plan], ["purchase", "monthly"]);
await db.exec("update pro_settings set limits_on = false");
assert.equal((await planOf(await person())).reason, "limits_off", "the off switch");
await db.exec("update pro_settings set limits_on = true");

// ── Nobody can help themselves ────────────────────────────────────────────
for (const role of ["anon", "authenticated"]) {
  for (const sql of [
    ...["pro_settings", "apple_purchases", "apple_notifications", "plan_overrides"].map((t) => `select * from ${t}`),
    "update pro_settings set limits_on = false",
    `insert into plan_overrides values ('${fresh}', 'unlimited')`,
    `insert into apple_purchases(environment, original_transaction_id, product_id, plan, user_id, checked_at) values ('Production','9','p','lifetime','${fresh}',now())`,
    `select apple_purchase_record('{}', '${fresh}', true)`,
    `select apple_purchase_failed('{}', 'x', '${fresh}')`,
    "select * from apple_purchases_due(1)",
    "select apple_notification_begin(gen_random_uuid(), null, null, null)",
    "select apple_notification_end(gen_random_uuid(), null, null)",
    "select apple_notifications_seen('{}')",
  ]) await assert.rejects(as(role, fresh, () => db.exec(sql)), /permission denied/, `${role}: ${sql}`);
}
await assert.rejects(as("anon", null, () => db.exec("select my_plan()")), /permission denied/);
await assert.rejects(planOf(null), /sign in first/);
await as("service_role", null, () => db.exec("select * from apple_purchases_due(1)"));
assert.ok(!JSON.stringify(await planOf(await person())).includes("s001"), "only your own saves");

// ── Deleting an account, as Supabase's auth service does it ───────────────
await as("auth_admin", null, () => db.query("delete from auth.users where id = $1", [fresh]));
assert.equal((await rows("select 1 from bookmarks where owner_id = $1", [fresh])).length, 0);
assert.equal((await one("select user_id from apple_purchases where original_transaction_id = '1'")).user_id, null, "the purchase stays, held by no one");
const again = await person();
assert.deepEqual(await record({ expires_at: hours(99) }, again), { owner: "caller", active: true }, "and their new account can claim it");

// ── The sweep's alarm clock ───────────────────────────────────────────────
const sweepJob = (await one("select command from cron.job where jobname = 'apple-sweep'")).command;
await db.exec("delete from net.calls");
await db.exec(sweepJob);
assert.equal((await rows("select * from net.calls")).length, 0, "asleep until it has a token");
await db.exec("insert into vault.decrypted_secrets values ('apple_sweep_token', 'tok')");
await db.exec(sweepJob);
const [call] = await rows("select * from net.calls");
assert.match(call.url, /\/functions\/v1\/apple-sweep$/);
assert.equal(call.headers["x-sweep-token"], "tok");

// ── The way back, exactly as written in the file, then forward again ──────
const undo = PLANS_SQL.split("\n").filter((l) => l.startsWith("--~ ")).map((l) => l.slice(4)).join("\n");
const kept = await snapshot();
await db.exec(undo);
assert.deepEqual(await snapshot(), kept, "undoing it touches no save");
assert.equal((await rows("select 1 from information_schema.tables where table_name in ('pro_settings','apple_purchases','apple_notifications','plan_overrides')")).length, 0);
assert.equal((await rows("select 1 from pg_proc where proname like 'apple\\_%' or proname in ('my_plan','bookmark_arrived')")).length, 0);
await save(early, "after");
await db.exec(PLANS_SQL);
assert.equal((await planOf(early)).reason, "limits_off");
await db.close();
console.log("Plans: migration, order of arrival, every my_plan reason, client lock-out, account deletion and the way back passed.");
