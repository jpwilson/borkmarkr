/* Background reading of old saves (DESIGN.md section 7).
   Due: never a deleted row, never within an hour of its last attempt, and
     - an X or Threads post below enrichment_version 3, with fewer than 6
       attempts (rows the phone already tried still get their one re-read); or
     - any save that lacks words or a picture, with fewer than 3 attempts.
   Order: X posts lacking a picture (newest first), then other X posts, then
   everything else (newest first); 4 rows a pass.
   Budget: the background queue may call the `preview` function at most 150
   times a day per account (local calendar day, counted in localStorage under
   bm.enrich-budget, in memory when storage is unavailable), so new links the
   person adds keep the server's 500-a-day quota. The add flow and a forced
   "Read the post again" never count and are never blocked. With the budget
   spent, an X post lacking words is read through X's oEmbed alone (free) and
   written if that gave anything; every other due row is left alone for the
   day: no request, no write, no attempt counted.
   A 401 or 429 stops the queue for the account until the page reloads. */
const Enrichment = {
  ATTEMPTS: 3,
  X_REREAD_ATTEMPTS: 6,
  DAILY_PREVIEWS: 150,
  due(row, now = Date.now()) {
    if (row.deleted_at) return false;
    if (row.enrichment_attempted_at && now - Date.parse(row.enrichment_attempted_at) < 3600000) return false;
    const tries = row.enrichment_attempts || 0;
    if (Enrichment.isX(row) && (row.enrichment_version || 0) < 3 && tries < Enrichment.X_REREAD_ATTEMPTS) return true;
    return tries < Enrichment.ATTEMPTS && (!Enrichment.hasWords(row) || !row.image_url);
  },
  isX: row => row.platform === "x" || row.platform === "threads",
  hasWords: row => typeof PostContent !== "undefined" ? !!PostContent.words(row)
    : !!String(row.body_text || "").trim(),
  /* Readable without the preview function: an X post lacking words (oEmbed). */
  free: row => row.platform === "x" && !Enrichment.hasWords(row),
  /* X lacking a picture, then other X, then the rest; newest saved first in each. */
  order(rows) {
    const rank = r => r.platform !== "x" ? 2 : r.image_url ? 1 : 0, at = r => Date.parse(r.saved_at || "") || 0;
    return [...rows].sort((a, b) => rank(a) - rank(b) || at(b) - at(a));
  },
  /* The add flow's shaping of a preview answer (unchanged). */
  preview(row, preview, fallbackTitle) {
    const body = SavedContent.excerpt(preview.description);
    const usefulTitle = preview.title && preview.title !== fallbackTitle && !/ on (X|Instagram|Threads)$/i.test(preview.title);
    return {
      title: row.title_edited !== true && (!row.title || row.title === fallbackTitle) ? preview.title || row.title : row.title,
      body_text: body,
      image_url: preview.image_url || row.image_url || null,
      author: preview.author || null,
      enrichment_version: body || usefulTitle ? 2 : row.enrichment_version || 0
    };
  },
  /* What apply_bookmark_preview is sent for a PostReader patch: only the keys
     it reads (0016: title, body_text, image_url, author, enrichment_version;
     0021 adds posted_at and avatar_url, sent only when the server gave them),
     each only when it has a value. enrichment_version is always sent. */
  payload(row, patch) {
    const p = patch || {}, out = {};
    for (const k of ["title", "body_text", "image_url", "author", "posted_at", "avatar_url"])
      if (typeof p[k] === "string" && p[k].trim()) out[k] = p[k];
    const words = !!out.body_text || Enrichment.hasWords(row);
    const was = row.enrichment_version || 0;
    out.enrichment_version = Enrichment.isX(row) ? (words ? Math.max(3, was) : was)
      : (out.body_text || out.title ? Math.max(2, was) : was);
    return out;
  }
};

/* The background queue's daily allowance of preview calls, per account and
   local calendar day: one small JSON value, {"day":"2026-12-16","n":{"<user id>":12}}.
   Storage that throws or is missing falls back to a count in memory. */
class EnrichmentBudget {
  constructor({limit=Enrichment.DAILY_PREVIEWS,clock=Date.now,storage,key="bm.enrich-budget"} = {}) {
    Object.assign(this,{limit,clock,key});
    try { this.storage=storage!==undefined ? storage : globalThis.localStorage || null; } catch { this.storage=null; }
    this.memory=null;
  }
  today() { const d=new Date(this.clock()); return `${d.getFullYear()}-${String(d.getMonth()+1).padStart(2,"0")}-${String(d.getDate()).padStart(2,"0")}`; }
  load() {
    let v=this.memory;
    try { if (this.storage) v=JSON.parse(this.storage.getItem(this.key)||"null"); } catch {}
    return v && v.day===this.today() && v.n && typeof v.n==="object" ? v : {day:this.today(),n:{}};
  }
  store(v) {
    this.memory=v;
    try { this.storage?.setItem(this.key,JSON.stringify(v)); } catch {}
  }
  used(owner) { return Number(this.load().n[owner])||0; }
  left(owner) { return Math.max(0,this.limit-this.used(owner)); }
  /* Spends one call if any is left today; true when it did. */
  take(owner) {
    const v=this.load(), n=Number(v.n[owner])||0;
    if (n>=this.limit) return false;
    v.n={[owner]:n+1, ...Object.fromEntries(Object.entries(v.n).filter(([k])=>k!==owner))};
    this.store(v); return true;
  }
}

class EnrichmentQueue {
  constructor({session,rows,preview,save,changed,clock=Date.now,budget=null}) {
    Object.assign(this,{session,rows,preview,save,changed,clock});
    this.budget=budget || new EnrichmentBudget({clock});
    this.busy=false; this.attempted=new Map(); this.stopped=new Set();
  }
  /* preview(row, {usePreview}) resolves to what save(row, result, stamp)
     writes; usePreview false means "oEmbed only, no preview function call".
     A 401 or 429 from either stops the queue for this account until reload.
     A forced run (one row, "Read the post again") ignores the budget and the
     due rule, and does not count. */
  async run({id, force=false} = {}) {
    const owner=this.session()?.user_id;
    if (!owner || this.busy) return {busy:this.busy,updated:0,failed:0};
    if (this.stopped.has(owner)) return {busy:false,updated:0,failed:force?1:0,stopped:true};
    this.busy=true;
    const status={updated:0,failed:0,busy:false};
    try {
      const now=this.clock();
      const due=this.rows().filter(r=>(!id || r.id===id) && !r.deleted_at && (force || (Enrichment.due(r,now) && now-(this.attempted.get(owner+":"+r.id)||0)>=3600000)));
      // Pick up to 4: full reads while the day's budget lasts, then the free path only.
      const picks=[];
      for (const row of Enrichment.order(due)) {
        if (picks.length>=4) break;
        if (force) picks.push({row,usePreview:true});
        else if (this.budget.take(owner)) picks.push({row,usePreview:true});
        else if (Enrichment.free(row)) picks.push({row,usePreview:false});
        // else: left alone for the day, still due tomorrow.
      }
      await Promise.all(picks.map(async ({row,usePreview})=>{
        const stamp=row.updated_at;
        this.attempted.set(owner+":"+row.id,this.clock());
        try {
          if (this.stopped.has(owner)) return;
          const result=await this.preview(row,{usePreview});
          if (!usePreview && !result) return;        // oEmbed gave nothing: no write, no attempt counted
          if (this.session()?.user_id!==owner) return;
          const current=this.rows().find(r=>r.id===row.id);
          if (!current || current.deleted_at || current.updated_at!==stamp) return;
          const saved=await this.save(current,result,stamp);
          if (this.session()?.user_id===owner && saved?.length) { this.changed(saved); status.updated++; }
        } catch (e) {
          status.failed++; /* local cooldown; server retains prior data */
          if (e?.status===401 || e?.status===429) { this.stopped.add(owner); status.stopped=true; }
        }
      }));
    } finally { this.busy=false; }
    return status;
  }
}
