"use strict";
/* What the signed-in account is allowed, and what to say about it.

   The server decides (public.my_plan, one RPC) and this only reads the
   answer: whether the library is unlimited, and if not, which bookmarks are
   live. A bookmark outside that list is "waiting": saved, backed up, openable
   and deletable, but not counted as part of the library yet. Nothing here is
   a lock, and no save is ever refused.

   Any failure to read the plan (the function is not deployed, offline, a
   garbled answer) keeps the last plan this browser knew for this account, or
   unlimited when it never knew one. So until the server limits anybody, this
   file changes nothing.

   Used by index.html and /pricing/. No DOM; Scripts/test_plan.mjs runs it in node. */
(function (root) {
  const KEY = "bm.plan";
  const MISSING_FOR = 30 * 60_000;    // a server without my_plan is not asked again for this long
  const UNLIMITED_FOR = 5 * 60_000;   // an unlimited plan is not re-read on every 30-second pull
  const MANAGE_URL = "https://apps.apple.com/account/subscriptions";
  const NONE = new Set();

  const plural = (n, w) => `${n} ${w}${n === 1 ? "" : "s"}`;
  const text = (v) => (typeof v === "string" && v ? v : null);

  /** my_plan()'s JSON, checked; null when it cannot be trusted. */
  function parse(d) {
    if (!d || typeof d !== "object" || Array.isArray(d) || typeof d.unlimited !== "boolean") return null;
    if (!d.unlimited && !(Number.isInteger(d.limit) && d.limit >= 0
      && Array.isArray(d.live_ids) && d.live_ids.every((id) => typeof id === "string"))) return null;
    return {
      unlimited: d.unlimited, reason: text(d.reason),
      limit: d.unlimited ? null : d.limit, live_ids: d.unlimited ? null : d.live_ids,
      waiting: Number.isInteger(d.waiting) && d.waiting > 0 ? d.waiting : 0,
      plan: text(d.plan), expires_at: text(d.expires_at),
      auto_renew: typeof d.auto_renew === "boolean" ? d.auto_renew : null,
      sales_on: d.sales_on === true,
    };
  }

  /** The ids in `rows` that are waiting. `rows` is everything this browser
      holds, deleted rows too: a live id that is deleted here has given up its
      place, while one this browser has not loaded yet still holds it.
      The server's list stands. What it has not heard of yet, a save made a
      moment ago or the room a delete just left, is settled the way the server
      will settle it: free places go in order of arrival, newest last. */
  function waitingIDs(plan, rows) {
    if (!plan || plan.unlimited) return NONE;
    const live = new Set(plan.live_ids), rest = [];
    let held = live.size;
    for (const r of rows) {
      if (r.deleted_at) { if (live.has(r.id)) held--; } else if (!live.has(r.id)) rest.push(r);
    }
    if (!rest.length) return NONE;
    const room = Math.max(0, plan.limit - held);
    if (room) {
      const at = (r) => Date.parse(r.arrived_at || "") || Infinity;
      rest.sort((a, b) => (at(a) === at(b) ? 0 : at(a) - at(b)) || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
    }
    return new Set(rest.slice(room).map((r) => r.id));
  }

  /** How many of `adding` new bookmarks would wait, with `liveCount` live now. */
  function wouldWait(plan, liveCount, adding) {
    if (!plan || plan.unlimited) return 0;
    return Math.max(0, adding - Math.max(0, plan.limit - liveCount));
  }

  /** The Library's row while anything waits, or null. */
  function notice(plan, waiting) {
    if (!plan || plan.unlimited || !waiting) return null;
    return {
      title: `${plural(waiting, "bookmark")} waiting`,
      line: plan.sales_on ? `Your ${plan.limit} are full. Go Pro or make room.` : `Your ${plan.limit} are full. Delete some to make room.`,
      href: plan.sales_on ? "/pricing/?from=web-limit" : null, go: "See plans",
    };
  }

  const NAME = { monthly: "Monthly", yearly: "Yearly", lifetime: "Lifetime" };
  const day = (iso) => {
    const d = new Date(iso);
    return Number.isNaN(+d) ? "" : d.toLocaleDateString(undefined, { day: "numeric", month: "short", year: "numeric" });
  };
  /** "Yearly. Renews 3 Feb 2027." */
  function purchaseLine(plan, now = Date.now()) {
    if (plan.plan === "lifetime") return "Lifetime. Nothing to renew.";
    const name = NAME[plan.plan] ? NAME[plan.plan] + ". " : "", on = plan.expires_at && day(plan.expires_at);
    if (!on) return name.trim() || "Unlimited bookmarks.";
    if (Date.parse(plan.expires_at) < now) return `${name}Was due ${on}. Check your payment details with Apple.`;
    return `${name}${plan.auto_renew === true ? "Renews" : plan.auto_renew === false ? "Ends" : "Paid until"} ${on}.`;
  }

  /** The You page's plan row: { title, line, note, href, go }, or null to keep
      the row the page already has. New rows wait for `sales_on`, except that
      someone who has paid always sees what they paid for. */
  function youRow(plan, { live = 0, waiting = 0 } = {}, now = Date.now()) {
    if (!plan) return null;
    if (plan.unlimited && plan.reason === "purchase") {
      const sub = plan.plan !== "lifetime";
      return { title: "bookmarker Pro", line: purchaseLine(plan, now),
        note: sub ? "To change or cancel on your iPhone: Settings, your name, Subscriptions." : null,
        href: sub ? MANAGE_URL : null, go: "Manage" };
    }
    if (!plan.sales_on) return null;
    if (plan.unlimited) {
      return { title: "Your plan", note: null, href: null, go: "",
        line: plan.reason === "early" ? "Unlimited, free, because you were early." : "Free, with no limit on bookmarks right now." };
    }
    return { title: "Free plan", note: null, href: "/pricing/?from=web-you", go: "See plans",
      line: `${live} of ${plan.limit} bookmarks${waiting ? ` · ${waiting} waiting` : ""}` };
  }

  /** The same answer as one sentence, for /pricing/. */
  function sentence(plan, now = Date.now()) {
    if (!plan) return "";
    if (plan.unlimited) {
      if (plan.reason === "purchase") return `You have bookmarker Pro. ${purchaseLine(plan, now)}`;
      return plan.reason === "early" ? "Your account is unlimited, free, because you were early. There is nothing to buy."
        : "Your account has no limit right now. There is nothing to buy.";
    }
    return `You're on the free plan: ${plan.live_ids.length} of ${plan.limit} bookmarks${plan.waiting ? `, ${plan.waiting} waiting` : ""}.`;
  }

  /* The last answer, per account, in this browser. */
  class PlanStore {
    constructor({ session, request, read, write, remove, clock = Date.now }) {
      Object.assign(this, { session, request, read, write, remove, clock });
      this.forget({ keep: true });
    }
    /** Nothing in memory; and, on sign-out, nothing stored either. */
    forget({ keep = false } = {}) {
      this.owner = null; this.plan = null; this.at = 0; this.missingUntil = 0;
      if (!keep) this.remove(KEY);
    }
    /** The plan for whoever is signed in, or null (which means: no limit). */
    current() {
      const owner = this.session()?.user_id || null;
      if (owner !== this.owner) {
        this.forget({ keep: true }); this.owner = owner;
        if (owner) try {
          const saved = JSON.parse(this.read(KEY) || "null");
          if (saved?.owner === owner) this.plan = parse(saved.plan);
        } catch { /* no plan kept */ }
      }
      return this.plan;
    }
    /** Ask the server. True when the answer changed. Never throws. Calls made
        while one is on its way share it, and it asks once more at the end, so
        the last answer is never older than the last change. */
    refresh({ force = false } = {}) {
      const before = this.current(), owner = this.owner, now = this.clock();
      if (!owner || now < this.missingUntil) return Promise.resolve(false);
      if (!force && before?.unlimited && now - this.at < UNLIMITED_FOR) return Promise.resolve(false);
      if (this.running?.owner === owner) { this.running.again = true; return this.running.done; }
      const run = this.running = { owner, again: false };
      run.done = (async () => {
        let changed = false;
        do {
          run.again = false;
          changed = (await this.ask(owner)) || changed;
        } while (run.again && this.clock() >= this.missingUntil);
        if (this.running === run) this.running = null;
        return changed;
      })();
      return run.done;
    }
    async ask(owner) {
      let plan = null;
      try { plan = parse(await this.request("/rest/v1/rpc/my_plan", { method: "POST", body: {} })); }
      catch (e) { if (e?.status === 404 && this.owner === owner) this.missingUntil = this.clock() + MISSING_FOR; }
      if (!plan || this.session()?.user_id !== owner || this.owner !== owner) return false;
      const was = JSON.stringify(this.plan);
      this.plan = plan; this.at = this.clock();
      this.write(KEY, JSON.stringify({ owner, plan }));
      return JSON.stringify(plan) !== was;
    }
  }

  root.Plan = Object.freeze({ KEY, MANAGE_URL, parse, waitingIDs, wouldWait, notice, purchaseLine, youRow, sentence, PlanStore });
})(globalThis);
