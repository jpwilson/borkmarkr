"use strict";
/* The one card renderer (release/web-upscale DESIGN.md section 3): every place
   a bookmark is drawn (Library, topic pages, search, Revisit, triage) asks
   SaveCard for it, so a bookmark looks the same everywhere.

   Four faces, chosen by PostContent.face(row):
     picture  the post's own picture
     video    the picture, a play disc and the duration
     words    no picture but words: the topic's tint, who wrote it, the words
     bare     neither: the topic's clay art, "Post on X" or the host in a pill
   Three densities: "cards" (Grid), "compact" (square tiles), "list" (rows).
   Clay art means a topic: a 20 px medallion on the filing line, and the cover
   only of a bare save. It never stands in for a post that has words.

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
     now() → ms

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
    now: () => Date.now(),
  };
  function use(h) { host = { ...host, ...(h || {}) }; }

  const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) =>
    ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
  const attr = (o) => Object.entries(o).filter(([, v]) => v !== null && v !== undefined && v !== "")
    .map(([k, v]) => ` ${k}="${esc(v)}"`).join("");

  /* ── Dates ── */
  function day(d) {
    const year = new Date(host.now()).getFullYear();
    return `${d.getDate()} ${MON[d.getMonth()]}${d.getFullYear() !== year ? " " + d.getFullYear() : ""}`;
  }
  function savedDate(row) {
    const ms = Date.parse(row.saved_at || "");
    return Number.isFinite(ms) ? new Date(ms) : null;
  }
  /* "16 Dec" when it was posted (X, TikTok), else "Saved 3 Dec". */
  function dateLabel(row) {
    const posted = PC.postedAt(row, host.now());
    if (posted) return day(posted);
    const saved = savedDate(row);
    return saved ? `Saved ${day(saved)}` : "";
  }
  /* The words card's line under its title: "Posted 16 Dec", or "Saved 3 Dec". */
  function postedLine(row) {
    const posted = PC.postedAt(row, host.now());
    if (posted) return `Posted ${day(posted)}`;
    const saved = savedDate(row);
    return saved ? `Saved ${day(saved)}` : "";
  }

  /* ── What the card shows, once ── */
  function model(row, o) {
    const isBad = (u) => !!u && (host.isBad(u) || !!(o.isBad && o.isBad(u)));
    const face = PC.face(row, { isBad });
    const pic = face === "picture" || face === "video" ? PC.picture(row, { isBad }) : "";
    const title = PC.titleFor(row) || PC.byline(row);
    const who = PC.author(row);
    const topic = host.topic(row.category_id) || null;
    const pal = host.palette(topic ? topic.hue : null) || SAND;
    return {
      row, face, pic, title, topic, pal,
      words: face === "words" ? PC.words(row).slice(0, WORDS_MAX) : "",
      lead: PC.leadFor(row, title),
      who: { name: who.name, handle: who.handle, avatar: who.avatar && !isBad(who.avatar) ? who.avatar : "" },
      platform: row.platform || "web",
    };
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
  const fileIt = (row) => `<span class="file-it" data-triage="one" data-id="${esc(row.id)}" title="Choose where it goes">${FILE_IT}</span>`;
  const notePen = (row) => row.note_text ? `<span class="note-dot" title="Has a note">✎</span>` : "";
  const path = (m) => `<span class="filing-path">${esc(host.breadcrumb(m.topic.name, m.row.subcategory))}</span>`;
  /* Who wrote it, for the monogram: the first letter of a name or handle. */
  const initial = (m) => ((m.who.name || m.who.handle || host.platformName(m.platform) || "?").replace(/^@/, "").trim().charAt(0) || "?").toUpperCase();
  const whoName = (m) => m.who.name || (m.who.handle ? "@" + m.who.handle : PC.byline(m.row));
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
  function wordsPanel(m, also, fb) {
    const handle = m.who.name && m.who.handle ? `<span class="sc-handle">@${esc(m.who.handle)}</span>` : "";
    return `<div class="sc-words">
      <div class="sc-who"><span class="sc-badges">${badges(m, also)}</span>${avatar(m, fb)}<span class="sc-name"><b>${esc(whoName(m))}</b>${handle}</span></div>
      <div class="sc-text ph-no-capture">${esc(m.words)}</div></div>`;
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
    if (m.face === "words") return `<div class="${cls}">${wordsPanel(m, also, fb)}</div>`;
    return `<div class="${cls}"><img class="cv-art" src="${esc(artSrc(m.topic))}" alt="" loading="lazy" data-fb="art">${marks}<span class="sc-pill">${esc(pillText(m))}</span></div>`;
  }

  /* The line under the title: the lead on a picture or video, "Posted 16 Dec"
     on a words card, "Not read yet" on a bare one still to be read. In the
     Grid it always takes its two lines, so every card is one height. */
  function leadText(m) {
    if (m.face === "picture" || m.face === "video") return m.lead;
    if (m.face === "words") return postedLine(m.row);
    return host.due(m.row) ? NOT_READ : "";
  }
  /* The filing line: medallion, "Topic › Sub", the date at the right. */
  function filingLine(m, o, withDate = true) {
    const filed = m.topic ? medal(m) + path(m) : o.triage ? `<span class="filing-path">${NOT_FILED}</span>` : fileIt(m.row);
    const date = withDate ? dateLabel(m.row) : "";
    // "Saved " folds away on a narrow card (save-card.css), leaving the day.
    const dateHTML = esc(date).replace(/^Saved /, '<span class="sc-saved">Saved </span>');
    return `<div class="card-meta">${filed}${notePen(m.row)}${date ? `<span class="date">${dateHTML}</span>` : ""}</div>`;
  }

  /* ── Densities ── */
  function rootAttrs(m, o, classes) {
    const also = o.also || [];
    const est = o.est ?? estHeight(o.colW, o.density);
    const style = `--pt:${m.pal.tint};--pd:${m.pal.deep};--ps:${m.pal.mid};--pm:${m.pal.mid}`
      + (o.triage || o.strip ? "" : `;contain-intrinsic-size:auto ${Math.round(est)}px`)
      + (o.idx != null ? `;--i:${o.idx}` : "");
    return `class="${classes.filter(Boolean).join(" ")}"` + (o.triage ? "" : ` role="button" tabindex="0"`) + attr({
      "data-id": m.row.id, "data-platform": m.platform, "data-face": m.face, "data-density": o.density,
      "data-n": o.n != null ? String(o.n) : null, "data-also": also.length ? also.map(a => a.id).join(",") : null,
      "data-strip": o.strip ? "1" : null, "data-meta": o.strip && o.meta ? o.meta : null,
    }) + ` style="${style}"`;
  }
  const baseClasses = (m, o) => [o.triage ? "tri-card" : "card", o.strip && "recent-card", "sc", `sc-face-${m.face}`,
    `card-${m.face === "picture" || m.face === "video" ? "media" : m.face === "words" ? "text" : "poster"}`,
    !m.topic && "unfiled", o.fresh && "card-in", o.triage && o.rise && "is-rising", o.triage && "sc-tri", o.strip && "sc-strip"];

  function grid(m, o) {
    const also = o.also || [];
    const line = o.strip ? (o.meta || "") : leadText(m);
    const quiet = m.face === "words" || m.face === "bare" || o.strip;
    return `<article ${rootAttrs(m, o, [...baseClasses(m, o), "sc-grid"])}>
    ${cover(m, also, o)}
    <div class="card-body"><div class="card-title">${esc(m.title)}</div><div class="sc-lead${quiet ? " is-meta" : " ph-no-capture"}">${esc(line)}</div>${filingLine(m, o, m.face !== "words" || !!o.strip)}</div>
  </article>`;
  }

  function compact(m, o) {
    const also = o.also || [];
    const unfiled = m.topic ? "" : fileIt(m.row);
    if (m.face === "words") {
      return `<article ${rootAttrs(m, o, [...baseClasses(m, o), "tile", "sc-compact"])}>
      <div class="cover">${wordsPanel(m, also, "remove")}</div>${m.topic ? `<span class="sc-tile-medal">${medal(m)}</span>` : unfiled}</article>`;
    }
    const pic = m.face === "bare"
      ? `<img class="cv-art" src="${esc(artSrc(m.topic))}" alt="" loading="lazy" data-fb="art">`
      : pictureImg(m, "remove");
    return `<article ${rootAttrs(m, o, [...baseClasses(m, o), "tile", "sc-compact"])}>
      <div class="cover">${pic}<span class="badges">${badges(m, also)}</span>${m.face === "video" ? `<span class="sc-play" aria-hidden="true"></span>` : ""}</div>${unfiled}
      <div class="tile-cap"><span class="tile-t">${esc(m.title)}</span>${m.topic && m.face !== "bare" ? medal(m) : ""}</div></article>`;
  }

  function list(m, o) {
    const also = o.also || [];
    let thumb;
    if (m.pic) thumb = `<span class="feed-thumb">${pictureImg(m, "remove")}</span>`;
    else if (m.who.avatar) thumb = `<span class="feed-thumb sc-thumb-av"><i>${esc(initial(m))}</i><img src="${esc(m.who.avatar)}" alt="" loading="lazy" data-fb="remove"></span>`;
    else thumb = `<span class="feed-thumb sc-thumb-mono" aria-hidden="true"><i>${esc(initial(m))}</i></span>`;
    const tags = (m.row.tags || []).slice(0, 3).map(t => "#" + t).join(" · ");
    const filed = m.topic ? medal(m) + path(m) : fileIt(m.row);
    const who = [whoName(m), m.who.name && m.who.handle ? "@" + m.who.handle : ""].filter(Boolean).join(" ");
    const lead = m.lead || (m.face === "words" ? PC.lead(m.words) : "");
    return `<article ${rootAttrs(m, o, [...baseClasses(m, o), "feed-row", "sc-list"])}>
    ${thumb}
    <div class="card-body"><div class="card-title">${esc(m.title)}</div>${lead ? `<div class="sc-lead ph-no-capture">${esc(lead)}</div>` : ""}
      <div class="card-meta">${filed}${tags ? `<span class="card-tags">${esc(tags)}</span>` : ""}${notePen(m.row)}</div>
      <div class="card-author"><span class="sc-badges">${badges(m, also)}</span><span>${esc(who)}${who ? " · " : ""}${esc(dateLabel(m.row))}</span></div>${alsoLine(m, also)}</div></article>`;
  }

  function html(row, opts = {}) {
    const o = { density: "cards", ...opts };
    o.density = o.density === "compact" || o.density === "list" ? o.density : "cards";
    const m = model(row, o);
    if (o.density === "list" && !o.strip && !o.triage) return list(m, o);
    if (o.density === "compact" && !o.strip && !o.triage) return compact(m, o);
    return grid(m, o);
  }

  /* What a card will measure: cover 4:3 plus title (40), lead (36), filing
     line (20), gaps and padding (30). Compact is square; a list row 80. */
  function estHeight(colW = 220, density = "cards") {
    if (density === "compact") return colW;
    if (density === "list") return 80;
    return colW * 0.75 + 128;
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
