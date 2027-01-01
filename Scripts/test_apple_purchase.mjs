// The three purchase functions end to end: the real handlers and the real SQL,
// with a pretend Apple. A forged or refunded purchase never gives Pro, and a
// genuine one is never lost. Nothing leaves this machine.
import assert from "node:assert/strict";
import { Buffer } from "node:buffer";
import crypto from "node:crypto";
import { appleDownMail } from "../supabase/functions/_shared/apple-alert.mjs";
import { handleNotify, handlePurchase, handleSweep } from "../supabase/functions/_shared/apple-handlers.mjs";
import { BUNDLE, DAY, makeApple, transaction } from "./apple_fixture.mjs";
import { makeDatabase, PLANS_SQL } from "./pro_db_fixture.mjs";

const { db, one, as, person, planOf } = await makeDatabase();
await db.exec(PLANS_SQL);
await db.query("update pro_settings set launched_at = now() - interval '10 days', limits_on = true, sales_on = true");

// ── A pretend Apple, Supabase and owner's inbox ───────────────────────────
const pretend = makeApple();
const root = pretend.root;
const p8 = crypto.generateKeyPairSync("ec", { namedCurve: "P-256" });
const env = {
  SUPABASE_URL: "https://db.test", SUPABASE_ANON_KEY: "anon-key", SUPABASE_SERVICE_ROLE_KEY: "service-key",
  NOTIFY_TOKEN: "n", APPLE_SWEEP_TOKEN: "sweep-secret", APPLE_IAP_KEY_ID: "KEY123", APPLE_IAP_ISSUER_ID: "issuer-1",
  APPLE_IAP_KEY: p8.privateKey.export({ type: "pkcs8", format: "pem" }),
};
globalThis.Deno = { env: { get: (k) => env[k] } };

const store = { Production: new Map(), Sandbox: new Map() };   // what Apple would answer, by original id
const undelivered = { Production: [], Sandbox: [] };
let appleDown = null, authDown = false, beforeAnswer = null;
let mails = [], calls = [], logs = [];
console.error = (...a) => logs.push(a.join(" "));
console.log = ((say) => (...a) => a[0]?.startsWith?.("{") ? logs.push(a[0]) : say(...a))(console.log);

const reply = (body, status = 200) => new Response(JSON.stringify(body), { status });
const named = (args) => Object.keys(args).map((k, i) => `${k} => $${i + 1}`).join(", ");
async function rpc(name, args, headers) {
  const jwt = headers.Authorization.replace("Bearer ", "");
  const service = jwt === env.SUPABASE_SERVICE_ROLE_KEY;
  assert.equal(headers.apikey, service ? env.SUPABASE_SERVICE_ROLE_KEY : env.SUPABASE_ANON_KEY);
  const table = name === "apple_purchases_due";
  const { rows } = await as(service ? "service_role" : "authenticated", service ? null : jwt, () =>
    db.query(`select ${table ? "*" : "x as x"} from ${name}(${named(args)})${table ? "" : " x"}`, Object.values(args)));
  return table ? rows : rows[0].x;
}
// PGlite is one connection; take turns as separate connections would not need to.
let turn = Promise.resolve();
const inTurn = (work) => { const mine = turn.then(work); turn = mine.catch(() => {}); return mine; };

globalThis.fetch = async (url, init = {}) => {
  const { host, pathname, searchParams } = new URL(url);
  if (host === "db.test") {
    if (pathname === "/auth/v1/user") {
      if (authDown) return reply({}, 500);
      const id = init.headers.Authorization.replace("Bearer ", "");
      return id === "expired" ? reply({}, 403) : reply({ id });
    }
    if (pathname === "/functions/v1/notify") { mails.push(JSON.parse(init.body)); return reply({}); }
    try { return reply(await inTurn(() => rpc(pathname.split("/").pop(), JSON.parse(init.body), init.headers))); }
    catch (e) { return reply({ message: e.message }, 400); }
  }
  const environment = { "api.storekit.apple.com": "Production", "api.storekit-sandbox.apple.com": "Sandbox" }[host];
  assert.ok(environment, `unexpected call to ${host}`);
  calls.push(`${environment} ${pathname}`);
  // Apple's rules for our token.
  const [h, p, s] = init.headers.Authorization.replace("Bearer ", "").split(".");
  const [header, claims] = [h, p].map((x) => JSON.parse(Buffer.from(x, "base64url")));
  assert.ok(crypto.verify("sha256", Buffer.from(`${h}.${p}`), { key: p8.publicKey, dsaEncoding: "ieee-p1363" }, Buffer.from(s, "base64url")));
  assert.deepEqual(header, { alg: "ES256", kid: "KEY123", typ: "JWT" });
  assert.deepEqual([claims.iss, claims.aud, claims.bid], ["issuer-1", "appstoreconnect-v1", BUNDLE]);
  assert.ok(claims.exp - claims.iat <= 3600 && claims.exp > Date.now() / 1000);
  if (appleDown === "network") throw new TypeError("offline");
  if (appleDown) return reply({ errorCode: appleDown * 10000 }, appleDown);

  if (pathname.endsWith("/notifications/test")) return reply({ testNotificationToken: "t" });
  if (pathname.endsWith("/notifications/history")) {
    const asked = JSON.parse(init.body);
    assert.ok(asked.onlyFailures === true && asked.startDate < asked.endDate && asked.startDate > Date.now() - 30 * DAY);
    const from = Number(searchParams.get("paginationToken") ?? 0), all = undelivered[environment];
    return reply({ notificationHistory: all.slice(from, from + 20).map((signedPayload) => ({ signedPayload })), hasMore: from + 20 < all.length, paginationToken: String(from + 20) });
  }
  const id = pathname.split("/").pop(), held = store[environment].get(id);
  if (!held) return reply({ errorCode: 4040010 }, 404);
  const answer = pathname.includes("/transactions/")
    ? { signedTransactionInfo: pretend.sign(held.tx) }
    : { data: [{ lastTransactions: [
        { originalTransactionId: "someone-else", status: 1, signedTransactionInfo: "junk", signedRenewalInfo: "junk" },
        { originalTransactionId: id, status: held.status, signedTransactionInfo: pretend.sign(held.tx), signedRenewalInfo: pretend.sign(held.renewal) }] }] };
  await beforeAnswer?.();
  return reply(answer);
};

let nextId = 5000;
/** Someone buys: Apple now knows about it, and the phone holds a signed copy. */
function buy(plan, token, { environment = "Production", id = String(nextId++), ...over } = {}) {
  const lifetime = plan === "lifetime";
  const tx = transaction({
    environment, originalTransactionId: id, transactionId: id, productId: `${BUNDLE}.pro.${plan}`, appAccountToken: token ?? undefined,
    ...(lifetime ? { type: "Non-Consumable", expiresDate: undefined } : {}), ...over,
  });
  store[environment].set(id, { tx, status: 1, renewal: { originalTransactionId: id, autoRenewStatus: 1, environment } });
  return { id, environment, jws: pretend.sign(tx) };
}
const change = ({ environment, id }, { status, tx, renewal }) => {
  const held = store[environment].get(id);
  store[environment].set(id, { status: status ?? held.status, tx: { ...held.tx, ...tx }, renewal: { ...held.renewal, ...renewal } });
};
const post = (headers, body) => new Request("https://f.test", { method: "POST", headers, body: JSON.stringify(body) });
const answer = async (res) => ({ http: res.status, ...(await res.json()) });
const report = async (who, bought, more = {}) => answer(await handlePurchase(post({ Authorization: `Bearer ${who}` }, { jws: bought.jws, ...more }), { root }));
const notice = (bought, type, over = {}) => pretend.sign({
  notificationType: type, notificationUUID: crypto.randomUUID(), version: "2.0",
  data: { bundleId: BUNDLE, environment: bought.environment, signedTransactionInfo: pretend.sign(store[bought.environment].get(bought.id).tx) }, ...over,
});
const tell = async (signedPayload) => answer(await handleNotify(post({}, { signedPayload }), { root }));
const sweep = async (body = { wait: true }, token = "sweep-secret") => answer(await handleSweep(post({ "x-sweep-token": token }, body), { root }));
const row = (bought) => one("select * from apple_purchases where original_transaction_id = $1", [bought.id]);
const dueNow = (bought) => db.query("update apple_purchases set check_after = now() where original_transaction_id = $1", [bought.id]);
const reason = async (who) => (await planOf(who)).reason;

// ── Buying each plan ──────────────────────────────────────────────────────
for (const plan of ["monthly", "yearly", "lifetime"]) {
  const who = await person();
  assert.equal(await reason(who), "free");
  const got = await report(who, buy(plan, who));
  assert.deepEqual([got.http, got.status, got.plan.plan, got.plan.unlimited], [200, "active", plan, true]);
  assert.deepEqual(got.plan, await planOf(who), "the plan in the reply is my_plan");
}
const ann = await person(), bob = await person();
const sandbox = buy("monthly", ann, { environment: "Sandbox" });
assert.equal((await report(ann, sandbox)).status, "active", "App Review and TestFlight buy in the sandbox");
assert.equal((await row(sandbox)).environment, "Sandbox");
await db.exec("delete from apple_purchases");

// ── Forged, or not for us ─────────────────────────────────────────────────
const forger = makeApple();
const wanted = buy("lifetime", ann);
for (const [jws, code] of [
  [forger.sign(transaction({ productId: `${BUNDLE}.pro.lifetime`, originalTransactionId: wanted.id })), "chain-root"],
  [pretend.sign(transaction({ bundleId: "com.other.app" })), "wrong-app"],
  [pretend.sign(transaction({ environment: "Xcode" })), "wrong-environment"],
  [undefined, "jws-shape"],
]) {
  calls = [];
  const got = await report(ann, { jws });
  assert.deepEqual([got.http, got.code, got.status], [400, code, undefined]);
  assert.equal(calls.length, 0, "Apple is not even asked");
}
// Signed long ago, refunded since: the signature is good, the purchase isn't.
const refunded = buy("lifetime", ann);
change(refunded, { tx: { revocationDate: Date.now() - DAY } });
assert.equal((await report(ann, refunded)).status, "inactive");
// Signed, but Apple has never heard of it.
const unheard = { jws: pretend.sign(transaction({ originalTransactionId: "777" })), id: "777" };
assert.deepEqual([(await report(ann, unheard)).http, await reason(ann)], [503, "free"]);
// Apple's answer itself is tampered with on the way.
const honest = globalThis.fetch;
const swapped = buy("monthly", ann);
globalThis.fetch = async (url, init) => String(url).includes("storekit") && !String(url).includes("notifications")
  ? reply({ data: [{ lastTransactions: [{ originalTransactionId: swapped.id, status: 1, signedTransactionInfo: forger.sign(transaction({ originalTransactionId: swapped.id })) }] }] })
  : honest(url, init);
mails = [];
assert.equal((await report(ann, swapped)).http, 503);
assert.deepEqual(mails.map((m) => m.cause), ["certificate"]);
globalThis.fetch = honest;
assert.equal(await reason(ann), "free", "none of that gave anyone Pro");
assert.equal((await answer(await handlePurchase(post({}, wanted), { root }))).http, 401);
assert.equal((await report("expired", wanted)).http, 401);
authDown = true;
assert.equal((await report(ann, wanted)).http, 503, "our sign-in service being down is not 'sign in'");
authDown = false;
await db.exec("delete from apple_purchases");

// ── Whose is it ───────────────────────────────────────────────────────────
const anns = buy("yearly", ann);
assert.equal((await report(bob, anns)).status, "other_account", "Bob reports it first, but Apple says Ann bought it");
assert.deepEqual([await reason(ann), await reason(bob)], ["purchase", "free"]);
assert.equal((await report(bob, anns, { move: "yes" })).status, "other_account", "only a real true moves it");
assert.equal((await report(bob, anns, { move: true })).status, "active");
assert.deepEqual([await reason(ann), await reason(bob)], ["free", "purchase"], "one purchase, one account");
assert.equal((await report(ann, anns)).status, "other_account", "Ann's phone syncing doesn't take it back");
assert.equal((await tell(notice(anns, "DID_RENEW"))).http, 200);
assert.equal(await reason(bob), "purchase", "nor does a renewal, which still names Ann");
assert.equal((await report(ann, anns, { move: true })).status, "other_account", "once a day");
await db.exec("update apple_purchases set moved_at = now() - interval '25 hours'");
assert.equal((await report(ann, anns, { move: true })).status, "active");

// It lapses under Ann, then Bob subscribes on the same Apple ID: same purchase id, new buyer.
change(anns, { status: 2, tx: { expiresDate: Date.now() - 5 * DAY } });
assert.equal((await report(ann, anns)).status, "inactive");
change(anns, { status: 1, tx: { expiresDate: Date.now() + 30 * DAY, appAccountToken: bob } });
assert.equal((await report(bob, anns)).status, "active", "the person who just paid gets it");

const noToken = buy("monthly", null);
assert.equal((await report(ann, noToken)).status, "active", "bought outside the app: whoever asks first");
await db.query("delete from auth.users where id = $1", [ann]);
assert.equal((await row(noToken)).user_id, null);
const ann2 = await person();
assert.equal((await report(ann2, noToken)).status, "active", "deleted and came back");
await db.exec("delete from apple_purchases");

// ── What Apple tells us ───────────────────────────────────────────────────
const cat = await person();
const cats = buy("monthly", cat);
const hello = notice(cats, "SUBSCRIBED");
assert.deepEqual(await tell(hello), { http: 200, ok: true, result: "done" });
assert.equal(await reason(cat), "purchase", "Apple's word alone is enough if the app never calls");
calls = [];
assert.equal((await tell(hello)).result, "seen");
assert.equal(calls.length, 0, "a repeat does nothing");

change(cats, { status: 5, tx: { revocationDate: Date.now() } });
await tell(notice(cats, "REFUND"));
assert.equal(await reason(cat), "free");
await tell(notice(cats, "DID_RENEW"));
assert.equal(await reason(cat), "free", "an older notification arriving late can't undo the refund");
change(cats, { status: 1, tx: { revocationDate: undefined } });
await tell(notice(cats, "REFUND_REVERSED"));
assert.equal(await reason(cat), "purchase");
change(cats, { renewal: { autoRenewStatus: 0 } });
await tell(notice(cats, "DID_CHANGE_RENEWAL_STATUS"));
assert.equal((await planOf(cat)).auto_renew, false);
change(cats, { tx: { productId: `${BUNDLE}.pro.yearly` }, renewal: { autoRenewStatus: 1 } });
await tell(notice(cats, "DID_CHANGE_RENEWAL_PREF"));
assert.equal((await planOf(cat)).plan, "yearly", "upgraded");
// The card fails: grace, then retrying without grace, then paid.
change(cats, { status: 4, tx: { expiresDate: Date.now() - 3 * DAY }, renewal: { gracePeriodExpiresDate: Date.now() + 13 * DAY } });
await tell(notice(cats, "DID_FAIL_TO_RENEW"));
assert.equal(await reason(cat), "purchase");
change(cats, { status: 3 });
await tell(notice(cats, "GRACE_PERIOD_EXPIRED"));
assert.equal(await reason(cat), "free");
change(cats, { status: 1, tx: { expiresDate: Date.now() + 30 * DAY } });
await tell(notice(cats, "DID_RENEW"));
assert.equal(await reason(cat), "purchase");

// Lifetime beside a subscription, then the lifetime refunded.
const forever = buy("lifetime", cat);
await tell(notice(forever, "ONE_TIME_CHARGE"));
assert.equal((await planOf(cat)).plan, "lifetime");
change(forever, { tx: { revocationDate: Date.now() } });
await tell(notice(forever, "REFUND"));
assert.equal((await planOf(cat)).plan, "yearly");

// Two answers finishing in the wrong order: the later question wins.
change(cats, { status: 1 });
beforeAnswer = async () => {
  beforeAnswer = null;
  await new Promise((r) => setTimeout(r, 5));
  change(cats, { status: 5, tx: { revocationDate: Date.now() } });
  await tell(notice(cats, "REFUND"));
};
await tell(notice(cats, "DID_RENEW"));
assert.equal(await reason(cat), "free");

// Not purchases, and not from Apple.
assert.equal((await tell(pretend.sign({ notificationType: "TEST", notificationUUID: crypto.randomUUID(), data: { bundleId: BUNDLE, environment: "Sandbox" } }))).http, 200);
assert.ok((await one("select processed_at from apple_notifications where type = 'TEST'")).processed_at);
assert.equal((await tell(pretend.sign({ notificationType: "RENEWAL_EXTENSION", subtype: "SUMMARY", notificationUUID: crypto.randomUUID(), summary: { bundleId: BUNDLE, environment: "Production" } }))).http, 200);
assert.equal((await tell(forger.sign({ notificationType: "REFUND_REVERSED", notificationUUID: crypto.randomUUID(), data: { bundleId: BUNDLE, environment: "Production", signedTransactionInfo: pretend.sign(store.Production.get(cats.id).tx) } }))).http, 400);
assert.equal((await tell("junk")).http, 400);
assert.equal(await reason(cat), "free");
await db.exec("delete from apple_purchases; delete from apple_notifications");

// ── Apple is down ─────────────────────────────────────────────────────────
const dan = await person();
const dans = buy("monthly", dan);
for (const down of ["network", 500, 429]) {
  appleDown = down; calls = []; mails = [];
  assert.equal((await report(dan, dans)).http, 503, "the app keeps the transaction and tries again");
  assert.equal(calls.length, down === 429 ? 1 : 2, "tried twice, unless told to slow down");
}
assert.deepEqual(mails.map((m) => m.cause), ["stuck"], "three in a row: the owner hears");
assert.deepEqual([(await row(dans)).user_id, (await row(dans)).checked_at, await reason(dan)], [dan, null, "free"], "kept, but not Pro on a signature alone");
const forevers = buy("lifetime", dan);
await report(dan, forevers);
assert.equal(await reason(dan), "free", "the same for lifetime, which has no end date to fail on");
const late = notice(dans, "SUBSCRIBED");
assert.equal((await tell(late)).http, 503, "Apple will send it again");
assert.deepEqual([(await one("select processed_at, error from apple_notifications")).processed_at, (await one("select error from apple_notifications")).error], [null, "apple-429-4290000"]);
appleDown = null;
store.Production.delete(forevers.id);
await dueNow(dans);
const swept = await sweep();
assert.deepEqual(swept.purchases, { asked: 1, failed: 0 });
assert.equal(await reason(dan), "purchase", "the sweep finishes the job even if the app never comes back");
assert.equal((await tell(late)).result, "done", "and Apple's retry still goes through");
// Someone already Pro keeps it while Apple is down.
appleDown = 500;
assert.equal((await report(dan, dans)).http, 503);
assert.equal(await reason(dan), "purchase");
appleDown = null;

// ── The sweep ─────────────────────────────────────────────────────────────
assert.equal((await sweep({}, "wrong")).http, 401);
assert.equal((await sweep()).purchases.asked, 0, "nothing is due");
await dueNow(dans);
change(dans, { status: 2, tx: { expiresDate: Date.now() - 2 * DAY } });
await sweep();
assert.equal(await reason(dan), "free", "a missed expiry");
// Bought, then the phone died and every notification failed: Apple's history has it.
const eve = await person();
const eves = buy("yearly", eve), eves2 = buy("monthly", eve, { environment: "Sandbox" });
undelivered.Production = [...Array.from({ length: 25 }, () => pretend.sign({ notificationType: "TEST", notificationUUID: crypto.randomUUID(), data: { bundleId: BUNDLE, environment: "Production" } })), notice(eves, "SUBSCRIBED")];
undelivered.Sandbox = [forger.sign({}), notice(eves2, "SUBSCRIBED")];
mails = [];
let result = await sweep();
assert.deepEqual([result.production, result.sandbox], [{ found: 26, done: 26, failed: 0 }, { found: 2, done: 1, failed: 1 }], "past the first page, and past a bad one");
assert.equal(await reason(eve), "purchase");
assert.ok(mails.some((m) => m.cause === "certificate"));
assert.deepEqual((await sweep()).production, { found: 26, done: 0, failed: 0 }, "done once");
// After a long outage: a batch each hour, and the later ones are reached.
const blank = (environment) => pretend.sign({ notificationType: "TEST", notificationUUID: crypto.randomUUID(), data: { bundleId: BUNDLE, environment } });
undelivered.Sandbox = Array.from({ length: 70 }, () => blank("Sandbox"));
assert.deepEqual((await sweep()).sandbox, { found: 60, done: 40, failed: 0, more: true });
assert.deepEqual((await sweep()).sandbox, { found: 70, done: 30, failed: 0 });
// A wrong key says so, and production failing doesn't stop the rest.
undelivered.Sandbox = [];
appleDown = 401; mails = [];
result = await sweep();
assert.deepEqual([result.production.error, result.sandbox.error, mails[0].cause], ["apple-401", "apple-401", "key"]);
appleDown = null;
delete env.APPLE_IAP_KEY_ID;
assert.equal((await sweep()).production.error, "apple-secrets-missing");
env.APPLE_IAP_KEY_ID = "KEY123";
env.APPLE_IAP_KEY = env.APPLE_IAP_KEY.replaceAll("\n", "\\n");
assert.equal((await sweep()).production.found, 26, "the key works however its line breaks were pasted");
assert.equal((await sweep({ test: "Sandbox" })).ok, true);
// A product we forgot to list is our mistake: kept by Apple and the app, and said out loud.
mails = [];
const odd = buy("weekly", eve);
assert.equal((await report(eve, odd)).http, 503);
assert.deepEqual(mails.map((m) => m.cause), ["product"]);

// ── Said out loud, but never anything private ─────────────────────────────
for (const cause of ["key", "certificate", "product", "stuck"]) assert.match(appleDownMail({ cause }).text, /Fix: /);
assert.equal(appleDownMail({ cause: "constructor" }), null);
const said = logs.join("\n");
assert.ok(logs.length > 10);
for (const secret of ["eyJ", "Bearer", "PRIVATE", "service-key", "sweep-secret", "KEY123", dan, eve, cat, dans.id, eves.id]) assert.ok(!said.includes(secret), `logs never say ${secret.slice(0, 6)}`);
await db.close();
console.log("Purchases: buying, forgeries, ownership, moves, refunds, grace, out-of-order, outages, the sweep and quiet logs passed.");
