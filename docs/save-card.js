"use strict";
/* The one card renderer (release/web-upscale DESIGN.md section 3): every place
   a bookmark is drawn (Library, topic pages, search, Revisit, triage) asks
   SaveCard for it, so a bookmark looks the same everywhere.

   Four faces, chosen by PostContent.face(row):
     picture  the post's own picture
     video    the picture, a play disc and the duration
     words    no picture but words: half the topic's clay art (the platform
              badge on it), half the words on the topic's tint with who wrote them
     bare     neither: the topic's clay art, "Post on X" or the host in a pill
   Three densities: "cards" (Grid), "compact" (square tiles), "list" (rows).
   Clay art means a topic: a 20 px medallion on the filing line, the whole
   cover of a bare save, and, when there is no picture, the half of a words
   cover the words do not use (the compact tile's ground, the list's thumb),
   so a post with no picture is never a wall of text. (Owner, 17 Dec 2026.)

   What a card says (face, words, lead, author, date, title) comes from
   PostContent; this file only lays it out.

     SaveCard.use(host)              what the page lends it (below)
     SaveCard.html(row, opts)        one card's HTML
     SaveCard.estHeight(colW, density)  the height content-visibility holds
     SaveCard.optsOf(el)             the opts a drawn card was made with (to redraw it)
     SaveCard.dateLabel(row)         "16 Dec" (posted) or "Saved 3 Dec"

   opts: density "cards" | "compact" | "list"; n (its place in the feed, for
   the keyboard); also (cross-posts folded into it); fresh (just saved); idx
   (stagger slot); est (reserved height); strip + meta (a Revisit strip card
   and its one line, "opened 4×"); triage (the card in the triage deck: no
   .card class, so the page's open and redraw handlers leave it alone, and
   its pictures fall back through triage.js); isBad(url) (pictures that
   failed, on top of the host's).

   The host (index.html builds one; the node test builds another):
     topic(id) → {id, name, hue} | null     art(topic) → clay art URL (topic may be null)
     palette(hue) → {tint, mid, deep}        glyph(platform) → icon HTML
     platformName(p) → "X"                   breadcrumb(topic, sub) → "AI › Agents"
     isBad(url) → bool                       due(row) → still to be read?
     waiting(row) → saved past the plan's limit?   now() → ms

   Hooks the page relies on, kept on every card: class "card" (open, select,
   keyboard, redraw), data-id, data-n, data-also, data-platform, role/tabindex,
   .cover > img[data-fb=remove] and .feed-thumb > img for the dead-picture
   redraw, [data-triage=one] on an unfiled card's "File it". */
const SaveCard = (() => {
  const PC = typeof PostContent !== "undefined" ? PostContent
    : (typeof require === "function" ? require("./post-content.js").PostContent : null);
  const SAND = Object.freeze({ tint: "#ECE5D8", mid: "#B5A68A", deep: "#5A4E38" });
  const COMPASS = "/img/quests/compass.jpg";
  const WORDS_MAX = 700;      // more than any cover shows
  const MON = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  const FILE_IT = "Unfiled · File it";
  const NOT_READ = "Not read yet";
  const NOT_FILED = "Not filed yet";

  let host = {
    topic: () => null,
    art: () => COMPASS,
    palette: () => SAND,
    glyph: () => "",
    platformName: (p) => p || "Web",
    breadcrumb: (a, b) => [a, b].map(x => String(x || "").trim()).filter(Boolean).join(" › "),
    isBad: () => false,
    due: () => false,
    waiting: () => false,
    now: () => Date.now(),
  };
  function use(h) { host = { ...host, ...(h || {}) }; }

  const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) =>
    ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
  const attr = (o) => Object.entries(o).filter(([, v]) => v !== null && v !== undefined && v !== "")
    .map(([k, v]) => ` ${k}="${esc(v)}"`).join("");

  /* ── Dates ── */
  /* The date lives in one place, the right end of the filing line, short:
     "28 Nov" (the year only when it is not this one). Its title says which:
     "Posted 28 Nov 2026" (X, TikTok IDs) or "Saved 16 Dec 2026". */
  const dayShort = (d) => `${d.getDate()} ${MON[d.getMonth()]}${d.getFullYear() !== new Date(host.now()).getFullYear() ? " " + d.getFullYear() : ""}`;
  const dayLong = (d) => `${d.getDate()} ${MON[d.getMonth()]} ${d.getFullYear()}`;
  function dateOf(row) {
    const posted = PC.postedAt(row, host.now());
    if (posted) return { short: dayShort(posted), long: `Posted ${dayLong(posted)}` };
    const ms = Date.parse(row.saved_at || "");
    if (!Number.isFinite(ms)) return null;
    const d = new Date(ms);
    return { short: dayShort(d), long: `Saved ${dayLong(d)}` };
  }
  /* "28 Nov" for the card face; dateOf(row).long says posted or saved. */
  const dateLabel = (row) => dateOf(row)?.short || "";

  /* ── What the card shows, once ──
     The bold line is the most informative text, never a byline ("Name on X"):
     the person's own title; else the page's real title (a video's, an
     article's: titleFor gave something other than the byline); else, on a
     picture or video, the post's words. A words card without a real title
     has no title at all: its cover is the post. A bare card keeps titleFor. */
  function model(row, o) {
    const isBad = (u) => !!u && (host.isBad(u) || !!(o.isBad && o.isBad(u)));
    const face = PC.face(row, { isBad });
    const pic = face === "picture" || face === "video" ? PC.picture(row, { isBad }) : "";
    const byline = PC.byline(row);
    const t = PC.titleFor(row);
    const real = t && t !== byline ? t : "";
    const words = PC.words(row);
    const lead = PC.leadFor(row, real || "");
    const who = PC.author(row);
    const topic = host.topic(row.category_id) || null;
    const pal = host.palette(topic ? topic.hue : null) || SAND;
    const m = {
      row, face, pic, topic, pal, byline, real, lead,
      words: face === "words" ? words.slice(0, WORDS_MAX) : "",
      who: { name: who.name, handle: who.handle, avatar: who.avatar && !isBad(who.avatar) ? who.avatar : "" },
      platform: row.platform || "web",
      date: dateOf(row),
      waiting: !o.triage && !!host.waiting(row),
    };
    // The bold line, and whether it is the post's own words.
    if (real) { m.title = real; m.titleIsWords = false; }
    else if (face === "bare") { m.title = t || byline; m.titleIsWords = false; }
    else if (lead || words) { m.title = lead || PC.lead(words); m.titleIsWords = true; }
    else { m.title = kindLabel(row); m.titleIsWords = false; }
    return m;
  }
  /* What a post with no title and no words is: "Instagram reel", "Post on X". */
  const KIND = { reel: "reel", clip: "video", short: "Short", video: "video", pin: "pin", post: "post" };
  function kindLabel(row) {
    const p = host.platformName(row.platform);
    if (!p || row.platform === "web") return PC.host(row) || "Web page";
    return KIND[row.kind] && row.platform !== "x" ? `${p} ${KIND[row.kind]}` : `Post on ${p}`;
  }

  /* ── Pieces ── */
  const pbadge = (k) => `<span class="pbadge" data-p="${esc(k)}" role="img" aria-label="${esc(host.platformName(k) || "Web")}">${host.glyph(k) || ""}</span>`;
  /* A folded card's other apps, as badges stacked behind its own. */
  const badges = (m, also) =>
    [m.platform, ...new Set(also.map(a => a.platform).filter(k => k && k !== m.platform))].slice(0, 3).map(pbadge).join("");
  const andList = (names) => names.length > 1 ? `${names.slice(0, -1).join(", ")} and ${names[names.length - 1]}` : names[0] || "";
  /* "Also on TikTok": what a folded card stands for. Information only. */
  function alsoLine(m, also) {
    if (!also.length) return "";
    const elsewhere = [...new Set(also.filter(a => a.platform !== m.platform).map(a => host.platformName(a.platform) || "the web"))];
    return `<div class="also">${esc(elsewhere.length ? `Also on ${andList(elsewhere)}` : `Saved ${also.length + 1} times`)}</div>`;
  }
  const artSrc = (topic) => host.art(topic) || COMPASS;
  /* The topic's clay art as a 20 px round medallion. */
  const medal = (m) => `<span class="sc-medal" aria-hidden="true"><img src="${esc(artSrc(m.topic))}" alt="" loading="lazy" data-fb="art"></span>`;
  /* Saved, but past the plan's limit: greyed (save-card.css .is-waiting), with
     this where its topic would be. The iPhone's WaitingPill. */
  const WAITING = "Waiting";
  const waitingPill = () => `<span class="sc-waiting"><svg viewBox="0 0 12 12" aria-hidden="true"><circle cx="6" cy="6" r="4.6"/><path d="M6 3.4V6l1.7 1.1"/></svg>${WAITING}</span>`;
  const fileIt = (row) => `<span class="file-it" data-triage="one" data-id="${esc(row.id)}" title="Choose where it goes">${FILE_IT}</span>`;
  const notePen = (row) => row.note_text ? `<span class="note-dot" title="Has a note">✎</span>` : "";
  const path = (m) => `<span class="filing-path">${esc(host.breadcrumb(m.topic.name, m.row.subcategory))}</span>`;
  /* Who wrote it, for the monogram: the first letter of a name or handle. */
  const initial = (m) => ((m.who.name || m.who.handle || host.platformName(m.platform) || "?").replace(/^@/, "").trim().charAt(0) || "?").toUpperCase();
  const whoName = (m) => m.who.name || (m.who.handle ? "@" + m.who.handle : PC.byline(m.row));
  /* "Devon Reyes · @devonbuilds", "@kaylawalks", or a web page's host. */
  const authorLine = (m) => {
    const parts = [m.who.name, m.who.handle ? "@" + m.who.handle : ""].filter(Boolean);
    return parts.length ? parts.join(" · ") : (m.platform === "web" ? PC.host(m.row) : "");
  };
  /* A 24 px avatar: the picture when there is one, over its monogram. */
  const avatar = (m, fb = "remove") => `<span class="sc-av" aria-hidden="true"><i>${esc(initial(m))}</i>${m.who.avatar
    ? `<img src="${esc(m.who.avatar)}" alt="" loading="lazy" data-fb="${fb}">` : ""}</span>`;
  const pictureImg = (m, fb) => `<img src="${esc(m.pic)}" alt="" loading="lazy" data-fb="${fb}">`;
  const fmtDuration = (secs) => {
    const s = Math.round(Number(secs) || 0);
    if (s <= 0) return "";
    const h = Math.floor(s / 3600), mi = Math.floor((s % 3600) / 60), sec = String(s % 60).padStart(2, "0");
    return h ? `${h}:${String(mi).padStart(2, "0")}:${sec}` : `${mi}:${sec}`;
  };
  /* What a bare cover's pill says: the site for a web page, "Post on X" for a post. */
  function pillText(m) {
    if (m.platform === "web" || !host.platformName(m.platform)) return PC.host(m.row) || "Web page";
    return `Post on ${host.platformName(m.platform)}`;
  }

  /* ── Covers ── */
  /* A Grid words cover has half its height for the words, so a short post is
     set larger, like a quote card, only while it still fits: up to about 60
     characters "l" (2–3 lines), up to 120 "m" (3–4 lines), else the base
     size (about 5 lines; sizes in save-card.css). */
  const wordsSize = (words) => words.length <= 60 ? "sc-size-l" : words.length <= 120 ? "sc-size-m" : "";
  /* The topic's clay art, as a bare cover draws it (an unfiled save: the compass). */
  const artImg = (m) => `<img class="cv-art" src="${esc(artSrc(m.topic))}" alt="" loading="lazy" data-fb="art">`;
  function wordsPanel(m, fb, sized = false) {
    const handle = m.who.name && m.who.handle ? `<span class="sc-handle">@${esc(m.who.handle)}</span>` : "";
    // In the Grid, paragraphs are their own blocks, so a blank line between
    // them is half a line of space at any size, not a whole empty line.
    const text = sized
      ? `<div class="sc-text ${wordsSize(m.words)} ph-no-capture">${m.words.split(/\n\s*\n/).map(p => `<p>${esc(p)}</p>`).join("")}</div>`
      : `<div class="sc-text ph-no-capture">${esc(m.words)}</div>`;
    return `<div class="sc-words">
      <div class="sc-who">${avatar(m, fb)}<span class="sc-name"><b>${esc(whoName(m))}</b>${handle}</span></div>
      ${text}</div>`;
  }
  function cover(m, also, o) {
    const fb = o.triage ? "tri" : "remove";
    const cls = `cover${o.triage ? " tri-cover" : ""}`;
    const marks = `<span class="badges">${badges(m, also)}</span>`;
    if (m.face === "picture") return `<div class="${cls}">${pictureImg(m, fb)}${marks}</div>`;
    if (m.face === "video") {
      const dur = fmtDuration(m.row.duration_seconds);
      return `<div class="${cls}">${pictureImg(m, fb)}${marks}<span class="sc-play" aria-hidden="true"></span>${dur ? `<span class="dur-chip">${dur}</span>` : ""}</div>`;
    }
    // No picture, but words: the topic's clay art on top with the platform
    // badge, the words on the topic's tint below. Half and half.
    if (m.face === "words") return `<div class="${cls} sc-split"><div class="sc-art">${artImg(m)}${marks}</div>${wordsPanel(m, fb, !o.strip && !o.triage)}</div>`;
    return `<div class="${cls}">${artImg(m)}${marks}<span class="sc-pill">${esc(pillText(m))}</span></div>`;
  }

  /* The grey line under the title. Picture and video: the lead when the title
     is a real title and the lead adds to it, else who posted it. Bare: "Not
     read yet" while it is due, else who posted it. */
  function greyLine(m) {
    if (m.face === "bare") return host.due(m.row) ? NOT_READ : authorLine(m);
    if (!m.titleIsWords && m.lead) return m.lead;
    return authorLine(m);
  }
  /* The filing line: medallion, "Topic › Sub", the short date at the right. */
  function filingLine(m, o, extra = "") {
    const filed = m.waiting ? waitingPill() : m.topic ? medal(m) + path(m) : o.triage ? `<span class="filing-path">${NOT_FILED}</span>` : fileIt(m.row);
    const date = m.date ? `<span class="date" title="${esc(m.date.long)}">${esc(m.date.short)}</span>` : "";
    return `<div class="card-meta">${filed}${extra}${notePen(m.row)}${date}</div>`;
  }
  /* What a screen reader hears for the whole card. */
  function label(m) {
    const what = m.title || PC.lead(m.words) || m.byline;
    const by = whoName(m) ? `${host.platformName(m.platform) || "Web"}, ${whoName(m)}` : "";
    const where = m.waiting ? WAITING : m.topic ? host.breadcrumb(m.topic.name, m.row.subcategory) : NOT_FILED;
    return [what, by, where, m.date && m.date.long].filter(Boolean).map(x => String(x).replace(/[\s.]+$/, "")).join(". ");
  }

  /* ── Densities ── */
  function rootAttrs(m, o, classes) {
    const also = o.also || [];
    const est = o.est ?? estHeight(o.colW, o.density);
    const style = `--pt:${m.pal.tint};--pd:${m.pal.deep};--ps:${m.pal.mid};--pm:${m.pal.mid}`
      + (o.triage || o.strip ? "" : `;contain-intrinsic-size:auto ${Math.round(est)}px`)
      + (o.idx != null ? `;--i:${o.idx}` : "");
    return `class="${classes.filter(Boolean).join(" ")}"` + (o.triage ? "" : ` role="button" tabindex="0"`) + attr({
      "aria-label": o.triage ? null : label(m),
      "data-id": m.row.id, "data-platform": m.platform, "data-face": m.face, "data-density": o.density,
      "data-n": o.n != null ? String(o.n) : null, "data-also": also.length ? also.map(a => a.id).join(",") : null,
      "data-strip": o.strip ? "1" : null, "data-meta": o.strip && o.meta ? o.meta : null,
    }) + ` style="${style}"`;
  }
  const baseClasses = (m, o) => [o.triage ? "tri-card" : "card", o.strip && "recent-card", "sc", `sc-face-${m.face}`,
    `card-${m.face === "picture" || m.face === "video" ? "media" : m.face === "words" ? "text" : "poster"}`,
    !m.topic && "unfiled", m.waiting && "is-waiting", o.fresh && "card-in", o.triage && o.rise && "is-rising", o.triage && "sc-tri", o.strip && "sc-strip"];

  function grid(m, o) {
    const also = o.also || [];
    if (m.face === "words") {
      // The post is the cover; a real title gets one line, else none, and the
      // cover grows into what the body does not use (save-card.css sc-fit-*).
      const title = m.real ? `<div class="card-title sc-one">${esc(m.real)}</div>` : "";
      const meta = o.strip ? `<div class="sc-lead is-meta">${esc(o.meta || "")}</div>` : "";
      const fit = `sc-fit-${(m.real ? 1 : 0) + (o.strip ? 1 : 0)}`;
      return `<article ${rootAttrs(m, o, [...baseClasses(m, o), "sc-grid", fit])}>
    ${cover(m, also, o)}
    <div class="card-body">${title}${meta}${filingLine(m, o)}</div>
  </article>`;
    }
    const line = o.strip ? (o.meta || "") : greyLine(m);
    const greyIsWords = !o.strip && m.face !== "bare" && !m.titleIsWords && !!m.lead;
    return `<article ${rootAttrs(m, o, [...baseClasses(m, o), "sc-grid"])}>
    ${cover(m, also, o)}
    <div class="card-body"><div class="card-title${m.titleIsWords ? " ph-no-capture" : ""}">${esc(m.title)}</div><div class="sc-lead${greyIsWords ? " ph-no-capture" : " is-meta"}">${esc(line)}</div>${filingLine(m, o)}</div>
  </article>`;
  }

  function compact(m, o) {
    const also = o.also || [];
    const corner = m.waiting ? waitingPill() : m.topic ? "" : fileIt(m.row);
    // A words tile is the topic's clay art with the post's words as its
    // caption over the scrim, as a picture tile carries its title.
    const pic = m.face === "bare" || m.face === "words" ? artImg(m) : pictureImg(m, "remove");
    const cap = m.face === "words"
      ? `<span class="tile-t sc-tile-words ph-no-capture">${esc(m.words.replace(/\s+/g, " ").trim())}</span>`
      : `<span class="tile-t${m.titleIsWords ? " ph-no-capture" : ""}">${esc(m.title)}</span>`;
    return `<article ${rootAttrs(m, o, [...baseClasses(m, o), "tile", "sc-compact"])}>
      <div class="cover">${pic}<span class="badges">${badges(m, also)}</span>${m.face === "video" ? `<span class="sc-play" aria-hidden="true"></span>` : ""}</div>${corner}
      <div class="tile-cap">${cap}${m.topic && m.face !== "bare" ? medal(m) : ""}</div></article>`;
  }

  function list(m, o) {
    const also = o.also || [];
    let thumb;
    if (m.pic) thumb = `<span class="feed-thumb">${pictureImg(m, "remove")}</span>`;
    // No picture but words: the topic's clay art; who wrote it stays on the author line.
    else if (m.face === "words") thumb = `<span class="feed-thumb art sc-thumb-art">${artImg(m)}</span>`;
    else if (m.who.avatar) thumb = `<span class="feed-thumb sc-thumb-av"><i>${esc(initial(m))}</i><img src="${esc(m.who.avatar)}" alt="" loading="lazy" data-fb="remove"></span>`;
    else thumb = `<span class="feed-thumb sc-thumb-mono" aria-hidden="true"><i>${esc(initial(m))}</i></span>`;
    const tags = (m.row.tags || []).slice(0, 3).map(t => "#" + t).join(" · ");
    // Line 1 is the bold rule; a words post without a real title leads with its words.
    const firstIsWords = m.face === "words" ? !m.real : m.titleIsWords;
    const first = m.face === "words" && !m.real ? (PC.lead(m.words) || m.words) : m.title;
    // Line 2 only when it adds something to line 1.
    const second = !firstIsWords && m.lead && m.lead !== first ? m.lead : "";
    const who = [whoName(m), m.who.name && m.who.handle ? "@" + m.who.handle : ""].filter(Boolean).join(" ");
    const tagHTML = tags ? `<span class="card-tags">${esc(tags)}</span>` : "";
    return `<article ${rootAttrs(m, o, [...baseClasses(m, o), "feed-row", "sc-list"])}>
    ${thumb}
    <div class="card-body"><div class="card-title${firstIsWords ? " ph-no-capture" : ""}">${esc(first)}</div>${second ? `<div class="sc-lead ph-no-capture">${esc(second)}</div>` : ""}
      ${filingLine(m, o, tagHTML)}
      <div class="card-author"><span class="sc-badges">${badges(m, also)}</span><span>${esc(who)}</span></div>${alsoLine(m, also)}</div></article>`;
  }

  function html(row, opts = {}) {
    const o = { density: "cards", ...opts };
    o.density = o.density === "compact" || o.density === "list" ? o.density : "cards";
    const m = model(row, o);
    if (o.density === "list" && !o.strip && !o.triage) return list(m, o);
    if (o.density === "compact" && !o.strip && !o.triage) return compact(m, o);
    return grid(m, o);
  }

  /* What a card will measure: cover 4:3 plus title (40), grey line (18),
     filing line (20), gaps (8) and padding (20), and its border (2).
     Compact is square; a list row 80. */
  function estHeight(colW = 220, density = "cards") {
    if (density === "compact") return colW;
    if (density === "list") return 80;
    return colW * 0.75 + 108;
  }

  /* The opts a drawn card was made with, read back from its data attributes. */
  function optsOf(el) {
    const d = el.dataset || {};
    return { density: d.density || "cards", n: d.n != null ? Number(d.n) : null,
      strip: d.strip === "1", meta: d.meta || "", colW: el.offsetWidth || 220 };
  }

  return { use, html, estHeight, optsOf, dateLabel };
})();
if (typeof module === "object" && module.exports) module.exports = { SaveCard };
