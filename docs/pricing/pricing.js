"use strict";
/* The three prices. The App Store holds the real ones (App/ProStore.swift asks
   for them); these are what it charges in the US. Change both together. */
const PLANS = {
  monthly: { price: "$4.99", period: "a month", note: "Billed every month." },
  yearly: { price: "$29.99", period: "a year", note: "$2.50 a month. About half the price of monthly." },
  lifetime: { price: "$109", period: "once", note: "Pay once. Nothing to renew." },
};
const $ = (id) => document.getElementById(id);
const query = new URLSearchParams(location.search);
/* Where the visit came from: app-you, app-milestone (1.5.1 and older), web-you… */
const from = (query.get("from") || "").toLowerCase().replace(/[^a-z0-9-]/g, "").slice(0, 27) || "web";
function track(name, props) { try { window.posthog?.capture?.(name, props); } catch { /* never breaks the page */ } }

function show(plan) {
  const p = PLANS[plan];
  $("price").textContent = p.price;
  $("period").textContent = p.period;
  $("note").textContent = p.note;
  document.querySelector(`.p-seg input[value="${plan}"]`).checked = true;
}
for (const input of document.querySelectorAll(".p-seg input")) {
  input.addEventListener("change", () => { show(input.value); track("pro_plan_chosen", { plan: input.value, from }); });
}
const wanted = (query.get("plan") || "").toLowerCase();
if (Object.hasOwn(PLANS, wanted)) show(wanted);

/* Pro is bought in the iPhone app. On an iPhone or iPad the button goes there;
   anywhere else it is a code to scan. An iPad calls itself a Mac. */
const ios = /iPhone|iPad|iPod/.test(navigator.userAgent) || (/Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints > 1);
$("pro-cta").hidden = !ios;
$("scan").hidden = ios;
$("pro-cta").addEventListener("click", () => track("pro_store_opened", { plan: document.querySelector(".p-seg input:checked").value, from }));

/* Signed in on the web: say what this account already has. */
PricingAccount.plan({ Plan, url: SUPABASE_URL, key: ANON_KEY, storage: localStorage, fetch: (...a) => fetch(...a) })
  .then((plan) => {
    const has = PricingAccount.answer(Plan, plan);
    if (!has) return;
    const box = $("status");
    box.textContent = has.line;
    if (has.manage) {
      const a = Object.assign(document.createElement("a"), { href: has.manage, textContent: "Manage" });
      box.append(" ", a);
    }
    box.hidden = false;
    $("free-cta").textContent = "Open your library";
    $("free-cta").href = "/";
    if (!has.buys) $("pro-cta").hidden = $("scan").hidden = true;
  })
  .catch(() => { /* storage blocked, say: the page is complete without it */ });
