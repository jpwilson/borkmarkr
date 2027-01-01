"use strict";
/* The one signed-in line on the pricing page: what this account already has.
   It reads the web app's own session (bm.session) and asks the server the same
   question the web app does (my_plan, through /plan.js). Signed out, or when
   nothing is known, the page stays as it is. */
(function (root) {
  const SESSION = "bm.session";

  /** The session in the web app's storage, refreshed if it has run out. Same
      rules as docs/palace/palace-data.js: refresh tokens work once, so a new
      session is written straight back in the app's shape; if another tab got
      there first, use its session; and never sign anyone out from here. */
  async function freshSession({ url, key, storage, fetch, now = Date.now }) {
    const read = () => {
      try {
        const s = JSON.parse(storage.getItem(SESSION) || "null");
        return s && s.access_token && s.refresh_token && s.user_id ? s : null;
      } catch { return null; }
    };
    const good = (s) => s && now() < s.expires_at - 60_000;
    const s = read();
    if (!s || good(s)) return s;
    try {
      const r = await fetch(`${url}/auth/v1/token?grant_type=refresh_token`, {
        method: "POST", headers: { apikey: key, "Content-Type": "application/json" },
        body: JSON.stringify({ refresh_token: s.refresh_token }),
      });
      if (r.ok) {
        const d = await r.json();
        const next = {
          access_token: d.access_token, refresh_token: d.refresh_token,
          expires_at: now() + (d.expires_in ?? 3600) * 1000,
          user_id: d.user?.id ?? s.user_id, email: d.user?.email ?? s.email,
        };
        // Signed out in another tab while we asked: leave it signed out.
        if (!read()) return null;
        storage.setItem(SESSION, JSON.stringify(next));
        return next;
      }
    } catch { /* offline: fall through */ }
    const other = read();
    return good(other) && other.refresh_token !== s.refresh_token ? other : null;
  }

  /** What the page should say, or null to leave it alone:
      { line, manage, buys } where `buys` is false when there is nothing to buy. */
  function answer(Plan, plan, now = Date.now()) {
    if (!plan) return null;
    return {
      line: Plan.sentence(plan, now),
      manage: plan.reason === "purchase" && plan.plan !== "lifetime" ? Plan.MANAGE_URL : null,
      buys: !plan.unlimited,
    };
  }

  /** The plan for whoever is signed in: the server's answer, else the last one
      this browser kept for them, else null. */
  async function plan({ Plan, url, key, storage, fetch, now = Date.now }) {
    let owner = null, session = null;
    try { owner = JSON.parse(storage.getItem(SESSION) || "null")?.user_id || null; } catch { /* signed out */ }
    if (!owner) return null;
    const store = new Plan.PlanStore({
      session: () => ({ user_id: owner }),
      request: async (path, { method, body }) => {
        session ||= await freshSession({ url, key, storage, fetch, now });
        if (!session || session.user_id !== owner) throw new Error("no session");
        const r = await fetch(url + path, {
          method, headers: { apikey: key, Authorization: `Bearer ${session.access_token}`, "Content-Type": "application/json" },
          body: JSON.stringify(body),
        });
        if (!r.ok) throw Object.assign(new Error(`my_plan ${r.status}`), { status: r.status });
        return r.json();
      },
      read: (k) => storage.getItem(k), write: (k, v) => storage.setItem(k, v), remove: (k) => storage.removeItem(k), clock: now,
    });
    await store.refresh({ force: true });
    return store.current();
  }

  root.PricingAccount = Object.freeze({ freshSession, answer, plan });
})(globalThis);
