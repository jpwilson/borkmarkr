// All scores use distinct active links. A second visit or shelf change never
// farms points, and a new day offers new quests even for a completed library.
export const SHELVES = ["Up next", "Favorites", "Reference", "Finished"];
export const SKILLS = ["Saved", "Revisited", "Organized"];
export const dailyKey = (d = new Date()) => Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()) / 86400000;

// Bookmark IDs can be entire URLs. Keep the local game ledger free of titles,
// URLs and search terms. The server already knows the original IDs.
function hash(s, h = 2166136261) {
  for (let i = 0; i < s.length; i++) h = Math.imul(h ^ s.charCodeAt(i), 16777619);
  return h >>> 0;
}
const keyFor = (id) => hash(id).toString(36) + "-" + hash(id, 7919).toString(36);

export class Game {
  constructor(atlas, storage, warn = () => {}) {
    this.atlas = atlas;
    this.storage = storage;
    this.warn = warn;
    this.key = "bm.bay.v1." + (atlas.demo ? "demo" : atlas.owner);
    this.data = { links: {}, bonus: 0, streak: 0 };
    try {
      const saved = JSON.parse(storage.getItem(this.key));
      if (saved?.links) this.data = saved;
    } catch {
      this.warn();
    }
    this.byKey = new Map();
    this.topics = new Map();
    for (const item of atlas.items) {
      item.key = keyFor(item.id);
      this.byKey.set(item.key, item);
      if (!this.topics.has(item.topicId))
        this.topics.set(item.topicId, { id: item.topicId, name: item.topicName, items: [] });
      const list = this.topics.get(item.topicId).items;
      list.push(item);
      if (atlas.demo && !this.data.links[item.key]) {
        // History in the sample library is separate from today's quests.
        const n = list.length;
        this.data.links[item.key] = {
          visited: n <= (item.topicId === "fitness" ? 4 : 4 + (hash(item.topicId) % 8)) ? -1 : 0,
          shelf: n <= (item.topicId === "fitness" ? 3 : 2 + (hash(item.topicId) % 7)) ? SHELVES[n % 4] : "",
        };
      }
    }
    this.rollover();
  }

  save() {
    try {
      this.storage.setItem(this.key, JSON.stringify(this.data));
    } catch {
      this.warn();
    }
  }

  rollover(day = dailyKey()) {
    if (this.data.today?.day === day) return false;
    this.data.today = { day, visits: [], files: [], quiz: 0, claimed: [] };
    if (day - this.data.lastDay > 1) this.data.streak = 0;
    return true;
  }

  status(item) {
    const link = this.data.links[item.key];
    return { visited: !!(link?.visited || item.opened), shelf: link?.shelf || "" };
  }

  scores(items = this.atlas.items) {
    let visited = 0,
      filed = 0;
    for (const item of items) {
      const s = this.status(item);
      if (s.visited) visited++;
      if (s.shelf) filed++;
    }
    return [items.length, visited, filed];
  }

  // An ordered reading queue, independent of the original saved dates.
  // Only shelf membership contributes to the leaderboard.
  queue() {
    const saved = new Set(this.atlas.items.filter((i) => this.status(i).shelf === SHELVES[0]).map((i) => i.key));
    const keys = (this.data.queue || []).filter((k) => saved.delete(k));
    return [...keys, ...saved];
  }

  swap(a, b) {
    const keys = this.queue();
    const i = keys.indexOf(a.key),
      j = keys.indexOf(b.key);
    if (i < 0 || j < 0) return;
    [keys[i], keys[j]] = [keys[j], keys[i]];
    this.data.queue = keys;
    this.save();
  }

  mastery(region) {
    let count = 0,
      available = 0;
    for (const item of region.items) {
      if (!item.hasLink) continue;
      available++;
      const status = this.status(item);
      if (status.visited && status.shelf) count++;
    }
    const goal = Math.min(5, available);
    return { count, goal, earned: goal > 0 && count >= goal };
  }

  get xp() {
    const [saves, opened, filed] = this.scores();
    return saves + opened * 10 + filed * 15 + this.data.bonus;
  }

  get quests() {
    const d = this.data.today;
    const tasks = [];
    const visits = Math.min(3, this.atlas.items.filter((i) => i.hasLink).length);
    const files = Math.min(2, this.atlas.total);
    if (visits)
      tasks.push({
        id: "visits",
        title: "Revisit " + visits + (visits === 1 ? " save" : " saves"),
        n: d.visits.length,
        goal: visits,
        reward: 50,
      });
    if (files)
      tasks.push({
        id: "files",
        title: "Organize " + files + (files === 1 ? " save" : " saves"),
        n: d.files.length,
        goal: files,
        reward: 40,
      });
    if (this.topics.size >= 2)
      tasks.push({ id: "quiz", title: "Win Island Match", n: d.quiz, goal: 1, reward: 60 });
    return tasks;
  }

  act(kind, item, shelf, now = new Date()) {
    this.rollover(dailyKey(now));
    const { today, links } = this.data;
    const before = this.xp;
    if (kind === "quiz") today.quiz = 1;
    else {
      if (!item || !this.byKey.has(item.key)) return;
      const record = (links[item.key] ||= {});
      if (kind === "visits" && item.hasLink) {
        record.visited = now.getTime();
        if (!today.visits.includes(item.key)) today.visits.push(item.key);
      } else if (kind === "files" && (!shelf || SHELVES.includes(shelf)) && (record.shelf || "") !== shelf) {
        if (record.shelf === SHELVES[0] || shelf === SHELVES[0]) {
          this.data.queue = this.queue().filter((k) => k !== item.key);
          if (shelf === SHELVES[0]) this.data.queue.push(item.key);
        }
        record.shelf = shelf;
        if (shelf && !today.files.includes(item.key)) today.files.push(item.key);
      } else return;
      if (!this.atlas.demo) {
        record.pending = true;
        if (kind === "files") record.dirtyShelf = true;
      }
    }
    if (today.day !== this.data.lastDay) {
      this.data.streak = this.data.lastDay === today.day - 1 ? this.data.streak + 1 : 1;
      this.data.lastDay = today.day;
    }
    const achieved = this.quests.filter((q) => q.n >= q.goal && !today.claimed.includes(q.id));
    for (const q of achieved) {
      this.data.bonus += q.reward;
      today.claimed.push(q.id);
    }
    this.save();
    return { points: this.xp - before, achieved };
  }
}

// Demo rivals are fixed per category. Moving one bookmark updates only its
// own score. Fitness illustrates #1 in saves vs #55 in both other skills.
export function demoBoard(id, scores) {
  const names = [
    "Coral",
    "River",
    "Moss",
    "Luna",
    "Cedar",
    "Ember",
    "Nova",
    "Pearl",
    "Sunny",
    "Indigo",
    "Fern",
    "Mango",
  ];
  const animals = ["Otter", "Falcon", "Panda", "Fox", "Puffin", "Owl", "Hare", "Finch", "Tiger", "Seal"];
  const seed = hash(id);
  const rows = Array.from({ length: 99 }, (_, i) => {
    const n = (i * 43 + seed) % 99;
    const k = (n * 17 + seed) % 99;
    const visits = n < 54 ? 5 + (n % 10) : n % 5;
    const filed = k < 54 ? 4 + (k % 9) : k % 4;
    const saved = Math.max(visits, filed, 2 + ((n * 31) % (id === "fitness" ? 17 : 26)));
    return { name: names[i % 12] + " " + animals[Math.floor(i / 12)], scores: [saved, visits, filed] };
  });
  rows.push({ name: "You", mine: true, scores });
  return rows;
}

export function rankBoard(rows, skill) {
  const ordered = [...rows].sort((a, b) => b.scores[skill] - a.scores[skill] || a.name.localeCompare(b.name));
  let previous, rank;
  return ordered.map((r, i) => {
    if (previous !== r.scores[skill]) rank = i + 1;
    previous = r.scores[skill];
    return { ...r, rank };
  });
}

function shuffle(values) {
  const list = [...values];
  for (let i = list.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [list[i], list[j]] = [list[j], list[i]];
  }
  return list;
}

export function round(game) {
  const topics = [...game.topics.values()];
  if (topics.length < 2) return [];
  return shuffle(game.atlas.items)
    .slice(0, 5)
    .map((item) => {
      const others = shuffle(topics.filter((t) => t.id !== item.topicId)).slice(0, 2);
      return { item, choices: shuffle([game.topics.get(item.topicId), ...others]) };
    });
}
