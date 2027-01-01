// bookmarker — email JP when something happens that a person should see:
// someone joins the beta / reserves the founders price, or sends feedback
// from the Help tab, or makes an account. A new account also gets one welcome
// email, an hour later (Resend holds it). Fired by database triggers (pg_net) on beta_signups,
// feedback and auth.users (0022), authenticated by a shared token rather than a JWT because
// Postgres is the caller. The token lives in NOTIFY_TOKEN (and in Vault for
// the trigger side) — never in code. Sends through Resend.

import { aiDownMail } from "../_shared/ai-alert.mjs";
import { appleDownMail } from "../_shared/apple-alert.mjs";
import { WELCOME_HTML, WELCOME_SUBJECT, WELCOME_TEXT } from "./welcome.ts";

const TO = "jeanpaulwilson@gmail.com";
const FROM = "bookmarker <hello@bookmarker.lol>";

interface Body {
  kind?: string;
  // signup
  email?: string;
  source?: string;
  // account
  provider?: string;
  // feedback
  feedback_kind?: string;
  message?: string;
  contact?: string | null;
  user_id?: string | null;
  context?: string | null;
  at?: string;
  // ai_down (_shared/ai-alert.mjs), apple_down (_shared/apple-alert.mjs)
  feature?: string;
  cause?: string;
  status?: number | null;
}

const str = (v: unknown, max: number): string => (typeof v === "string" ? v : "").slice(0, max);

function signupMail(b: Body) {
  const email = str(b.email, 200) || "?";
  const source = str(b.source, 60) || "?";
  const label = source === "lifetime30" ? "💰 LIFETIME ($109 reserved)" : `📥 ${source}`;
  return {
    subject: `${label} — ${email}`,
    text: `New signup on bookmarker.lol\n\nEmail:  ${email}\nSource: ${source}\nWhen:   ${b.at ?? new Date().toISOString()}\n\n— the notify function`,
  };
}

function feedbackMail(b: Body) {
  const kind = str(b.feedback_kind, 20) || "other";
  const icon = kind === "problem" ? "🐛" : kind === "idea" ? "💡" : "💬";
  const contact = str(b.contact, 200);
  const uid = str(b.user_id, 40);
  const from = contact || (uid ? `user ${uid.slice(0, 8)}…` : "anonymous");
  return {
    subject: `${icon} ${kind} — ${from}`,
    text: [
      `Feedback from the web app (${kind})`,
      ``,
      str(b.message, 2000),
      ``,
      `From:  ${contact || "(no contact)"}${uid ? `  · user ${uid}` : ""}`,
      `Where: ${str(b.context, 160) || "?"}`,
      `When:  ${b.at ?? new Date().toISOString()}`,
      ``,
      `— the notify function`,
    ].join("\n"),
    reply_to: contact || undefined,
  };
}

interface Mail {
  to: string[];
  subject: string;
  text: string;
  html?: string;
  reply_to?: string;
  scheduled_at?: string;
}

const WELCOME_DELAY_MS = 60 * 60 * 1000;

/** The two mails a new account causes: a note to JP now, a welcome in an hour. */
function accountMails(b: Body): { alert: Mail; welcome: Mail } | null {
  const email = str(b.email, 200);
  if (!/^[^\s@,;<>]+@[^\s@,;<>]+\.[^\s@,;<>]+$/.test(email)) return null;
  const how = b.provider === "google" ? "Google" : b.provider === "email" ? "email code" : str(b.provider, 20) || "?";
  return {
    alert: {
      to: [TO],
      subject: `🎉 New account — ${email}`,
      text: `Someone made a bookmarker account.\n\nEmail: ${email}\nHow:   ${how}\nWhen:  ${b.at ?? new Date().toISOString()}\n\nThe welcome email goes to them in about an hour. Reply to this to write to them yourself.\n\n— the notify function`,
      reply_to: email,
    },
    welcome: {
      to: [email],
      subject: WELCOME_SUBJECT,
      text: WELCOME_TEXT,
      html: WELCOME_HTML,
      reply_to: "hello@bookmarker.lol",
      scheduled_at: new Date(Date.now() + WELCOME_DELAY_MS).toISOString(),
    },
  };
}

/** `once` is a Resend idempotency key: the same key never sends twice in 24 h. */
async function send(key: string, mail: Mail, once?: string): Promise<boolean> {
  try {
    const r = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json", ...(once ? { "Idempotency-Key": once } : {}) },
      body: JSON.stringify({ from: FROM, ...mail }),
    });
    const out = await r.text();
    if (r.ok || (once && r.status === 409)) return true;   // 409: already sent
    console.error("resend", r.status, out.slice(0, 300));
  } catch (e) {
    console.error("resend unreachable", String(e).slice(0, 200));
  }
  return false;
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method !== "POST") return new Response("POST only", { status: 405 });
  const token = Deno.env.get("NOTIFY_TOKEN");
  if (!token) return new Response(JSON.stringify({ error: "no token" }), { status: 500 });
  if (req.headers.get("x-notify-token") !== token) return new Response("no", { status: 401 });

  const key = Deno.env.get("RESEND_API_KEY");
  if (!key) return new Response(JSON.stringify({ error: "no key" }), { status: 500 });

  let body: Body;
  try { body = await req.json(); } catch { return new Response("bad json", { status: 400 }); }
  let ok: boolean;
  if (body.kind === "account") {
    const mails = accountMails(body);
    const id = str(body.user_id, 40);
    if (!mails || !id) return new Response("bad account", { status: 400 });
    // Together, so a problem with one never holds back the other.
    const sent = await Promise.all([send(key, mails.alert, `account-alert/${id}`), send(key, mails.welcome, `welcome/${id}`)]);
    ok = sent.every(Boolean);
  } else if (body.kind === "ai_down") {
    const mail = aiDownMail(body);
    if (!mail) return new Response("bad alert", { status: 400 });
    // One a day for each cause, however many people hit it.
    const day = new Date().toISOString().slice(0, 10);
    ok = await send(key, { to: [TO], subject: mail.subject, text: mail.text }, `ai-down/${mail.cause}/${day}`);
  } else if (body.kind === "apple_down") {
    const mail = appleDownMail(body);
    if (!mail) return new Response("bad alert", { status: 400 });
    const day = new Date().toISOString().slice(0, 10);
    ok = await send(key, { to: [TO], subject: mail.subject, text: mail.text }, `apple-down/${mail.cause}/${day}`);
  } else {
    const mail = body.kind === "feedback" ? feedbackMail(body) : signupMail(body);
    ok = await send(key, { to: [TO], ...mail });
  }
  if (!ok) return new Response(JSON.stringify({ error: "resend failed" }), { status: 502 });
  return new Response(JSON.stringify({ ok: true }), { headers: { "Content-Type": "application/json" } });
});
