const Enrichment = {
  /* A save is read again (DESIGN.md section 7) when it is an X or Threads post
     not yet read by the version-3 reader, or it still lacks words or a
     picture; always fewer than 3 attempts, and not within an hour of the last. */
  due(row, now = Date.now()) {
    if (row.deleted_at || (row.enrichment_attempts || 0) >= 3) return false;
    if (row.enrichment_attempted_at && now - Date.parse(row.enrichment_attempted_at) < 3600000) return false;
    if (Enrichment.isX(row) && (row.enrichment_version || 0) < 3) return true;
    return !Enrichment.hasWords(row) || !row.image_url;
  },
  isX: row => row.platform === "x" || row.platform === "threads",
  hasWords: row => typeof PostContent !== "undefined" ? !!PostContent.words(row)
    : !!String(row.body_text || "").trim(),
  /* X first, then newest saved first. */
  order(rows) {
    const x = r => r.platform === "x" ? 0 : 1, at = r => Date.parse(r.saved_at || "") || 0;
    return [...rows].sort((a, b) => x(a) - x(b) || at(b) - at(a));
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

class EnrichmentQueue {
  constructor({session,rows,preview,save,changed,clock=Date.now}) {
    Object.assign(this,{session,rows,preview,save,changed,clock});
    this.busy=false; this.attempted=new Map(); this.stopped=new Set();
  }
  /* preview(row) resolves to what save(row, result, stamp) writes. A 401 or
     429 from either stops the queue for this account until the page reloads. */
  async run({id, force=false} = {}) {
    const owner=this.session()?.user_id;
    if (!owner || this.busy) return {busy:this.busy,updated:0,failed:0};
    if (this.stopped.has(owner)) return {busy:false,updated:0,failed:force?1:0,stopped:true};
    this.busy=true;
    const status={updated:0,failed:0,busy:false};
    try {
      const now=this.clock();
      const due=this.rows().filter(r=>(!id || r.id===id) && !r.deleted_at && (force || (Enrichment.due(r,now) && now-(this.attempted.get(owner+":"+r.id)||0)>=3600000)));
      const rows=Enrichment.order(due).slice(0,4);
      await Promise.all(rows.map(async row=>{
        const stamp=row.updated_at;
        this.attempted.set(owner+":"+row.id,this.clock());
        try {
          if (this.stopped.has(owner)) return;
          const result=await this.preview(row);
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
