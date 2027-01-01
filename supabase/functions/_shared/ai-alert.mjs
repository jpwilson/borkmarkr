// Says out loud when the AI is down.
//
// Every AI feature falls back quietly when a model call fails, which is right
// for the person saving a link and wrong for the person running the app: the
// OpenRouter key expired on 6 December 2026 and nobody knew for three weeks.
// So a failure that will not mend itself (a key, credit, model or settings
// problem, or an answer cut off by our own token limit) emails the owner
// through `notify`, which sends at most one a day for each cause.
//
// It runs in the background and never throws: an alert must not slow or break
// the request that noticed the problem. No link, title or user goes in it.

const SEND_TIMEOUT_MS = 5_000;

const HTTP_CAUSES = {
  400: "bad-request",
  401: "key",
  402: "credit",
  403: "key",
  404: "model",
};

/** The lasting cause behind an HTTP status, or null for a passing one (429, 5xx). */
export const causeOf = (status) => HTTP_CAUSES[status] ?? null;

/** Tell the owner. `cause` null does nothing. */
export function alertAIDown({ feature, cause, status = null }, env = (name) => Deno.env.get(name)) {
  if (!cause) return null;
  return tellOwner({ kind: "ai_down", feature, cause, status }, env);
}

/** Hand `notify` something the owner should know, without waiting for it. */
export function tellOwner(body, env = (name) => Deno.env.get(name)) {
  const sending = post(body, env);
  globalThis.EdgeRuntime?.waitUntil?.(sending);
  return sending;
}

async function post(body, env) {
  try {
    const base = env("SUPABASE_URL"), token = env("NOTIFY_TOKEN");
    if (!base || !token) {
      console.error("owner alert not sent: SUPABASE_URL or NOTIFY_TOKEN missing");
      return false;
    }
    const response = await fetch(`${base}/functions/v1/notify`, {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-notify-token": token },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(SEND_TIMEOUT_MS),
    });
    if (!response.ok) console.error("owner alert refused", response.status);
    return response.ok;
  } catch (error) {
    console.error("owner alert failed", error instanceof Error ? error.message : error);
    return false;
  }
}

const WHAT_TO_DO = {
  key: "OpenRouter refused the API key: it has expired, been deleted or been disabled.\n\nFix: make a new key with no expiry at https://openrouter.ai/settings/keys, then replace OPENROUTER_API_KEY at https://supabase.com/dashboard/project/pcjuxnhqxyfvgagnblzv/functions/secrets",
  credit: "OpenRouter says the account or the key is out of credit.\n\nFix: top up at https://openrouter.ai/settings/credits, and check the key's own limit at https://openrouter.ai/settings/keys",
  model: "OpenRouter can't find the model. It may have been retired.\n\nFix: change MODEL in supabase/functions/_shared/openrouter.ts (or IMAGE_MODEL in clay.ts) and deploy.",
  "bad-request": "OpenRouter rejected the request itself, usually a setting the model no longer accepts.\n\nFix: look at the function's log in Supabase for the exact message.",
  "cut-off": "The model ran out of room before it finished its answer.\n\nFix: raise THINKING_ROOM in supabase/functions/_shared/openrouter.ts and deploy.",
};

/** The email. The subject and text depend only on the cause, the feature and
 *  the status, so nothing a caller sends can write its own message. */
export function aiDownMail(body) {
  const cause = Object.hasOwn(WHAT_TO_DO, body?.cause) ? body.cause : null;
  if (!cause) return null;
  const feature = /^[a-z-]{1,30}$/.test(body.feature ?? "") ? body.feature : "unknown";
  const status = Number.isInteger(body.status) ? ` (error ${body.status})` : "";
  return {
    cause,
    subject: `🔴 Bookmarker's AI is failing: ${cause}`,
    text: `An AI request in Bookmarker just failed${status}. First noticed in: ${feature}.\n\n${WHAT_TO_DO[cause]}\n\nUntil it's fixed, saves still work but may not be sorted, and nobody using the app is told.\n\nYou'll get at most one of these a day for each cause.\n\n— the notify function`,
  };
}
