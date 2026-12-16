import fs from "node:fs";
import vm from "node:vm";
import assert from "node:assert/strict";
const moduleText = fs.readFileSync("docs/palace/bay-game.js").toString("base64");
const { Game, dailyKey, demoBoard, rankBoard, round } = await import("data:text/javascript;base64," + moduleText);

const context = vm.createContext({ URL });
const read = (path) => fs.readFileSync(path, "utf8");
vm.runInContext(
  read("docs/taxonomy.js") +
    "\n" +
    read("docs/palace/palace-data.js") +
    "\nObject.assign(globalThis,{ PalaceData, TAXONOMY });",
  context,
);
const { PalaceData: data, TAXONOMY: taxonomy } = context;
const atlas = structuredClone(data.demoAtlas(taxonomy));
const saved = new Map();
const storage = { getItem: (k) => saved.get(k), setItem: (k, v) => saved.set(k, v) };
const game = new Game(atlas, storage);
const fitness = game.topics.get("fitness");
const rank = () => {
  const players = demoBoard("fitness", game.scores(fitness.items));
  return [0, 1, 2].map((i) => rankBoard(players, i).find((r) => r.mine).rank);
};
assert.deepEqual(rank(), [1, 55, 55]);
assert.deepEqual(game.scores(fitness.items), [19, 4, 3]);
const start = game.xp;
const fresh = fitness.items.slice(5);
const today = new Date(2026, 2, 7, 12);
const doTask = (action, item, shelf) => game.act(action, item, shelf, today);
doTask("visits", fresh[0]);
doTask("visits", fresh[0]);
assert.equal(game.xp, start + 10);
assert.equal(game.quests[0].n, 1);
assert.ok(rank()[1] < 55);
assert.equal(rank()[2], 55);
doTask("files", fresh[0], "Up next");
doTask("files", fresh[0], "Reference");
assert.equal(game.xp, start + 25);
assert.equal(game.quests[1].n, 1);
doTask("visits", fresh[1]);
doTask("visits", fresh[2]);
doTask("files", fresh[1], "Favorites");
doTask("quiz");
doTask("quiz");
assert.equal(game.xp, start + 30 + 30 + 50 + 40 + 60);
assert.ok(rank()[2] < 55);
assert.equal(game.data.streak, 1);
const restored = new Game(atlas, storage);
assert.equal(restored.xp, game.xp);
assert.equal(restored.status(fresh[0]).shelf, "Reference");
assert.ok(![...saved.values()].some((s) => s.includes("https://") || s.includes(fresh[0].title)));
game.act("visits", fresh[0], null, new Date(2026, 2, 8, 12));
assert.equal(game.data.streak, 2);
assert.equal(game.data.today.visits.length, 1);
assert.equal(game.data.today.files.length, 0);
game.rollover(dailyKey(new Date(2026, 2, 10)));
assert.equal(game.data.streak, 0);
const deck = round(game);
assert.equal(new Set(deck.map((card) => card.item)).size, 5);
for (const card of deck) {
  assert.equal(new Set(card.choices.map((c) => c.id)).size, 3);
  assert.equal(card.choices.filter((c) => c.id === card.item.topicId).length, 1);
}
const own = (owner) => {
  const rows = taxonomy.map((t, i) => ({
    id: "https://example.com/" + i,
    title: "row " + i,
    category_id: t.id,
    url: i ? "https://example.com/" + i : "javascript:alert(1)",
    saved_at: today.toISOString(),
  }));
  return new Game({ ...structuredClone(data.buildAtlas(rows, { taxonomy })), owner }, storage);
};
const a = own("alice"),
  b = own("bob");
assert.equal(a.atlas.regions.length, 9);
assert.equal(a.topics.size, taxonomy.length);
const unsafe = a.atlas.items.find((i) => !i.hasLink);
assert.equal(a.act("visits", unsafe), undefined);
a.act("files", a.atlas.items[1], "Up next");
assert.equal(own("alice").scores()[2], 1);
assert.equal(b.scores()[2], 0);
assert.equal(b.scores()[1], 0);
const [first, second] = b.atlas.items.filter((i) => i.hasLink);
for (const item of [first, second]) b.act("files", item, "Up next");
assert.deepEqual(b.queue(), [first.key, second.key]);
b.swap(first, second);
assert.deepEqual(own("bob").queue(), [second.key, first.key]);
b.act("files", second, "Finished");
assert.deepEqual(b.queue(), [first.key]);
const island = atlas.regions.find((r) => r.id === "fitness");
assert.equal(game.mastery(island).earned, true);
game.act("files", fresh[1], "");
assert.equal(game.mastery(island).earned, false);
assert.strictEqual(new Game({ ...atlas, items: [], total: 0 }, storage).quests.length, 0);
console.log(
  "Bookmark Bay passed · independent ranks, deduplication, XP, streaks, quiz, safe links and account separation",
);
