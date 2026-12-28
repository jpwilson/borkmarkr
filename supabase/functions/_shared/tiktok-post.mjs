// Reading a TikTok from the page TikTok serves without a sign-in. Pure: no
// network, no Deno, so `preview` (Deno) and the node tests
// (Scripts/test_tiktok_post.mjs) import the same code, like x-post.mjs.
//
// TikTok's oEmbed stopped giving the caption, creator and cover (seen 27 Dec
// 2026: only a player to embed), and its pages carry no Open Graph tags. The
// page does hold the post as JSON, in
// <script id="__UNIVERSAL_DATA_FOR_REHYDRATION__">, about 400 KB in, so it
// needs a bigger read than other pages (PAGE_BYTES). Undocumented: it may
// change without notice, and then the address still names the creator.
//
// Mirrored by TikTokPage in Core/TikTokPage.swift.

export const PAGE_BYTES = 1024 * 1024;

const str = (v) => (typeof v === "string" && v.trim() ? v.trim() : null);

function parsed(url) {
  try {
    return url instanceof URL ? url : new URL(String(url));
  } catch {
    return null;
  }
}

/* tiktok.com and its subdomains (www, m, vm, vt). */
export function isTikTok(url) {
  const h = parsed(url)?.hostname.toLowerCase().replace(/\.$/, "") ?? "";
  return h === "tiktok.com" || h.endsWith(".tiktok.com");
}

/* { handle, id } from /@handle/video/123 or /@handle/photo/123; either may be null. */
export function postAddress(url) {
  const u = parsed(url);
  if (!u || !isTikTok(u)) return { handle: null, id: null };
  const handle = u.pathname.match(/^\/@([A-Za-z0-9._-]{1,40})(?:\/|$)/)?.[1] ?? null;
  const id = u.pathname.match(/\/(?:video|photo)\/(\d{1,25})(?:\/|$)/)?.[1] ?? null;
  return { handle, id };
}

/* The post in the page's JSON, only when it is the post the address names. */
function pageItem(html, id) {
  const m = /<script[^>]*\bid="__UNIVERSAL_DATA_FOR_REHYDRATION__"[^>]*>([\s\S]*?)<\/script>/.exec(String(html ?? ""));
  if (!m || !id) return null;
  try {
    const item = JSON.parse(m[1])?.__DEFAULT_SCOPE__?.["webapp.video-detail"]?.itemInfo?.itemStruct;
    return item && String(item.id) === id ? item : null;
  } catch {
    return null;
  }
}

function httpsURL(raw) {
  const u = str(raw) ? parsed(raw.trim()) : null;
  return u && u.protocol === "https:" ? u.href : null;
}

/* The `preview` response for a TikTok link. `finalURL` is where the link
   landed: a share link (vt., vm., /t/) says nothing until then. A page that
   isn't a post (a shop, a profile, TikTok's home) gives no title, so
   "TikTok - Make Your Day" never becomes the name of a save. */
export function buildTikTokPreview({ html, finalURL }) {
  const { handle, id } = postAddress(finalURL);
  const item = pageItem(html, id);
  const caption = str(item?.desc);
  const who = str(item?.author?.uniqueId) ?? handle;
  const secs = Number(item?.video?.duration);
  const made = Number(item?.createTime);
  const out = {
    title: caption ?? (who ? `@${who} on TikTok` : null),
    author: who ? `@${who}` : null,
    description: caption,
    image_url: httpsURL(item?.video?.cover) ?? httpsURL(item?.imagePost?.images?.[0]?.imageURL?.urlList?.[0]),
    duration_seconds: secs > 0 ? Math.round(secs) : null,
  };
  if (made > 0) out.posted_at = new Date(made * 1000).toISOString();
  return out;
}
