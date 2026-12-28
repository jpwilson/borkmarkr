"use strict";
/* Reads what a saved post says from the network (DESIGN.md section 7), in this
   order: X's public oEmbed from the browser (X posts only; its HTML is read as
   text and never inserted), then the existing `preview` function. The answer
   is a patch for the row that never replaces a stored value with a shorter or
   empty one, except that a longer text may complete a stored one that was cut
   short. Writing it is the caller's job (EnrichmentQueue in docs/enrichment.js). */
const PostReader = (() => {
  const PC = typeof PostContent !== "undefined" ? PostContent
    : (typeof require === "function" ? require("./post-content.js").PostContent : null);
  const OEMBED = "https://publish.x.com/oembed";
  const OEMBED_TIMEOUT_MS = 4000;
  const MAX_TEXT = 4000;
  const JUNK = /^(log in to|sign in to|join instagram|see instagram photos|create an account|javascript is not available|something went wrong)/i;

  /* What a save holds before its page is read: the link's own host as its
     author, or the name TikTok gives every page. Ours to replace. */
  const TIKTOK_HOST = /^([a-z]+\.)?tiktok\.com$/i;
  const PAGE_NAME = /^TikTok - Make Your Day$/i;

  const isXPost = (url) => {
    try {
      const u = new URL(url);
      return /^(www\.|mobile\.)?(x|twitter)\.com$/.test(u.hostname) && /\/status(?:es)?\/\d+/.test(u.pathname);
    } catch { return false; }
  };
  const stopsSession = (e) => e?.status === 401 || e?.status === 429;

  /* X's oEmbed for one post, or null on any failure (down, 404, slow, odd). */
  async function oembed(url, { fetch: f = globalThis.fetch, signal, base, timeoutMs = OEMBED_TIMEOUT_MS } = {}) {
    if (!f || !isXPost(url)) return null;
    const root = base || globalThis.BM_OEMBED_BASE || OEMBED;
    const abort = new AbortController();
    const timer = setTimeout(() => abort.abort(), timeoutMs);
    const onAbort = () => abort.abort();
    signal?.addEventListener?.("abort", onAbort, { once: true });
    try {
      const res = await f(`${root}?url=${encodeURIComponent(url)}&omit_script=1&dnt=true`,
        { method: "GET", credentials: "omit", signal: abort.signal });
      if (!res || !res.ok) return null;
      return PC.parseXOEmbed(await res.json());
    } catch { return null; }
    finally { clearTimeout(timer); signal?.removeEventListener?.("abort", onAbort); }
  }

  const text = (s) => {
    const t = String(s ?? "").replace(/\r\n?/g, "\n").trim();
    return t && t.length >= 6 && !JUNK.test(t) ? t.slice(0, MAX_TEXT) : "";
  };

  /* One patch from the two answers, against what the row already holds. */
  function merge(row, ox, pv, { fallbackTitle = null } = {}) {
    const patch = {};
    pv = pv && typeof pv === "object" ? pv : {};

    // Words: oEmbed's first; the preview's description when it is the longer
    // whole of oEmbed's cut text (or oEmbed had none).
    let next = text(ox?.words);
    const desc = text(pv.description);
    if (!next || (desc && PC.completes(next, desc))) next = desc || next;
    const stored = String(row.body_text ?? "").trim();
    if (next && (!stored ? true : PC.completes(stored, next))) patch.body_text = next;

    // Picture: fill an empty one; a post's own picture beats an avatar; an
    // avatar never replaces a picture; a new picture refreshes an old one
    // (signed CDN links expire).
    const img = typeof pv.image_url === "string" ? pv.image_url.trim() : "";
    const had = String(row.image_url ?? "").trim();
    if (img && img !== had && (!had || !PC.isAvatar(img))) patch.image_url = img;

    // Author: only where none is stored, or only TikTok's host (the RPC keeps any other).
    const by = String(row.author ?? "").trim();
    if (!by || TIKTOK_HOST.test(by)) {
      const name = ox?.name || (pv.author && !PC.isSiteName(pv.author) ? String(pv.author).trim() : "");
      const handle = ox?.handle || (pv.author_handle ? String(pv.author_handle).replace(/^@/, "") : "");
      const who = name && handle ? `${name} (@${handle})` : name || (handle ? "@" + handle : "");
      if (who) patch.author = who;
    }

    // Title: only an empty one or the one made from the address, never a
    // title the person typed.
    const title = String(row.title ?? "").trim();
    if (row.title_edited !== true && (!title || title === fallbackTitle || PAGE_NAME.test(title))) {
      const t = (typeof pv.title === "string" && pv.title.trim()) || (ox?.name ? `${ox.name} on X` : "");
      if (t && t !== title) patch.title = PC.decode(t).trim();
    }

    const secs = Number(pv.duration_seconds);
    if (!(Number(row.duration_seconds) > 0) && secs > 0) patch.duration_seconds = Math.round(secs);

    // What a newer server may add: passed through when present, never required.
    for (const k of ["avatar_url", "posted_at", "author_handle"])
      if (typeof pv[k] === "string" && pv[k].trim() && !String(row[k] ?? "").trim()) patch[k] = pv[k].trim();
    if (pv.quoted && typeof pv.quoted === "object") patch.quoted = pv.quoted;
    if (typeof pv.truncated === "boolean") patch.truncated = pv.truncated;
    else if (ox && patch.body_text === ox.words) patch.truncated = ox.truncated;

    return Object.keys(patch).length ? patch : null;
  }

  /* read(row, { preview, skipPreview, fetch, signal, oembedBase, fallbackTitle }) → patch | null.
     skipPreview: true reads X's oEmbed alone (the free path when the
     background queue's daily budget is spent); no preview call is made.
     `preview(url)` calls the existing preview function and resolves to its JSON
     (or throws an Error with .status). A 401 or 429 from it is thrown on, so
     the queue can stop for the session; any other preview failure is thrown
     only when oEmbed gave nothing either. */
  async function read(row, opts = {}) {
    if (!row?.url) return null;
    const ox = await oembed(row.url, { fetch: opts.fetch, signal: opts.signal, base: opts.oembedBase });
    let pv = null;
    if (opts.preview && opts.skipPreview !== true) {
      try { pv = await opts.preview(row.url); }
      catch (e) { if (stopsSession(e) || !ox) throw e; }
    }
    return merge(row, ox, pv, { fallbackTitle: opts.fallbackTitle ?? null });
  }

  return { read, oembed, merge, isXPost, stopsSession };
})();
if (typeof module === "object" && module.exports) module.exports = { PostReader };
