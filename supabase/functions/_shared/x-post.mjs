// Reading an X post from what X serves without a sign-in. Pure: no network,
// no Deno, so `preview` (Deno) and the node tests (Scripts/test_x_post.mjs)
// import the same code, the way _shared/quest-brief.mjs is shared.
//
// Two sources, both treated as "may be missing, may change without notice":
//  - the post page X serves to our User-Agent (first 64 KB): Open Graph tags,
//    article:published_time, twitter:creator, and the full text of the post in
//    <h1 class="sr-only">Name on X: "…"</h1> (seen 16 Dec 2026);
//  - cdn.syndication.twimg.com/tweet-result (undocumented): author, avatar,
//    media, created_at, the quoted post or article.
//
// buildXPreview() turns them into the `preview` response: every field the
// function has always returned, with the same meaning, plus optional
// avatar_url, author_handle, posted_at, quoted and truncated.

const ENTITIES = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " " };

export function decodeEntities(s) {
  return String(s).replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/gi, (whole, code) => {
    if (code[0] === "#") {
      const n = code[1] === "x" || code[1] === "X" ? parseInt(code.slice(2), 16) : parseInt(code.slice(1), 10);
      return Number.isFinite(n) && n > 0 && n <= 0x10ffff ? String.fromCodePoint(n) : whole;
    }
    const named = ENTITIES[code.toLowerCase()];
    return named ?? whole;
  });
}

const str = (v) => (typeof v === "string" && v.trim() ? v.trim() : null);

/* An http(s) URL, absolute against `base`, or null. */
function httpURL(raw, base) {
  if (typeof raw !== "string" || !raw.trim()) return null;
  try {
    const u = base ? new URL(raw.trim(), base) : new URL(raw.trim());
    return u.protocol === "https:" || u.protocol === "http:" ? u.href : null;
  } catch {
    return null;
  }
}

/* The post's numeric ID for an x.com / twitter.com status link, else null. */
export function statusId(url) {
  let u;
  try {
    u = url instanceof URL ? url : new URL(String(url));
  } catch {
    return null;
  }
  const host = u.hostname.toLowerCase().replace(/\.$/, "").replace(/^(www\.|mobile\.|m\.)/, "");
  if (host !== "x.com" && host !== "twitter.com") return null;
  const m = u.pathname.match(/\/status(?:es)?\/(\d{1,25})(?:\/|$)/);
  return m ? m[1] : null;
}

/* The token the syndication endpoint wants. Number(id) loses precision past
   2^53; the published embed code does exactly that, and so do we. */
export function syndicationToken(id) {
  return ((Number(id) / 1e15) * Math.PI).toString(36).replace(/(0+|\.)/g, "");
}

export function syndicationURL(id) {
  return `https://cdn.syndication.twimg.com/tweet-result?id=${encodeURIComponent(id)}&lang=en&token=${syndicationToken(id)}`;
}

/* An X snowflake ID carries its creation time; IDs before Nov 2010 do not. */
export function postedFromId(id) {
  if (typeof id !== "string" || !/^\d{12,25}$/.test(id)) return null;
  try {
    const ms = Number((BigInt(id) >> 22n) + 1288834974657n);
    const d = new Date(ms);
    return Number.isNaN(d.getTime()) || ms > Date.now() + 86400000 ? null : d.toISOString();
  } catch {
    return null;
  }
}

function iso(raw) {
  if (typeof raw !== "string" || !raw.trim()) return null;
  const t = Date.parse(raw);
  return Number.isNaN(t) ? null : new Date(t).toISOString();
}

/* Every <meta> tag's property/name → content, first one wins. Handles content
   that spans lines and either quote style. */
export function metaTags(html) {
  const out = new Map();
  for (const tag of String(html).match(/<meta\b[^>]*>/gi) ?? []) {
    const attrs = {};
    for (const a of tag.matchAll(/([a-zA-Z_:][-\w:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)')/g)) {
      attrs[a[1].toLowerCase()] = a[2] ?? a[3];
    }
    const key = (attrs.property ?? attrs.name ?? "").toLowerCase();
    if (key && typeof attrs.content === "string" && !out.has(key)) {
      const value = decodeEntities(attrs.content).trim();
      if (value) out.set(key, value);
    }
  }
  return out;
}

export const isAvatarURL = (u) => typeof u === "string" && /\/profile_images\//.test(u);

const ELLIPSIS = /(…|\.\.\.)\s*$/;
export const endsTruncated = (s) => typeof s === "string" && ELLIPSIS.test(s);

/* What the post page says. Every field may be null. */
export function parsePage(html, pageURL) {
  const empty = { title: null, name: null, handle: null, description: null, image: null, posted_at: null, text: null };
  if (typeof html !== "string" || !html) return empty;
  const m = metaTags(html);
  const title = m.get("og:title") ?? m.get("twitter:title") ?? null;
  const creator = m.get("twitter:creator");
  let handle = creator && /^@?\w{1,30}$/.test(creator) ? creator.replace(/^@/, "") : null;
  let name = null;
  const byline = title?.match(/^(.*?) \(@(\w{1,30})\) on X$/);
  if (byline) {
    name = str(byline[1]);
    handle = handle ?? byline[2];
  }

  let text = null;
  const h1 = html.match(/<h1\b[^>]*class=["'][^"']*\bsr-only\b[^"']*["'][^>]*>([\s\S]*?)<\/h1>/i);
  if (h1) {
    const raw = decodeEntities(h1[1].replace(/<[^>]+>/g, "")).trim();
    // "Name on X: "the words"" — the name can itself contain a colon, so match
    // up to the first ' on X: "' and require the closing quote.
    const quoted = raw.match(/^([\s\S]*?) on X: "([\s\S]*)"$/);
    if (quoted) {
      text = str(quoted[2]);
      name = name ?? str(quoted[1]);
    }
  }

  const image = httpURL(m.get("og:image") ?? m.get("twitter:image") ?? null, pageURL);
  return {
    title,
    name,
    handle,
    description: m.get("og:description") ?? m.get("twitter:description") ?? m.get("description") ?? null,
    image,
    posted_at: iso(m.get("article:published_time")),
    text,
  };
}

/* Syndication text without the trailing media link, cut where X says the
   readable text ends (display_text_range counts code points). */
function syndicationText(d) {
  const text = str(d?.text);
  if (!text) return null;
  const chars = Array.from(text);
  const end = Array.isArray(d.display_text_range) ? d.display_text_range[1] : null;
  const shown = Number.isInteger(end) && end > 0 && end <= chars.length ? chars.slice(0, end).join("") : text;
  return str(decodeEntities(shown));
}

function firstMedia(d) {
  const list = Array.isArray(d?.mediaDetails) ? d.mediaDetails : [];
  for (const m of list) {
    const url = httpURL(m?.media_url_https);
    if (url && (m.type === "photo" || m.type === "video" || m.type === "animated_gif")) {
      const ms = m.video_info?.duration_millis;
      return { url, type: m.type, duration: Number.isFinite(ms) && ms > 0 ? Math.round(ms / 1000) : null };
    }
  }
  const photo = Array.isArray(d?.photos) ? httpURL(d.photos[0]?.url) : null;
  if (photo) return { url: photo, type: "photo", duration: null };
  const poster = httpURL(d?.video?.poster);
  if (poster) {
    const ms = d.video.durationMs;
    return { url: poster, type: "video", duration: Number.isFinite(ms) && ms > 0 ? Math.round(ms / 1000) : null };
  }
  return null;
}

function quotedOf(d) {
  const q = d?.quoted_tweet;
  if (!q || typeof q !== "object") return null;
  const user = q.user && typeof q.user === "object" ? q.user : {};
  const name = str(user.name), handle = typeof user.screen_name === "string" && /^\w{1,30}$/.test(user.screen_name) ? user.screen_name : null;
  const author = name && handle ? `${name} (@${handle})` : name ?? (handle ? `@${handle}` : null);
  const article = str(q.article?.title);
  const text = syndicationText(q);
  const words = text ? text.replace(/https?:\/\/t\.co\/\w+/g, "").replace(/\s+/g, " ").trim() : null;
  const title = article ?? (words ? (words.length > 200 ? words.slice(0, 199).trimEnd() + "…" : words) : null);
  return title || author ? { title: title ?? null, author } : null;
}

/* What the syndication answer says, from its raw body. Anything that is not a
   JSON object describing a post (an empty {}, an HTML 404, junk) is "no data":
   null. */
export function parseSyndication(body) {
  let d;
  try {
    d = typeof body === "string" ? JSON.parse(body) : body;
  } catch {
    return null;
  }
  if (!d || typeof d !== "object" || Array.isArray(d)) return null;
  if (d.__typename && d.__typename !== "Tweet") return null;
  const user = d.user && typeof d.user === "object" ? d.user : {};
  const handle = typeof user.screen_name === "string" && /^\w{1,30}$/.test(user.screen_name) ? user.screen_name : null;
  const out = {
    name: str(user.name),
    handle,
    avatar: httpURL(user.profile_image_url_https),
    text: syndicationText(d),
    // A long post's text here is cut at ~280 characters; note_tweet marks it.
    long: !!(d.note_tweet && typeof d.note_tweet === "object"),
    posted_at: iso(d.created_at),
    media: firstMedia(d),
    quoted: quotedOf(d),
  };
  const anything = out.name || out.handle || out.avatar || out.text || out.posted_at || out.media || out.quoted;
  return anything ? out : null;
}

/* A bigger avatar than the 48 px `_normal` the syndication gives. */
const biggerAvatar = (u) => (u ? u.replace(/_normal(\.\w+)$/, "_400x400$1") : null);

/** The `preview` response for an X post. `page` is parsePage(), `synd` is
   parseSyndication() (either may be null). Returns null when neither source
   said anything, so the caller answers exactly as it does today.
   @param {{ id?: string | null, page?: any, synd?: any }} [args] */
export function buildXPreview({ id = null, page = null, synd = null } = {}) {
  const p = page && (page.title || page.text || page.description || page.image || page.name) ? page : null;
  if (!p && !synd) return null;

  const name = p?.name ?? synd?.name ?? null;
  const handle = synd?.handle ?? p?.handle ?? null;

  // The words: the page's full text, then syndication's, then og:description.
  let description = null, truncated = false;
  if (p?.text) {
    description = p.text;
  } else if (synd?.text) {
    description = synd.text;
    truncated = synd.long || endsTruncated(synd.text);
  } else if (p?.description) {
    description = p.description;
    truncated = endsTruncated(p.description);
  }

  // The picture: the first photo or video poster, never the avatar…
  const pageImage = p?.image ?? null;
  const media = synd?.media?.url ?? (pageImage && !isAvatarURL(pageImage) ? pageImage : null);
  // …except that a text-only post's og:image (the author's avatar) has always
  // been returned as image_url, and the live web app draws it as the avatar on
  // the words card. Keep it, so old clients see exactly what they saw.
  const image_url = media ?? pageImage;

  const avatar_url = biggerAvatar(synd?.avatar) ?? (isAvatarURL(pageImage) ? pageImage : null);

  const title = p?.title ?? (name && handle ? `${name} (@${handle}) on X` : null);
  const author = name && handle ? `${name} (@${handle})` : name ?? (handle ? `@${handle}` : null);

  return {
    title,
    author,
    description,
    image_url,
    duration_seconds: synd?.media?.duration ?? null,
    avatar_url,
    author_handle: handle,
    posted_at: p?.posted_at ?? synd?.posted_at ?? postedFromId(id),
    quoted: synd?.quoted ?? null,
    truncated,
  };
}
