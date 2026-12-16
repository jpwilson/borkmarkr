"use strict";
/* What a save's own post says, read from the row alone (DESIGN.md sections 3
   and 7): which face its card gets, its words, a short lead, who wrote it,
   when it was posted, and X's oEmbed answer read as text. Pure: no DOM, no
   network, no storage. A classic script in the browser (global PostContent)
   and a CommonJS module in node. Nothing here invents content; every value is
   the post's own, or "" / null. */
const PostContent = (() => {
  /* ── Text ── */
  const ENT = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " ", hellip: "…", mdash: "—",
    ndash: "–", rsquo: "’", lsquo: "‘", rdquo: "”", ldquo: "“", copy: "©", trade: "™", reg: "®" };
  const decode = (s) => String(s ?? "").replace(/&(#x([0-9a-f]+)|#(\d+)|[a-z]+);/gi, (m, body, hex, dec) => {
    try {
      if (hex) return String.fromCodePoint(parseInt(hex, 16));
      if (dec) return String.fromCodePoint(parseInt(dec, 10));
    } catch { return m; }
    const k = body.toLowerCase();
    return k in ENT ? ENT[k] : m;
  });
  /* A link X appends to a post's text: its own short links and the picture's. */
  const X_TAIL_LINK = /(?:https?:\/\/t\.co\/\S*|(?:https?:\/\/)?pic\.(?:twitter|x)\.com\/\S*)/i;
  const TRAILING_X_LINKS = new RegExp(`(?:\\s*${X_TAIL_LINK.source})+\\s*$`, "i");
  const ANY_LINK = /(?:https?:\/\/\S+|(?:www\.)\S+\.\S+|pic\.(?:twitter|x)\.com\/\S+)/gi;
  /* Text a page shows instead of the post: a sign-in wall, not words. */
  const JUNK = /^(log in to|sign in to|join instagram|see instagram photos|create an account|javascript is not available|something went wrong)/i;

  /* Line breaks kept (at most one blank line), spaces inside a line collapsed. */
  const tidy = (s) => String(s ?? "").replace(/\r\n?/g, "\n").split("\n")
    .map(l => l.replace(/[ \t ]+/g, " ").trim()).join("\n").replace(/\n{3,}/g, "\n\n").trim();
  const oneLine = (s) => String(s ?? "").replace(/\s+/g, " ").trim();
  /* A loose key for "is this the same text": letters and digits only. */
  const key = (s) => oneLine(decode(s)).toLowerCase().replace(/[^\p{L}\p{N}]+/gu, "");

  /* A stored text that X (or a page) cut short: it ends in "…" or "...", once
     X's trailing links are set aside. */
  function isTruncated(text) {
    const cut = String(text ?? "").replace(TRAILING_X_LINKS, "").trimEnd();
    return /(…|\.\.\.)$/.test(cut);
  }

  /* May `next` replace the stored text `stored`? Only when `stored` is a cut-off
     start of it. Mirrors public.bookmark_body_completes (migration 0021). */
  const norm = (t) => oneLine(decode(t).replace(/[“”„‟″]/g, '"').replace(/[‘’‚‛′]/g, "'").replace(/ /g, " ")
    .replace(/https?:\/\/\S+/gi, "<link>"));
  function completes(stored, next) {
    if (!stored || !next) return false;
    const cut = String(stored).replace(TRAILING_X_LINKS, "").replace(/\s+$/, "");
    let stem;
    if (cut.endsWith("…")) stem = cut.slice(0, -1);
    else if (cut.endsWith("...")) stem = cut.slice(0, -3);
    else return false;
    stem = norm(stem);
    // Stricter than the SQL on one point: the same cut text with X's links
    // after it is not a longer text.
    const whole = norm(String(next).replace(TRAILING_X_LINKS, ""));
    return stem.length >= 40 && whole.length > norm(cut).length && whole.startsWith(stem);
  }

  /* ── Platforms and titles ── */
  const PLATFORM_NAME = { x: "X", threads: "Threads", instagram: "Instagram", tiktok: "TikTok", youtube: "YouTube",
    shorts: "YouTube", pinterest: "Pinterest", grok: "Grok", reddit: "Reddit", facebook: "Facebook", linkedin: "LinkedIn" };
  const SITE_NAMES = new Set(["x", "x.com", "twitter", "twitter.com", "x (formerly twitter)", "instagram", "instagram.com",
    "tiktok", "tiktok.com", "youtube", "youtube.com", "shorts", "threads", "threads.net", "pinterest",
    "pinterest.com", "grok", "facebook", "reddit", "linkedin", "web", "www"]);
  const isSiteName = (a) => {
    const t = String(a ?? "").trim().toLowerCase();
    return !t || SITE_NAMES.has(t) || /^[a-z0-9-]+\.(com|net|org|co|io|lol)$/.test(t);
  };
  /* "Name (@handle) on X: words", "Name on Instagram: "words"", "Name on Threads". */
  const SITE = "(?:X(?: \\(formerly Twitter\\))?|Twitter|Instagram|Threads|TikTok)";
  const SOCIAL_TITLE = new RegExp(`^([^\\n:]{1,60}?)(?: \\(@([A-Za-z0-9_.]+)\\))? on ${SITE}(?::\\s*([\\s\\S]*))?$`, "i");
  const unquote = (s) => String(s ?? "").replace(/^[\s"“”]+|[\s"“”]+$/g, "");
  function parseTitle(raw) {
    const m = SOCIAL_TITLE.exec(decode(raw).trim());
    if (!m) return null;
    return { name: m[1].trim(), handle: m[2] || "", caption: tidy(unquote(m[3] || "")) };
  }

  function host(row) {
    try { return new URL(row?.url).hostname.replace(/^www\./, ""); } catch { return ""; }
  }

  /* The account a post's address names: x.com/name/status/…, /@name/video/…,
     instagram.com/name/reel/…. An ID is never passed off as a person. */
  const HANDLE_RESERVED_X = new Set(["i", "home", "search", "hashtag", "intent", "share", "explore", "messages", "notifications", "settings"]);
  const IG_POST_PATHS = new Set(["reel", "reels", "p", "tv"]);
  function urlHandle(url, platform) {
    let seg;
    try { seg = new URL(url).pathname.split("/").filter(Boolean); } catch { return ""; }
    if (!seg.length) return "";
    const clean = (s) => { const n = s.replace(/^@/, ""); return /^[A-Za-z0-9._-]{1,40}$/.test(n) ? n : ""; };
    switch (platform) {
      case "tiktok": case "threads": case "youtube": case "shorts":
        return seg[0].startsWith("@") ? clean(seg[0]) : "";
      case "x":
        return seg.length >= 3 && seg[1] === "status" && !HANDLE_RESERVED_X.has(seg[0].toLowerCase()) ? clean(seg[0]) : "";
      case "instagram":
        if (seg[0] === "stories" && seg.length >= 2) return clean(seg[1]);
        return seg.length >= 3 && IG_POST_PATHS.has(seg[1]) && !IG_POST_PATHS.has(seg[0]) ? clean(seg[0]) : "";
      default:
        return "";
    }
  }

  /* ── Pictures ── */
  /* X saves carry one of two pictures: the author's avatar (profile_images)
     or the post's own media. Same rules as cardShape in docs/index.html. */
  const X_MEDIA = /\/\/pbs\.twimg\.com\/(media|ext_tw_video_thumb|amplify_video_thumb|tweet_video_thumb)\//;
  const X_VIDEO = /\/\/pbs\.twimg\.com\/(amplify_video_thumb|ext_tw_video_thumb)\//;
  const isAvatar = (u) => /\/\/pbs\.twimg\.com\/profile_images\//.test(u || "");
  const PLAYABLE_KINDS = new Set(["clip", "reel", "short", "video"]);
  const isX = (row) => row?.platform === "x" || row?.platform === "threads";

  /* The post's own picture, or "" — never an avatar, and on X/Threads only
     X's media. `opts.isBad(url)` lets the page drop a picture it saw fail. */
  function picture(row, opts = {}) {
    const u = row?.image_url || "";
    if (!u || isAvatar(u) || (opts.isBad && opts.isBad(u))) return "";
    if (isX(row) && !X_MEDIA.test(u)) return "";
    return u;
  }

  /* ── The post's words ── */
  /* body_text decoded, X's trailing links removed, line breaks kept; else the
     caption a social title carries ("Name on X: "…""); else "". */
  function words(row) {
    const body = tidy(decode(row?.body_text).replace(TRAILING_X_LINKS, ""));
    if (body && !JUNK.test(body)) return body;
    const t = parseTitle(row?.title);
    if (t && t.caption && !JUNK.test(t.caption)) return t.caption;
    return "";
  }

  /* The first sentence or two, at most 140 characters, cut at a word with
     "…"; links and a trailing run of hashtags (or mentions) stripped. */
  const LEAD_MAX = 140;
  function lead(text) {
    let t = oneLine(decode(text).replace(ANY_LINK, " "));
    t = t.replace(/(?:\s*[#@][\p{L}\p{N}_]+)+\s*$/u, "").trim();
    if (!t) return "";
    const sentences = t.match(/[^.!?…]+(?:[.!?…]+["”’)]*|$)/g)?.map(s => s.trim()).filter(Boolean) || [t];
    let out = sentences[0];
    if (sentences[1] && out.length < 60 && out.length + 1 + sentences[1].length <= LEAD_MAX) out += " " + sentences[1];
    if (out.length <= LEAD_MAX) return out;
    const cut = out.slice(0, LEAD_MAX - 1);
    const at = cut.lastIndexOf(" ");
    return (at > 40 ? cut.slice(0, at) : cut).replace(/[\s,;:.\-–—]+$/, "") + "…";
  }

  /* Same text, loosely: one starts with the other's first 40 characters. */
  function overlaps(a, b) {
    const x = key(String(a ?? "").replace(/(…|\.\.\.)$/, "")), y = key(String(b ?? "").replace(/(…|\.\.\.)$/, ""));
    if (!x || !y) return false;
    const n = Math.min(40, x.length, y.length);
    return x.slice(0, n) === y.slice(0, n);
  }

  /* ── Who wrote it ── */
  function author(row) {
    let name = "", handle = "";
    const a = decode(row?.author).trim();
    let m;
    if ((m = /^(.+?)\s*\(@([A-Za-z0-9_.]+)\)$/.exec(a))) { name = m[1].trim(); handle = m[2]; }
    else if ((m = /^@([A-Za-z0-9_.]+)$/.exec(a))) handle = m[1];
    else if (a && !isSiteName(a)) name = a;
    if (row?.author_handle) handle = handle || String(row.author_handle).replace(/^@/, "");
    const t = parseTitle(row?.title);
    if (t) {
      if (!name && t.name && !/^@/.test(t.name) && !isSiteName(t.name)) name = t.name;
      if (!handle && t.handle) handle = t.handle;
      if (!handle && /^@[A-Za-z0-9_.]+$/.test(t.name)) handle = t.name.slice(1);
    }
    if (!handle) handle = urlHandle(row?.url, row?.platform);
    const avatar = row?.avatar_url || (isAvatar(row?.image_url) ? row.image_url : "") || "";
    return { name, handle, avatar };
  }

  /* ── When it was posted ── */
  const EPOCH_FLOOR = Date.UTC(2006, 0, 1);
  function postedAt(row, now = Date.now()) {
    const ok = (ms) => Number.isFinite(ms) && ms >= EPOCH_FLOOR && ms <= now + 86_400_000 ? new Date(ms) : null;
    if (row?.posted_at) {
      const d = ok(Date.parse(row.posted_at));
      if (d) return d;
    }
    let u;
    try { u = new URL(row?.url); } catch { return null; }
    const h = u.hostname.replace(/^(www\.|mobile\.)/, "");
    let m;
    try {
      if (/^(x|twitter)\.com$/.test(h) && (m = /\/status(?:es)?\/(\d{6,20})(?:\/|$)/.exec(u.pathname)))
        // IDs before November 2010 are a plain counter, not a time.
        return BigInt(m[1]) < 100_000_000_000n ? null : ok(Number((BigInt(m[1]) >> 22n) + 1288834974657n));
      if (/(^|\.)tiktok\.com$/.test(h) && (m = /\/(?:video|photo)\/(\d{10,20})(?:\/|$)/.exec(u.pathname)))
        return ok(Number(BigInt(m[1]) >> 32n) * 1000);
    } catch { return null; }
    return null;
  }

  /* ── Faces ── */
  function face(row, opts = {}) {
    const pic = picture(row, opts);
    if (pic) {
      const playable = Number(row.duration_seconds) > 0 || PLAYABLE_KINDS.has(row.kind) || X_VIDEO.test(pic);
      return playable ? "video" : "picture";
    }
    return words(row).length >= 20 ? "words" : "bare";
  }

  /* ── Titles ── */
  const GENERIC_TITLE = /^(https?:|link from |untitled|saved post$|(status|reel|post|instagram|x|tweet)$)/i;
  /* "Mira Okafor on X", "@kaylawalks on TikTok", "Post on X"; the host for a web page. */
  function byline(row) {
    const p = PLATFORM_NAME[row?.platform];
    const who = author(row);
    const name = who.name || (who.handle ? "@" + who.handle : "");
    if (p) return name ? `${name} on ${p}` : `Post on ${p}`;
    return host(row) || name || "Saved page";
  }
  /* The words-card title (DESIGN.md section 3): the person's own title if they
     typed one; else the page title if it is not just the words again (nor a
     "Name on X" stand-in); else "Name on X". */
  function titleFor(row) {
    const t = oneLine(decode(row?.title));
    if (row?.title_edited === true && t) return t;
    const own = words(row);
    const social = parseTitle(row?.title);
    const generic = !t || GENERIC_TITLE.test(t) || !!social || /^@\S+ on /.test(t);
    if (!generic && !(own && overlaps(t, own))) return t;
    return byline(row);
  }
  /* The lead for a card: "" when it would only repeat the title. */
  function leadFor(row, title = titleFor(row)) {
    const l = lead(words(row));
    if (!l) return "";
    return overlaps(l, title) ? "" : l;
  }

  /* ── X's oEmbed, read as text ── */
  /* { html: '<blockquote class="twitter-tweet"><p …>words</p>&mdash; Name (@handle) <a …>date</a></blockquote>',
       author_name, author_url } → { words, name, handle, truncated, hasMedia }, or null.
     Tags are stripped from a string; nothing is ever put into a document. */
  function parseXOEmbed(json) {
    if (!json || typeof json !== "object" || typeof json.html !== "string") return null;
    const html = json.html;
    const p = /<p\b[^>]*>([\s\S]*?)<\/p>/i.exec(html);
    const inner = p ? p[1].replace(/<(script|style)\b[\s\S]*?<\/\1\s*>/gi, "") : "";
    const raw = decode(inner.replace(/<br\s*\/?>/gi, "\n").replace(/<a\b[^>]*>([\s\S]*?)<\/a>/gi, "$1").replace(/<[^>]*>/g, ""));
    const truncated = isTruncated(raw);
    const hasMedia = /pic\.(twitter|x)\.com\//i.test(raw);
    const text = tidy(raw.replace(TRAILING_X_LINKS, ""));
    const sig = /(?:&mdash;|—)\s*([^<]*?)\s*\(@([A-Za-z0-9_]+)\)/i.exec(html.slice(p ? p.index + p[0].length : 0));
    let name = typeof json.author_name === "string" ? json.author_name.trim() : "";
    let handle = "";
    try { handle = new URL(json.author_url).pathname.split("/").filter(Boolean)[0] || ""; } catch {}
    if (sig) { name = name || decode(sig[1]).trim(); handle = handle || sig[2]; }
    if (!/^[A-Za-z0-9_]{1,30}$/.test(handle)) handle = "";
    if (!text && !name && !handle) return null;
    return { words: text, name, handle, truncated, hasMedia };
  }

  return { face, words, lead, leadFor, author, postedAt, isTruncated, titleFor, host, parseXOEmbed,
    picture, completes, isAvatar, isSiteName, byline, decode };
})();
if (typeof module === "object" && module.exports) module.exports = { PostContent };
