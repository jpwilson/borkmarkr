// The categoriser's optional one-line "about": what a post is about, in one
// plain sentence. Pure, so `categorize` (Deno) and node
// (Scripts/test_categorize_about.mjs) share one copy of the rule and the bound.

export const ABOUT_MAX = 110;

export const ABOUT_RULE = `- about: one plain sentence, at most ${ABOUT_MAX} characters, saying what the
  post is about. Use only the text given; never guess at a video, an image or a
  link you cannot read. No hype, no emoji, no hashtags, no quotes, no "This
  post". null when the text is too thin to say (a bare URL, a login-wall
  title, a hook with no subject).`;

const EMPTY = /^(null|none|n\/a|unknown|nothing|-+|…|\.+)$/i;

/* The model's `about`, cleaned and bounded, or null. Never throws. */
export function cleanAbout(raw) {
  if (typeof raw !== "string") return null;
  let s = raw
    .replace(/https?:\/\/\S+/g, " ")
    .replace(/[\u0000-\u001f\u007f\u2028\u2029]/g, " ")
    .replace(/\s+/g, " ")
    .trim()
    .replace(/^["'“”‘’]+|["'“”‘’]+$/g, "")
    .trim();
  if (s.length < 8 || EMPTY.test(s)) return null;
  if (s.length > ABOUT_MAX) {
    const cut = s.slice(0, ABOUT_MAX - 1);
    const space = cut.lastIndexOf(" ");
    s = (space > ABOUT_MAX / 2 ? cut.slice(0, space) : cut).replace(/[\s,;:.–—-]+$/, "") + "…";
  }
  return s;
}
