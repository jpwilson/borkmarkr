// Shared OpenRouter caller. The key lives in the function environment —
// never in the iOS binary. Model is Claude Sonnet 5.6, the owner's choice.
//
// Every call is traced to Langfuse under the feature that made it, which is
// why `feature` comes first and is required (see langfuse.ts). Without the
// LANGFUSE_* keys the tracing is a no-op.

import { alertAIDown, causeOf } from "./ai-alert.mjs";
import { Generation } from "./langfuse.ts";

export const MODEL = "anthropic/claude-sonnet-5.6";

// Sonnet 5.6 always thinks before it answers, and its thinking counts towards
// max_tokens. Low effort keeps it short and quick; this is the room it gets on
// top of what the caller allows for the answer. It is a ceiling, not a cost:
// only tokens actually used are billed.
const EFFORT = "low";
const THINKING_ROOM = 2_000;

export async function completeJSON(
  feature: string,
  system: string,
  user: string,
  answerTokens = 700,
): Promise<unknown | null> {
  const apiKey = Deno.env.get("OPENROUTER_API_KEY");
  if (!apiKey) {
    console.error("OPENROUTER_API_KEY is not set");
    alertAIDown({ feature, cause: "key" });
    return null;
  }

  const messages = [
    { role: "system", content: `${system}\n\nReply with a single JSON object only.` },
    { role: "user", content: user },
  ];
  const maxTokens = answerTokens + THINKING_ROOM;
  const generation = new Generation(feature, MODEL, messages, { effort: EFFORT, max_tokens: maxTokens });
  try {
    const response = await fetch("https://openrouter.ai/api/v1/chat/completions", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${apiKey}`,
        "Content-Type": "application/json",
        "HTTP-Referer": "https://bookmarker.lol/",
        "X-Title": "bookmarker",
      },
      body: JSON.stringify({
        model: MODEL,
        reasoning: { effort: EFFORT, exclude: true },
        max_tokens: maxTokens,
        response_format: { type: "json_object" },
        // Labels for OpenRouter's PostHog broadcast. Never who asked.
        trace: { trace_name: feature, generation_name: feature, app: "bookmarker" },
        messages,
      }),
    });

    if (!response.ok) {
      const detail = await response.text();
      console.error("openrouter", response.status, detail);
      generation.error = `openrouter ${response.status}: ${detail.slice(0, 300)}`;
      alertAIDown({ feature, cause: causeOf(response.status), status: response.status });
      return null;
    }

    const payload = await response.json();
    generation.usage = payload?.usage;
    // "length" here is the usual reason a reply won't parse: maxTokens ran out.
    const finish = payload?.choices?.[0]?.finish_reason ?? "unknown";
    if (finish === "length") {
      console.error("openrouter answer cut off", feature, maxTokens);
      alertAIDown({ feature, cause: "cut-off" });
    }
    const text = payload?.choices?.[0]?.message?.content;
    generation.output = text;
    if (typeof text !== "string" || text.trim().length === 0) {
      generation.error = `empty reply (finish_reason ${finish})`;
      return null;
    }

    const cleaned = text.replace(/^```json\s*/i, "").replace(/```$/i, "").trim();
    try {
      return JSON.parse(cleaned);
    } catch {
      // Models still sometimes wrap the object in a sentence despite
      // `response_format`. Take the outermost braces before giving up.
      const first = cleaned.indexOf("{"), last = cleaned.lastIndexOf("}");
      if (first >= 0 && last > first) {
        try { return JSON.parse(cleaned.slice(first, last + 1)); } catch { /* fall through */ }
      }
      console.error("openrouter json parse failed", cleaned.slice(0, 120));
      generation.error = `reply was not JSON (finish_reason ${finish})`;
      return null;
    }
  } catch (error) {
    // A network failure still reaches the caller exactly as it always has.
    generation.error = error instanceof Error ? error.message : String(error);
    throw error;
  } finally {
    generation.end();
  }
}

// The web app calls these from bookmarker.lol, so the browser's preflight
// must be answered. The quota check gates the real call, not the gateway:
// its JWT check lets the public publishable key through.
export const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json",
      "Access-Control-Allow-Origin": "*",
      "Access-Control-Allow-Headers": "authorization, apikey, content-type",
    },
  });

export async function consumeQuota(authorization: string, dailyLimit: number): Promise<boolean> {
  try {
    const allowed = await fetch(
      `${Deno.env.get("SUPABASE_URL")}/rest/v1/rpc/ai_quota_consume`,
      {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          apikey: Deno.env.get("SUPABASE_ANON_KEY") ?? "",
          Authorization: authorization,
        },
        body: JSON.stringify({ daily_limit: dailyLimit }),
      },
    );
    return allowed.ok && (await allowed.json()) === true;
  } catch (error) {
    console.error("quota check failed", error);
    return false;
  }
}

// `consumeQuota` for the share sheet, which asks with the app's share key
// (`x-share-key`, migration 0018) once the token it borrows has run out. The
// same counter, charged to the key's owner. Only the service role may spend a
// key, so this holds it, the way topic-art's Backend does. Anything but 64
// lowercase hex characters is refused without asking.
export async function consumeSharedQuota(key: string, dailyLimit: number): Promise<boolean> {
  if (!/^[0-9a-f]{64}$/.test(key)) return false;
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!serviceKey) {
    console.error("SUPABASE_SERVICE_ROLE_KEY is not set");
    return false;
  }
  try {
    const allowed = await fetch(
      `${Deno.env.get("SUPABASE_URL")}/rest/v1/rpc/ai_quota_consume_shared`,
      {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          apikey: serviceKey,
          Authorization: `Bearer ${serviceKey}`,
        },
        body: JSON.stringify({ p_key: key, daily_limit: dailyLimit }),
      },
    );
    return allowed.ok && (await allowed.json()) === true;
  } catch (error) {
    console.error("shared quota check failed", error);
    return false;
  }
}
