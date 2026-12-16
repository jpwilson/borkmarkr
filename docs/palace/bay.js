import { SITES } from "./island-layout.js";
import { Game, SKILLS, demoBoard, rankBoard, round } from "./bay-game.js";
import { el, node, icon, drawIslands, mapControls } from "./bay-map.js";
import { createExpedition } from "./bay-expedition.js";
import { BayCloud } from "./bay-cloud.js";

const params = new URLSearchParams(location.search);
const menu = el("panel"),
  content = el("content");
let storage,
  game,
  cloud,
  seq = 0,
  storageWarning = false,
  activePanel = "";
let preferredTopic = "fitness",
  skill = 0,
  restoreFocus,
  quiz;
let sound = false,
  audio;
try {
  storage = localStorage;
  sound = storage.getItem("bm.bay.sound") === "on";
} catch {
  /* In-memory play still works. */
}

function button(label, fn, cls = "secondary") {
  const b = node("button", cls, label);
  b.type = "button";
  b.onclick = fn;
  return b;
}
function select(label, choices, value, fn) {
  const s = node("select");
  s.setAttribute("aria-label", label);
  for (const [v, name] of choices) s.add(new Option(name, v));
  s.value = value;
  s.onchange = () => fn(s.value);
  return s;
}
function anchor(label, href, cls = "primary") {
  const a = node("a", cls, label);
  a.href = href;
  return a;
}
function badge(name) {
  const b = node("i", "art " + name);
  b.append(icon(name));
  return b;
}
const info = (text) => node("p", "hint", text);
const label = (text) => node("b", "eyebrow", text);
const fmt = (n) => n.toLocaleString("en-US");
const group = (cls, ...children) => {
  const div = node("div", cls);
  div.append(...children);
  return div;
};
function notify(message) {
  const n = el(!menu.hidden ? "feedback" : "notice");
  n.textContent = message;
  n.hidden = false;
  clearTimeout(n.timer);
  n.timer = setTimeout(() => {
    n.hidden = true;
  }, 3200);
}
function warnStorage() {
  if (storageWarning) return;
  storageWarning = true;
  notify("Storage unavailable. Progress may reset on reload.");
}

function chime(win = false) {
  if (!sound || !window.AudioContext) return;
  try {
    audio ||= new AudioContext();
    if (audio.state === "suspended") audio.resume();
    (win ? [523, 659, 784, 1047] : [640, 850]).forEach((frequency, i) => {
      const t = audio.currentTime + i * (win ? 0.09 : 0.045);
      const tone = audio.createOscillator(),
        gain = audio.createGain();
      tone.frequency.value = frequency;
      gain.gain.setValueAtTime(0.0001, t);
      gain.gain.exponentialRampToValueAtTime(0.06, t + 0.012);
      gain.gain.exponentialRampToValueAtTime(0.0001, t + 0.32);
      tone.connect(gain).connect(audio.destination);
      tone.start(t);
      tone.stop(t + 0.33);
    });
  } catch {
    /* Sound is optional. */
  }
}
function updateSound() {
  el("sound").replaceChildren(icon(sound ? "sound" : "mute"));
  el("sound").setAttribute("aria-pressed", sound);
  el("sound").title = sound ? "Mute sounds" : "Enable sounds";
}

function panel(id, heading, art) {
  if (menu.hidden) {
    restoreFocus = document.activeElement;
    chime();
  }
  activePanel = id;
  menu.hidden = false;
  el("bay").classList.add("in-menu");
  el("overlook").inert = true;
  el("expedition").inert = true;
  menu.dataset.view = id;
  el("panel-title").textContent = heading;
  el("panel-art").className = "art " + art;
  el("panel-art").replaceChildren(icon(art));
  el("feedback").hidden = true;
  content.replaceChildren();
  content.scrollTop = 0;
  menu.querySelector(".close").focus({ preventScroll: true });
  return content;
}

function closeMenu() {
  if (menu.hidden) return;
  if (activePanel === "loading") seq++;
  content.replaceChildren();
  activePanel = "";
  menu.hidden = true;
  el("bay").classList.remove("in-menu");
  el("overlook").inert = expedition.active;
  el("expedition").inert = false;
  restoreFocus?.focus({ preventScroll: true });
}

function updateHUD() {
  const { atlas, xp } = game;
  const level = Math.floor(xp / 250) + 1;
  el("level").textContent = level;
  el("player-name").textContent = "Level " + level;
  el("xp").textContent = (xp % 250) + " / 250 XP";
  el("experience").style.width = (xp % 250) / 2.5 + "%";
  el("map-summary").textContent =
    (atlas.truncated ? "Latest " : "") +
    fmt(atlas.total) +
    (atlas.total === 1 ? " save" : " saves") +
    "  ·  " +
    atlas.regions.length +
    (atlas.regions.length === 1 ? " zone" : " zones");
  el("account-name").textContent = atlas.demo ? "Demo library" : "My library";
  el("empty").hidden = atlas.total !== 0;
  el("daily").hidden = !atlas.total;
  const tasks = game.quests;
  const q = tasks.find((t) => t.n < t.goal);
  el("daily-name").textContent = q?.title || "All quests complete!";
  el("daily").setAttribute(
    "aria-label",
    q ? "Daily quest, " + q.title + ", " + q.n + " of " + q.goal : "All quests complete",
  );
  el("daily-fill").style.width = (q ? (100 * q.n) / q.goal : 100) + "%";
  el("daily-count").textContent = q ? q.n + "/" + q.goal : "✓";
  el("quests").classList.toggle("pending", !!q);
  el("destinations")
    .querySelectorAll(".island")
    .forEach((b, i) => {
      const region = atlas.regions[i];
      const { earned, goal } = game.mastery(region);
      b.querySelector(".star").hidden = !earned;
      const summary = region.name + ", " + region.total + (region.total === 1 ? " save" : " saves");
      b.setAttribute("aria-label", summary + (earned ? ", zone star earned" : ""));
      b.title =
        SITES[i].name +
        " · " +
        summary +
        (earned ? " · Zone star earned!" : goal ? " · Open and shelve " + goal + " to earn a star" : "");
    });
  map.syncLabels();
  el("flight").href = atlas.demo ? "?flight" : "?flight&mine";
}

function act(kind, item, shelf) {
  const region = item && game.atlas.regions.find((r) => r.id === item.regionId);
  const previous = region && game.mastery(region).earned;
  const oldLevel = Number(el("level").textContent);
  const reward = game.act(kind, item, shelf);
  if (!reward) return;
  updateHUD();
  const star = region && !previous && game.mastery(region).earned;
  const level = Number(el("level").textContent);
  const won = star || reward.achieved.length > 0 || level > oldLevel;
  const messages = [];
  if (star) messages.push(region.name + " star earned!");
  if (reward.achieved.length) messages.push("Quest complete!");
  if (level > oldLevel) messages.push("Level " + level + "!");
  if (!won) messages.push(kind === "visits" ? "Revisited" : shelf ? "Filed in " + shelf : "Removed from shelf");
  const message = messages.join(" ");
  notify(message + (reward.points ? "  " + (reward.points > 0 ? "+" : "") + reward.points + " XP" : ""));
  chime(won);
  if (won) {
    const burst = group(
      "burst",
      ...Array.from({ length: 12 }, (_, i) => {
        const star = badge("star");
        star.style.setProperty("--angle", i * 30 + "deg");
        return star;
      }),
    );
    (!menu.hidden ? menu : el("bay")).append(burst);
    setTimeout(() => burst.remove(), 1200);
  }
  cloud?.flush().catch(() => {
    if (game.byKey.has(item?.key)) notify("Saved here. Sync will retry later.");
  });
}

function install(next, server = null) {
  game = next;
  cloud = server;
  const { atlas } = game;
  preferredTopic = game.topics.has("fitness") ? "fitness" : game.topics.keys().next().value;
  quiz = null;
  closeMenu();
  expedition.reset();
  drawIslands(atlas, (r, item) => {
    if (!r) return openLibrary();
    if (r.id !== "more") preferredTopic = r.id;
    openLibrary({ topic: r.id, key: item?.key });
  });
  updateHUD();
}
function demo() {
  seq++;
  const data = params.has("empty")
    ? PalaceData.buildAtlas([], { demo: true, taxonomy: TAXONOMY })
    : params.has("stress")
      ? PalaceData.stressAtlas(TAXONOMY)
      : PalaceData.demoAtlas(TAXONOMY);
  install(new Game(data, storage, warnStorage));
}
async function mine() {
  if (!PalaceData.readSession(storage)) return account();
  const ticket = ++seq;
  panel("loading", "My library", "ship").append(info("Charting your island…"));
  try {
    const { rows, customTopics, truncated, owner } = await PalaceData.loadOwnLibrary({
      storage,
      fetch: window.fetch.bind(window),
    });
    if (ticket !== seq) return;
    if (PalaceData.readSession(storage)?.user_id !== owner) return demo();
    const atlas = PalaceData.buildAtlas(rows, {
      taxonomy: TAXONOMY,
      customTopics,
      truncated,
      demo: false,
      label: "My library",
    });
    atlas.owner = owner;
    const next = new Game(atlas, storage, warnStorage);
    const server = new BayCloud(next, storage);
    let error;
    try {
      await server.load();
    } catch (e) {
      error = e;
    }
    if (ticket !== seq) return;
    if (PalaceData.readSession(storage)?.user_id !== owner) return demo();
    install(next, server);
    const url = new URL(location.href);
    url.searchParams.set("mine", "");
    history.replaceState(null, "", url);
    if (error) notify("Activity sync unavailable. Showing progress on this device.");
  } catch {
    if (ticket !== seq) return;
    account();
    notify("Couldn’t load your library. Check your connection and sign-in.");
  }
}

function account() {
  const p = panel("account", "Choose library", "compass");
  const auth = PalaceData.readSession(storage);
  if (game.atlas.demo) {
    p.append(
      info(
        "You’re exploring sample bookmarks. Demo links open searches for the example titles. Progress stays in this browser.",
      ),
    );
  } else {
    p.append(info("Your map uses your saved links. Bay shelves leave your original bookmarks unchanged."));
    p.append(
      info(
        cloud.ready
          ? "Your shelves and Bay visits sync privately. Quests and streaks stay on this device."
          : "Offline mode. Shelves and visits are on this device until Bay sync is available.",
      ),
    );
    if (game.atlas.truncated)
      p.append(
        info("The map shows the most recent " + fmt(game.atlas.total) + " saves. Rankings use all active saves."),
      );
  }
  if (auth) p.append(button(game.atlas.demo ? "View my library" : "Refresh my library", mine, "primary"));
  else
    p.append(
      anchor("Sign in to bookmarker ↗", "/"),
      info("After signing in, come back here and choose your library."),
    );
  if (!game.atlas.demo)
    p.append(
      button("Explore demo library", () => {
        const url = new URL(location.href);
        url.searchParams.delete("mine");
        history.replaceState(null, "", url);
        demo();
      }),
    );
  else p.append(button("Keep exploring the demo", closeMenu));
  if (auth) p.append(anchor("Open bookmarker ↗", "/", "text-link"));
  p.append(
    button(
      sound ? "Mute game sounds" : "Enable game sounds",
      () => {
        el("sound").click();
        account();
      },
      "text-link",
    ),
  );
}

function stats(items) {
  const row = group("scores");
  const scores = game.scores(items);
  SKILLS.forEach((name, index) => {
    const n = node("div", "score");
    n.append(node("strong", "", fmt(scores[index])), node("small", "", name));
    row.append(n);
  });
  return row;
}

function profile() {
  const p = panel("profile", "Explorer profile", "compass");
  p.append(
    label((game.atlas.demo ? "Demo · " : "") + "Level " + el("level").textContent),
    node("h3", "", fmt(game.xp) + " XP  ·  " + game.data.streak + " day streak"),
    stats(game.atlas.items),
    group(
      "star-goal",
      badge("star"),
      node(
        "strong",
        "",
        game.atlas.regions.filter((r) => game.mastery(r).earned).length +
          " / " +
          game.atlas.regions.length +
          " zone stars",
      ),
    ),
    info(
      "Earn a gold star in each zone by opening and shelving five different links, or all of them in smaller collections.",
    ),
    info(
      "Each save is worth 1 XP. Revisit a link for 10 more and keep it on a shelf for another 15. Each link counts once per skill.",
    ),
    info(
      "Level up every 250 XP. Revisit, file or win a match each day to keep your streak going. Quests and streaks are saved in this browser.",
    ),
    button("Daily quests", quests, "primary"),
    button("See rankings", () => rankings()),
  );
}

function openLibrary(options = {}) {
  closeMenu();
  expedition.enter(options);
}
function quests() {
  const p = panel("quests", "Daily quests", "chest");
  p.append(label(game.data.streak + " day streak · Resets at midnight"));
  for (const q of game.quests) {
    const done = q.n >= q.goal;
    const b = button("", () => (q.id === "quiz" ? play() : openLibrary({ filter: q.id })), "task");
    const bar = node("span", "progress");
    const fill = node("i");
    fill.style.width = Math.min(100, (100 * q.n) / q.goal) + "%";
    bar.append(fill);
    b.append(
      badge({ visits: "compass", files: "books", quiz: "ship" }[q.id]),
      group(
        "task-copy",
        node("b", "", q.title),
        group("track-row", bar, node("small", "", Math.min(q.goal, q.n) + "/" + q.goal)),
      ),
      node("strong", "", "+" + q.reward + " XP"),
      icon(done ? "check" : "right"),
    );
    b.disabled = done;
    p.append(b);
  }
  if (!game.quests.length)
    p.append(info("Save a link in bookmarker to start your first quest."), anchor("Open bookmarker ↗", "/"));
  else
    p.append(
      info(
        "Open saved links, give them a shelf or match their titles to topics. Each save counts once per quest each day. Rewards are automatic.",
      ),
    );
  p.append(button("Explorer profile", profile, "text-link"));
}

function play() {
  const p = panel("play", "Island Match", "ship");
  if (game.topics.size < 2) {
    p.append(info("You’ll need saves in two different topics to play."), anchor("Open bookmarker ↗", "/"));
    return;
  }
  if (!quiz) {
    const count = Math.min(game.atlas.total, 5);
    p.append(
      badge("map"),
      node("h3", "", "Which topic fits?"),
      info("Match " + count + " saved titles to their topics. Get " + Math.ceil(count * 0.8) + " right to win."),
      label(game.data.today.quiz ? "Today’s reward earned" : "First win today  ·  +60 XP"),
      button(
        "Start round",
        () => {
          quiz = { deck: round(game), i: 0, score: 0 };
          play();
        },
        "primary",
      ),
    );
    return;
  }
  const { deck, i, score } = quiz;
  if (i === deck.length) {
    const won = score >= Math.ceil(deck.length * 0.8);
    p.append(
      badge(won ? "cup" : "compass"),
      node("h3", "", won ? "You know your bay!" : "Almost there!"),
      info(score + " of " + deck.length + " correct"),
      button(
        "Play again",
        () => {
          quiz = { deck: round(game), i: 0, score: 0 };
          play();
        },
        "primary",
      ),
      button("Review bookmarks", () => openLibrary()),
    );
    quiz = null;
    if (won && !game.data.today.quiz) act("quiz");
    return;
  }
  const { item, choices } = deck[i];
  p.append(
    label("Question " + (i + 1) + " / " + deck.length + "   ·   " + score + " correct"),
    node("h3", "", item.title),
  );
  const answers = group("answers");
  function showAnswer(id) {
    for (const b of answers.children) {
      b.disabled = true;
      if (b.dataset.topic === item.topicId) b.classList.add("correct");
      else if (b.dataset.topic === id) b.classList.add("wrong");
    }
    const next = button(
      i + 1 === deck.length ? "See results" : "Next question",
      () => {
        quiz.i++;
        delete quiz.answer;
        play();
      },
      "primary",
    );
    p.append(info(id === item.topicId ? "Correct!" : "It’s in " + item.topicName + "."), next);
    next.focus({ preventScroll: true });
  }
  for (const t of choices) {
    const b = button(t.name, () => {
      quiz.answer = t.id;
      if (t.id === item.topicId) {
        quiz.score++;
        chime();
      }
      showAnswer(t.id);
    });
    b.dataset.topic = t.id;
    answers.append(b);
  }
  p.append(answers);
  if (quiz.answer) showAnswer(quiz.answer);
}

function rankings(id = preferredTopic) {
  const p = panel("ranks", "Rankings", "cup");
  const topics = new Map([...game.topics.values()].map((t) => [t.id, t.name]));
  for (const joined of cloud?.joined || []) {
    if (!topics.has(joined)) topics.set(joined, TAXONOMY.find((t) => t.id === joined)?.name || joined);
  }
  if (!topics.size) {
    p.append(info("Save a link to unlock your first topic."), anchor("Open bookmarker ↗", "/"));
    return;
  }
  if (!topics.has(id)) id = topics.keys().next().value;
  preferredTopic = id;
  p.append(select("Ranking category", [...topics], id, rankings));
  const topic = game.topics.get(id);
  const scores = game.scores(topic?.items || []);
  const results = group("board");
  p.append(results);
  function show(rows, total) {
    results.replaceChildren(
      label(
        game.atlas.demo
          ? "Demo league · 99 simulated rivals"
          : fmt(total) + (total === 1 ? " player" : " players"),
      ),
    );
    const tabs = group("scores");
    const ranked = SKILLS.map((s, i) => rankBoard(rows, i).map((r) => ({ ...r, rank: r.ranks?.[i] ?? r.rank })));
    const me = ranked.map((board) => board.find((r) => r.mine));
    SKILLS.forEach((s, i) => {
      const b = button(
        "",
        () => {
          skill = i;
          show(rows, total);
        },
        "score",
      );
      b.setAttribute("aria-pressed", skill === i);
      b.append(node("strong", "", me[i] ? "#" + fmt(me[i].rank) : "—"), node("small", "", s));
      tabs.append(b);
    });
    results.append(tabs);
    const self = me[skill],
      list = ranked[skill];
    const n = self?.scores[skill] || 0;
    const caption = [
      "Active bookmarks in this category.",
      "Distinct saves you’ve opened, including visits in bookmarker.",
      "Distinct saves you’ve put on Bay shelves.",
    ][skill];
    results.append(info(caption + " Equal scores share a rank."));
    if (self) {
      const ahead = list.filter((r) => r.scores[skill] > n).at(-1);
      const target =
        ahead && self.rank <= 100 && (!skill || ahead.scores[skill] <= self.scores[0])
          ? " · " + (ahead.scores[skill] - n) + " more to tie #" + ahead.rank
          : "";
      results.append(
        button(
          "You · " + n + " " + SKILLS[skill].toLowerCase() + target + "  →",
          () => openLibrary({ topic: id, filter: skill === 1 ? "new" : skill === 2 ? "unsorted" : "" }),
          "your-rank",
        ),
      );
    }
    const table = group("league");
    for (const row of list.slice(0, 100)) {
      const line = group(
        "competitor" + (row.mine ? " me" : ""),
        node("b", "", "#" + row.rank),
        node("span", "", row.name + (row.mine && !game.atlas.demo ? " (you)" : "")),
        node("strong", "", row.scores[skill]),
      );
      if (row.rank <= 3) line.classList.add("medal");
      table.append(line);
    }
    results.append(table);
    const personal = table.querySelector(".me");
    if (personal && self.rank > 5) table.scrollTop = personal.offsetTop - 80;
    if (!total) results.append(info("No active saves on this board yet."));
    if (total > 100) results.append(info("Showing the top 100 and your rank."));
    if (!game.atlas.demo)
      results.append(info("Only your random alias and counts for this topic are visible to other players."));
  }

  if (game.atlas.demo) return show(demoBoard(id, scores), 100);
  const joined = cloud.joined.has(id);
  const joinable = TAXONOMY.some((t) => t.id === id);
  const server = cloud;
  async function toggle(e) {
    e.currentTarget.disabled = true;
    try {
      await server.membership(id, !joined);
      if (results.isConnected) rankings(id);
    } catch {
      if (results.isConnected) {
        membership.disabled = false;
        notify("Membership update failed. Refresh your library to retry.");
      }
    }
  }
  const membership = button(
    joined ? "Leave this leaderboard" : "Join " + topics.get(id) + " leaderboard",
    toggle,
    joined ? "text-link" : "primary",
  );
  if (joined) {
    p.append(membership);
    results.append(info("Loading rankings…"));
    server
      .board(id)
      .then((board) => {
        if (!results.isConnected) return;
        show(board.rows, board.total);
      })
      .catch(() =>
        results.replaceChildren(
          info("Live rankings are unavailable right now."),
          button("Retry", () => rankings(id)),
        ),
      );
  } else {
    results.append(label("Private scores"), stats(topic.items));
    if (!joinable) results.append(info("Custom and unfiled topics stay private."));
    else if (!server.ready)
      results.append(
        info("Live rankings are unavailable. Your progress stays on this device."),
        button("Retry sync", mine),
      );
    else
      results.append(
        info(
          "Join to share a random alias and your three counts for this topic with other participants. Your links, titles and account details stay private. Leave at any time.",
        ),
        membership,
      );
    results.append(button("Explore this topic", () => openLibrary({ topic: id })));
  }
}

el("bay").hidden = false;
const map = mapControls();
const expedition = createExpedition({
  map,
  closeMenu,
  game: () => game,
  group,
  button,
  select,
  anchor,
  act,
  notify,
  chime,
  profile,
  rankings,
  setTopic(id) {
    preferredTopic = id;
  },
});
el("cave-door").onclick = () => openLibrary();
updateSound();
demo();
el("account").onclick = account;
el("player").onclick = profile;
el("search").onclick = () => openLibrary({ focus: true });
el("library").onclick = () => openLibrary();
el("daily").onclick = el("quests").onclick = quests;
el("play").onclick = play;
el("ranks").onclick = () => rankings();
el("sound").onclick = () => {
  sound = !sound;
  updateSound();
  chime();
  try {
    storage.setItem("bm.bay.sound", sound ? "on" : "off");
  } catch {
    warnStorage();
  }
};
menu.querySelector(".close").onclick = closeMenu;
window.addEventListener("keydown", (e) => {
  if (e.ctrlKey || e.metaKey || e.altKey) return;
  if (!menu.hidden) {
    if (e.key === "Escape") closeMenu();
    return;
  }
  if (expedition.active) {
    expedition.keydown(e);
    return;
  }
  if (e.key === "/") {
    e.preventDefault();
    openLibrary({ focus: true });
  }
  if (e.key === "+" || e.key === "=") el("plus").click();
  if (e.key === "-") el("minus").click();
  if (e.key === "Escape") el("center").click();
});
function checkContext() {
  if (!game.atlas.demo && PalaceData.readSession(storage)?.user_id !== game.atlas.owner) return demo();
  if (game.rollover()) {
    updateHUD();
    if (activePanel === "quests") quests();
    if (expedition.active) expedition.refresh();
  }
}
window.addEventListener("storage", (e) => {
  if (e.key === PalaceData.SESSION_KEY || !e.key) checkContext();
  if (e.key === game.key && e.newValue) {
    game = new Game(game.atlas, storage, warnStorage);
    if (cloud) cloud.game = game;
    updateHUD();
    if (expedition.active) expedition.refresh();
    if (activePanel === "quests") quests();
  }
});
window.addEventListener("pageshow", (e) => {
  if (e.persisted) {
    if (game.atlas.demo) demo();
    else if (PalaceData.readSession(storage)?.user_id === game.atlas.owner) mine();
  }
  checkContext();
});
window.addEventListener("focus", checkContext);
window.addEventListener("online", () => cloud?.flush().catch(() => notify("Sync unavailable.")));
setInterval(checkContext, 30000);
if (params.has("mine") && PalaceData.readSession(storage)) mine();
