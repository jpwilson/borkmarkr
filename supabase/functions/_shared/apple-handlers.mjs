// The three purchase functions: the app reporting a purchase, Apple reporting a
// change, and the hourly sweep for whatever both of them missed. All three end
// in the same place: ask Apple how the purchase stands, and save that.
//
// The rule for failures: a purchase that isn't Apple's is refused (4xx). One
// that is, but that we couldn't finish with, is written down for the sweep and
// answered 503, so the app and Apple both try again.
//
// Logs carry short codes only: no tokens, keys, ids or addresses.
//
// `root` is the certificate to trust; only tests pass it.

import { alertApple } from "./apple-alert.mjs";
import { callApple, currentState, purchaseOf, unverifiedId, verifyNotification, verifyTransaction } from "./apple.mjs";

// A worker gets 2 seconds of processor time, and checking signatures is most of
// what this does. Whatever is left over waits for the next hour.
const SWEEP_LIMIT = 50;
const MISSED_LIMIT = 40;
const POOL = 4;
const STUCK_AFTER = 3;
const HISTORY_DAYS = 29;     // Apple keeps 30 days of sandbox history, 180 of production
const HISTORY_PAGES = 50;    // of 20

const json = (body, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
const codeOf = (error) => error?.code ?? "server-error";

function log(where, error, environment = null) {
  console.error(JSON.stringify({ at: where, code: codeOf(error), environment, detail: error?.code ? undefined : error?.name }));
}

// ── The database ──────────────────────────────────────────────────────────
class DatabaseError extends Error {
  constructor(name, status) { super(name); this.code = `database-${name}-${status}`; }
}

async function rpc(name, args, { apikey, authorization } = {}) {
  const key = apikey ?? Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const res = await fetch(`${Deno.env.get("SUPABASE_URL")}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: { apikey: key, Authorization: authorization ?? `Bearer ${key}`, "Content-Type": "application/json" },
    body: JSON.stringify(args),
  });
  const text = await res.text();
  if (!res.ok) throw new DatabaseError(name, res.status);
  return text ? JSON.parse(text) : null;
}

// ── One purchase ──────────────────────────────────────────────────────────
/** Ask Apple, save the answer. If that fails, leave a note for the sweep and throw. */
async function settle(purchase, { caller = null, move = false, root } = {}) {
  try {
    const state = await currentState(purchase, root);
    return await rpc("apple_purchase_record", { p: state, p_caller: caller, p_move: move });
  } catch (error) {
    const failures = await rpc("apple_purchase_failed", { p: purchase, p_error: codeOf(error), p_caller: caller })
      .catch((e) => { log("note", e, purchase.environment); return 0; });
    alertApple(error.cause ?? (failures === STUCK_AFTER ? "stuck" : null));
    throw error;
  }
}

/** Which purchase a verified transaction is, telling the owner if we don't sell it. */
function known(tx) {
  try { return purchaseOf(tx); } catch (error) { alertApple(error.cause); throw error; }
}

// ── apple-purchase: the app, on behalf of a signed-in person ──────────────
export async function handlePurchase(req, { root } = {}) {
  if (req.method !== "POST") return json({ error: "POST only" }, 405);
  const authorization = req.headers.get("Authorization") ?? "";
  if (!/^Bearer\s+\S+/i.test(authorization)) return json({ error: "Sign in first" }, 401);
  const apikey = Deno.env.get("SUPABASE_ANON_KEY");

  let caller;
  try {
    const who = await fetch(`${Deno.env.get("SUPABASE_URL")}/auth/v1/user`, { headers: { apikey, Authorization: authorization } });
    if (who.status === 401 || who.status === 403) return json({ error: "Sign in first" }, 401);
    caller = who.ok ? (await who.json())?.id : null;
  } catch { caller = null; }
  // Auth being down is not the person's fault; the app should try again.
  if (typeof caller !== "string" || !caller) return json({ error: "Try again in a moment" }, 503);

  let body;
  try { body = await req.json(); } catch { return json({ error: "Body must be JSON" }, 400); }

  let tx;
  try {
    tx = await verifyTransaction(body?.jws, root);
  } catch (error) {
    log("purchase-refused", error);
    return json({ error: "That purchase could not be verified", code: codeOf(error) }, 400);
  }

  try {
    const { owner, active } = await settle(known(tx), { caller, move: body.move === true, root });
    const plan = await rpc("my_plan", {}, { apikey, authorization });
    return json({ status: owner !== "caller" ? "other_account" : active ? "active" : "inactive", plan });
  } catch (error) {
    log("purchase", error, tx.environment);
    return json({ error: "Your purchase is safe. We couldn't confirm it with Apple yet.", code: codeOf(error) }, 503);
  }
}

// ── apple-notify: Apple ───────────────────────────────────────────────────
/** Deal with one notification that has already been verified. Safe to repeat. */
async function take(note, root) {
  const id = note.notificationUUID;
  const environment = note.data?.environment ?? null;
  const seen = await rpc("apple_notification_begin", {
    p_uuid: id, p_type: note.notificationType ?? null, p_subtype: note.subtype ?? null, p_environment: environment,
  });
  if (seen) return "seen";
  let purchase = null;
  const end = (error) => rpc("apple_notification_end", {
    p_uuid: id, p_transaction: purchase?.original_transaction_id ?? null, p_error: error,
  });
  try {
    // TEST, and news about anything that isn't a purchase, only needs writing down.
    if (note.data?.signedTransactionInfo) {
      const tx = await verifyTransaction(note.data.signedTransactionInfo, root);
      purchase = known(tx);
      await settle(purchase, { root });
    }
  } catch (error) {
    await end(codeOf(error)).catch((e) => log("note", e, environment));
    throw error;
  }
  await end(null);
  return "done";
}

export async function handleNotify(req, { root } = {}) {
  if (req.method !== "POST") return json({ error: "POST only" }, 405);
  let note;
  try {
    note = await verifyNotification((await req.json())?.signedPayload, root);
  } catch (error) {
    log("notify-refused", error);
    return json({ error: "Not a notification from Apple" }, 400);
  }
  try {
    return json({ ok: true, result: await take(note, root) });
  } catch (error) {
    log("notify", error, note.data?.environment);
    return json({ error: "Try again" }, 503);
  }
}

// ── apple-sweep: Postgres, hourly ─────────────────────────────────────────
/** Purchases near or past their end date, unconfirmed ones, and the rest weekly. */
async function askAgain(root) {
  const due = await rpc("apple_purchases_due", { p_limit: SWEEP_LIMIT });
  const result = { asked: due.length, failed: 0 };
  const queue = [...due];
  await Promise.all(Array.from({ length: POOL }, async () => {
    for (let purchase; (purchase = queue.shift());) {
      await settle(purchase, { root }).catch((e) => { result.failed++; log("sweep", e, purchase.environment); });
    }
  }));
  return result;
}

/** Notifications Apple couldn't deliver. Finds purchases nobody told us about. */
async function missed(environment, root) {
  const result = { found: 0, done: 0, failed: 0 };
  const body = { startDate: Date.now() - HISTORY_DAYS * 86_400_000, endDate: Date.now(), onlyFailures: true };
  let next = "";
  for (let page = 0; page < HISTORY_PAGES; page++) {
    const answer = await callApple(environment, `/inApps/v1/notifications/history${next}`, { method: "POST", body });
    const listed = (answer.notificationHistory ?? []).map(({ signedPayload }) => ({ signedPayload, id: unverifiedId(signedPayload) }));
    const seen = new Set(await rpc("apple_notifications_seen", { p_uuids: listed.map((n) => n.id).filter(Boolean) }));
    result.found += listed.length;
    for (const { signedPayload } of listed.filter((n) => !seen.has(n.id))) {
      if (result.done + result.failed >= MISSED_LIMIT) return { ...result, more: true };
      try {
        // These came straight from Apple, so one that won't verify is our fault.
        const note = await verifyNotification(signedPayload, root).catch((e) => { alertApple("certificate"); throw e; });
        await take(note, root);
        result.done++;
      } catch (e) { result.failed++; log("missed", e, environment); }
    }
    if (!answer.hasMore || !answer.paginationToken) return result;
    next = `?paginationToken=${encodeURIComponent(answer.paginationToken)}`;
  }
  return { ...result, more: true };
}

async function sweep(root) {
  const jobs = { purchases: () => askAgain(root), production: () => missed("Production", root), sandbox: () => missed("Sandbox", root) };
  const result = {};
  // One after another, and one failing never stops the next.
  for (const [name, job] of Object.entries(jobs)) {
    try { result[name] = await job(); } catch (error) {
      log(`sweep-${name}`, error);
      alertApple(error.cause);
      result[name] = { error: codeOf(error) };
    }
  }
  console.log(JSON.stringify({ at: "sweep", ...result }));
  return result;
}

/** Body `{}` sweeps in the background; `{wait:true}` answers with the result;
 *  `{test:"Sandbox"|"Production"}` has Apple send its TEST notification to apple-notify. */
export async function handleSweep(req, { root } = {}) {
  if (req.method !== "POST") return json({ error: "POST only" }, 405);
  const token = Deno.env.get("APPLE_SWEEP_TOKEN");
  if (!token) { console.error("missing APPLE_SWEEP_TOKEN"); return json({ error: "Server misconfigured" }, 500); }
  if (req.headers.get("x-sweep-token") !== token) return json({ error: "no" }, 401);
  const body = await req.json().catch(() => ({}));

  if (body?.test === "Sandbox" || body?.test === "Production") {
    try {
      await callApple(body.test, "/inApps/v1/notifications/test", { method: "POST" });
      return json({ ok: true, next: "select * from apple_notifications where type = 'TEST'" });
    } catch (error) {
      return json({ error: codeOf(error) }, 502);
    }
  }
  if (body?.wait === true) return json(await sweep(root));
  globalThis.EdgeRuntime?.waitUntil?.(sweep(root));
  return json({ ok: true }, 202);
}
