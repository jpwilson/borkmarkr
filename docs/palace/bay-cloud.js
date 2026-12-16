// Bay storage is independent of bookmarker edits. A session must still belong
// to the player whose map is open, including after a single-use token refresh.
export class BayCloud {
  constructor(game, storage) {
    this.game = game;
    this.storage = storage;
    this.owner = game.atlas.owner;
    this.joined = new Set();
    this.ready = false;
  }

  async request(path, method = "GET", body) {
    const session = await PalaceData.validSession({ storage: this.storage, fetch: window.fetch.bind(window) });
    if (!session || session.user_id !== this.owner) throw new Error("Please reload your library.");
    const response = await fetch(PalaceData.SUPABASE_URL + "/rest/v1/" + path, {
      method,
      headers: {
        apikey: PalaceData.ANON_KEY,
        Authorization: "Bearer " + session.access_token,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(12000),
    });
    if (!response.ok) throw new Error("Bay sync unavailable.");
    return method === "GET" || path === "rpc/bay_board" ? response.json() : null;
  }

  async pages(path, consume) {
    for (let page = 0; page < 30; page++) {
      const rows = await this.request(
        path + "&owner_id=eq." + encodeURIComponent(this.owner) + "&limit=1000&offset=" + page * 1000,
      );
      for (const row of rows) consume(row);
      if (rows.length < 1000) return;
    }
    throw new Error("Incomplete activity history.");
  }

  async load() {
    const { game } = this;
    const items = new Map(game.atlas.items.map((i) => [i.id, i]));
    await this.pages("bookmark_opens?select=bookmark_id&open_count=gt.0&order=id.asc", (row) => {
      const item = items.get(row.bookmark_id);
      if (item) item.opened = true;
    });
    const entries = await this.request("bay_entries?select=topic");
    this.joined = new Set(entries.map((row) => row.topic));
    const remote = new Map();
    await this.pages("bay_links?select=bookmark_id,revisited_at,shelf&order=bookmark_id.asc", (row) => {
      remote.set(row.bookmark_id, row);
    });
    for (const item of items.values()) {
      const link = (game.data.links[item.key] ||= {});
      const row = remote.get(item.id);
      if (!link.dirtyShelf) link.shelf = row?.shelf || "";
      link.visited = Math.max(link.pending ? link.visited || 0 : 0, Date.parse(row?.revisited_at) || 0);
    }
    this.ready = true;
    game.save();
    await this.flush();
  }

  flush() {
    if (!this.ready) return Promise.resolve();
    // Drain a single queue, including clicks made while a request is in flight.
    if (!this.flushing)
      this.flushing = this.drain().finally(() => {
        this.flushing = null;
      });
    return this.flushing;
  }

  async drain() {
    const { game } = this;
    for (;;) {
      const item = game.atlas.items.find((i) => game.data.links[i.key]?.pending);
      if (!item) return;
      const link = game.data.links[item.key];
      const { visited, shelf, dirtyShelf } = link;
      await this.request("rpc/bay_record", "POST", {
        link_id: item.id,
        visit: visited ? new Date(visited).toISOString() : null,
        set_shelf: !!dirtyShelf,
        new_shelf: shelf || null,
      });
      if (link.visited === visited && link.shelf === shelf && link.dirtyShelf === dirtyShelf) {
        delete link.pending;
        delete link.dirtyShelf;
        game.save();
      }
    }
  }

  async membership(id, join) {
    if (join) {
      await this.request("bay_entries", "POST", { topic: id });
      this.joined.add(id);
    } else {
      await this.request("bay_entries?topic=eq." + encodeURIComponent(id), "DELETE");
      this.joined.delete(id);
    }
  }

  async board(id) {
    await this.flush();
    return this.request("rpc/bay_board", "POST", { category: id });
  }
}
