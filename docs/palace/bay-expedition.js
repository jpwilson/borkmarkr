import { el, node, icon } from "./bay-map.js";
import { SITES } from "./island-layout.js";
import { SHELVES } from "./bay-game.js";

// A few clearings per view. The positions are the contact points of the
// beacons, in percentages of the photographed landscape. The last point is
// a collectible. Narrow screens recompose the route around the center crop.
const places = {
  temple: [
    [17, 54],
    [34, 69],
    [52, 43],
    [72, 56],
    [86, 71],
    [53, 58],
  ],
  volcano: [
    [14, 62],
    [35, 52],
    [51, 70],
    [68, 44],
    [86, 62],
    [56, 33],
  ],
  karst: [
    [14, 54],
    [33, 70],
    [48, 46],
    [67, 61],
    [85, 51],
    [60, 33],
  ],
  river: [
    [14, 60],
    [33, 48],
    [47, 69],
    [64, 44],
    [82, 64],
    [54, 49],
  ],
  falls: [
    [14, 61],
    [31, 42],
    [48, 65],
    [69, 51],
    [86, 69],
    [55, 38],
  ],
  swamp: [
    [14, 60],
    [32, 48],
    [48, 68],
    [65, 49],
    [84, 63],
    [53, 52],
  ],
  lagoon: [
    [15, 54],
    [32, 68],
    [49, 45],
    [66, 65],
    [83, 47],
    [55, 58],
  ],
  highland: [
    [14, 54],
    [30, 70],
    [44, 45],
    [65, 63],
    [84, 49],
    [52, 54],
  ],
  crater: [
    [14, 59],
    [33, 44],
    [48, 68],
    [66, 49],
    [83, 64],
    [51, 49],
  ],
  cave: [
    [14, 53],
    [32, 69],
    [48, 46],
    [66, 64],
    [84, 48],
    [54, 60],
  ],
};
const url = (site) => new URL("art/places/" + site + ".webp", import.meta.url).href;
const date = new Intl.DateTimeFormat("en", { month: "short", day: "numeric", year: "numeric" });
const motion = matchMedia("(prefers-reduced-motion: reduce)");
const placeAt = (index) => SITES[index]?.id || "cave";
export function preload(index) {
  if (navigator.connection?.saveData) return;
  const img = new Image();
  img.fetchPriority = "low";
  img.src = url(placeAt(index));
}

export function matches(game, libraryOptions) {
  const { topic, filter, q, sort } = libraryOptions;
  const d = game.data.today;
  const query = q.trim().toLowerCase();
  const items = game.atlas.items.filter((i) => {
    if (topic === "more" ? i.regionId !== "more" : topic && topic !== i.topicId) return false;
    const { visited, shelf } = game.status(i);
    if ((filter === "new" && visited) || (filter === "unsorted" && shelf)) return false;
    if (
      (filter === "visits" && (!i.hasLink || d.visits.includes(i.key))) ||
      (filter === "files" && d.files.includes(i.key))
    )
      return false;
    if (SHELVES.includes(filter) && shelf !== filter) return false;
    return (
      !query ||
      [i.title, i.topicName, i.sourceLabel, i.district, i.url].some((s) =>
        String(s || "")
          .toLowerCase()
          .includes(query),
      )
    );
  });
  if (sort === "new") items.sort((a, b) => (b.at || 0) - (a.at || 0));
  if (sort === "az") items.sort((a, b) => a.title.localeCompare(b.title));
  if (filter === "files") items.sort((a, b) => +!!game.status(a).shelf - +!!game.status(b).shelf);
  if (filter === "visits") items.sort((a, b) => +game.status(a).visited - +game.status(b).visited);
  if (sort === "queue") {
    const positions = new Map(game.queue().map((k, i) => [k, i]));
    items.sort((a, b) => positions.get(a.key) - positions.get(b.key));
  }

  return items;
}

export function createExpedition({
  map,
  game: getGame,
  group,
  button,
  select,
  anchor,
  act,
  notify,
  chime,
  profile,
  rankings,
  setTopic,
  closeMenu,
}) {
  const view = el("expedition"),
    island = el("overlook"),
    backdrop = el("landscape"),
    hud = el("scene-hud");
  const pins = el("waypoints"),
    tools = el("scene-tools"),
    relic = el("relic"),
    info = el("readout"),
    actions = el("scene-actions");
  let viewer, pendingStart;
  let active = false,
    locationIndex = -1,
    options,
    focusBefore,
    items = [],
    current = 0,
    input,
    topicName,
    region;
  let epoch = 0,
    exitTimer,
    waiting,
    pointCount = 0;
  const stateTag = "bmInJungle";
  function compact() {
    return innerWidth < 680 || innerHeight < 520;
  }
  function control(name, glyph, fn, cls = "") {
    const b = button("", fn, cls);
    b.title = name;
    b.setAttribute("aria-label", name);
    b.append(icon(glyph));
    return b;
  }
  function field(cls, control, glyph) {
    const g = group(cls);
    if (glyph) g.append(icon(glyph));
    g.append(control, icon("down"));
    return g;
  }
  function showPlace(index, first) {
    const serial = ++epoch;
    clearTimeout(pendingStart);
    viewer?.stop();
    clearTimeout(exitTimer);
    const id = placeAt(index);
    const ms = motion.matches ? 0 : first ? 1120 : 480;
    view.dataset.site = id;
    view.hidden = false;
    island.inert = true;
    if (first) {
      island.classList.add("descending");
      map.travel(index, ms, false);
    }
    const img = new Image();
    img.alt = "";
    img.draggable = false;
    img.decoding = "async";
    img.fetchPriority = "high";
    img.src = url(id);
    const previous = backdrop.lastElementChild;
    const loaded = img.decode().catch(() => {
      img.src = el("sea").currentSrc;
    });
    const start = performance.now();
    const reveal = () => {
      if (epoch !== serial) return;
      const delay = first ? Math.max(0, ms * 0.37 - (performance.now() - start)) : 0;
      backdrop.append(img);
      if (first) {
        view.getAnimations().forEach((a) => a.cancel());
        if (ms) view.animate([{ opacity: 0 }, { opacity: 1 }], { duration: ms * 0.56, delay, fill: "backwards" });
        view.classList.remove("waiting");
      }
      if (ms) {
        const a = img.animate(
          [
            { opacity: first ? 1 : 0, transform: "scale(1.085)" },
            { opacity: 1, offset: 0.55 },
            { opacity: 1, transform: "scale(1)" },
          ],
          { duration: ms * 0.84, delay, fill: "backwards", easing: "cubic-bezier(.16,.55,.25,1)" },
        );
        a.onfinish = () => {
          if (previous) previous.remove();
        };
        hud.animate(
          [
            { opacity: 0, transform: "translateY(9px)" },
            { opacity: 1, transform: "none" },
          ],
          { duration: ms * 0.35, delay: delay + ms * 0.39, fill: "backwards" },
        );
      } else previous?.remove();
      const activate = async () => {
        if (epoch !== serial || el("world").hidden) return;
        try {
          // Keep the texture source out of layout. Three uses image.width
          // for allocation, while WebGL uploads the intrinsic dimensions.
          const source = new Image();
          source.src = img.currentSrc || img.src;
          const [{ placeView }] = await Promise.all([import("./place-view.js"), source.decode()]);
          if (epoch !== serial) return;
          viewer ??= placeView();
          viewer.start(source);
        } catch (error) {
          viewer?.stop();
          console.warn("Interior camera unavailable", error);
        }
      };
      pendingStart = setTimeout(() => img.decode().then(activate, () => {}), delay + ms * 0.84);
      for (const layer of [...backdrop.children]) if (layer !== img && layer !== previous) layer.remove();
    };
    if (first) view.classList.add("waiting");
    // On slow connections let the controls work while the photo loads.
    Promise.race([loaded, new Promise((resolve) => setTimeout(resolve, first ? 850 : 450))]).then(reveal);
  }
  function enter(config = {}) {
    const game = getGame();
    const first = !active;
    if (first) {
      focusBefore = document.activeElement;
      if (!history.state?.[stateTag]) history.pushState({ [stateTag]: true }, "");
      chime();
    }
    active = true;
    clearTimeout(waiting);
    options = { topic: "", q: "", filter: "", sort: "new", ...config };
    const topic = game.topics.get(options.topic);
    region = game.atlas.regions.find((r) => r.id === (topic?.items[0].regionId || options.topic));
    const index = game.atlas.regions.indexOf(region);
    topicName = topic?.name || region?.name || "Library";
    if (topic) setTopic(topic.id);
    if (first || locationIndex !== index) showPlace(index, first);
    locationIndex = index;
    el("place-name").textContent = SITES[index]?.name || "The hidden archive";
    const list = [...game.topics.values()].map((t) => [t.id, t.name]);
    if (game.atlas.regions.some((r) => r.id === "more")) list.push(["more", "More topics"]);
    const jump = select("Topic", [["", "All topics"], ...list], options.topic, (id) =>
      enter({ ...options, topic: id }),
    );
    const name = node("h2", "", topicName);
    name.title = topicName;
    el("topic-picker").replaceChildren(name, icon("down"), jump);
    input = node("input");
    input.type = "search";
    input.setAttribute("aria-label", "Search bookmarks");
    input.placeholder = options.topic ? "Search " + topicName : "Search all saves";
    input.value = options.q;
    input.oninput = () => {
      options.q = input.value;
      refresh(true);
    };
    const filter = select(
      "Show bookmarks",
      [
        ["", "All saves"],
        ["new", "Never revisited"],
        ["unsorted", "No shelf"],
        ...SHELVES.map((s) => [s, s]),
        ["visits", "To revisit today"],
        ["files", "To file today"],
      ],
      options.filter,
      (v) => {
        options.filter = v;
        options.sort = v === SHELVES[0] ? "queue" : "new";
        updateSort();
        refresh(true);
      },
    );
    const sort = select(
      "Sort order",
      [
        ["new", "Newest"],
        ["old", "Oldest"],
        ["az", "A to Z"],
      ],
      options.sort,
      (v) => {
        options.sort = v;
        refresh(true);
      },
    );
    function updateSort() {
      const order = sort.querySelector('option[value="queue"]');
      if (options.filter === SHELVES[0] && !order) sort.add(new Option("My order", "queue"), 0);
      if (options.filter !== SHELVES[0]) order?.remove();
      sort.value = options.sort;
    }
    updateSort();
    const surprise = control(
      "Surprise me",
      "shuffle",
      () => {
        const pool = items.filter((i, n) => i.hasLink && n !== current);
        if (!pool.length) return notify("No other links here.");
        pick(items.indexOf(pool[Math.floor(Math.random() * pool.length)]));
      },
      "random",
    );
    surprise.append(node("span", "", "Surprise me"));
    tools.replaceChildren(
      group("query", icon("search"), input),
      field("filter-by", filter),
      field("sort-by", sort),
      surprise,
    );
    current = 0;
    refresh(true, config.key);
    (config.focus ? input : el("island-back")).focus({ preventScroll: true });
  }

  function stats() {
    const game = getGame();
    const all = game.topics.get(options.topic)?.items || region?.items || game.atlas.items;
    const [total, visited, filed] = game.scores(all);
    const stat = (n, caption) => {
      const block = group("tally", node("b", "", n), node("small", "", " / " + total), node("span", "", caption));
      block.style.setProperty("--fraction", (total ? (100 * n) / total : 0) + "%");
      return block;
    };
    const host = el("expedition-stats");
    const board = control(
      "Rankings",
      "cup",
      () => rankings(options.topic === "more" || !options.topic ? undefined : options.topic),
      "scene-ranks",
    );
    board.append(node("span", "", "Rankings"));
    host.replaceChildren(stat(visited, "Revisited"), stat(filed, "Organized"));
    if (region) {
      const { earned, count, goal } = game.mastery(region);
      if (goal) {
        const star = control(
          earned ? "Zone star earned" : Math.min(count, goal) + " of " + goal + " opened and shelved",
          "star",
          profile,
          "zone-star",
        );
        star.append(node("span", "", earned ? "Earned" : count + " / " + goal));
        host.append(star);
      }
    }
    host.append(board);
    const finds = game.data.discoveries || [];
    const found = finds.includes(placeAt(locationIndex));
    const count = game.atlas.regions.filter((_, i) => finds.includes(placeAt(i))).length;
    relic.hidden = found || !region;
    const hint = control(
      found ? "Compass piece found" : "Find the hidden compass piece",
      "compass",
      () => {
        if (!found) {
          notify("Follow the golden glint to find a compass piece.");
          relic.classList.add("revealed");
          setTimeout(() => relic.classList.remove("revealed"), 4200);
        } else
          notify(
            count === game.atlas.regions.length
              ? "Compass complete! The archive remembers every discovery."
              : count + " of " + game.atlas.regions.length + " pieces found. Look for glints in the other zones.",
          );
      },
      "hint-relic",
    );
    hint.append(node("span", "", count + " / " + game.atlas.regions.length));
    if (game.atlas.total) host.append(hint);
  }
  relic.append(icon("compass"));
  relic.onclick = () => {
    const game = getGame();
    const discoveries = (game.data.discoveries ??= []);
    const key = placeAt(locationIndex);
    if (!region || discoveries.includes(key)) return;
    discoveries.push(key);
    game.save();
    revealCount();
    chime(true);
    stats();
    el("island-back").focus({ preventScroll: true });
  };
  function revealCount() {
    const game = getGame();
    const n = game.atlas.regions.filter((_, i) => game.data.discoveries.includes(placeAt(i))).length;
    notify(
      n === game.atlas.regions.length
        ? "Compass complete! Explore the glowing sea cave."
        : "Compass piece found · " + n + " / " + game.atlas.regions.length,
    );
  }
  function refresh(reset = false, key) {
    if (!active) return;
    clearTimeout(waiting);
    const preserve = key || (!reset && items[current]?.key);
    items = matches(getGame(), options);
    const target = preserve ? items.findIndex((i) => i.key === preserve) : -1;
    current = target >= 0 ? target : Math.max(0, Math.min(reset ? 0 : current, items.length - 1));
    stats();
    draw();
  }
  function pick(index, focus = false) {
    if (!items.length) return;
    const before = Math.floor(current / pointCount);
    current = (index + items.length) % items.length;
    if (before !== Math.floor(current / pointCount)) draw();
    else {
      pins
        .querySelectorAll(".waypoint")
        .forEach((b) => b.setAttribute("aria-pressed", Number(b.dataset.index) === current));
      detail();
    }
    viewer?.focus();
    if (focus) pins.querySelector('[aria-pressed="true"]')?.focus({ preventScroll: true });
  }
  function draw() {
    const small = compact();
    pointCount = small ? 3 : 5;
    const start = Math.floor(current / pointCount) * pointCount;
    const shown = items.slice(start, start + pointCount);
    const points = places[placeAt(locationIndex)];
    const anchors = small
      ? [
          [24, 49],
          [73, 57],
          [41, 71],
        ]
      : points;
    pins.replaceChildren();
    const game = getGame();
    if (!shown.length) {
      const clear = game.atlas.total
        ? button("Clear filters", () => enter({ topic: options.topic }), "secondary")
        : anchor("Open bookmarker ↗", "/");
      pins.append(
        group("no-saves", node("h3", "", game.atlas.total ? "No matching saves" : "Your archive is empty"), clear),
      );
    }
    shown.forEach((item, j) => {
      const index = start + j;
      const [x, y] = anchors[j];
      const { visited, shelf } = game.status(item);
      const b = button("", () => pick(index), "waypoint");
      b.dataset.index = index;
      b.dataset.x = x;
      b.dataset.y = y;
      b.setAttribute("aria-pressed", index === current);
      b.setAttribute("aria-label", item.title + (visited ? ", revisited" : "") + (shelf ? ", " + shelf : ""));
      b.title = item.title;
      const mark = node("i", "waymark" + (visited ? " seen" : ""));
      mark.append(icon(visited ? "check" : "bookmark"));
      const title = node("span", "way-title", item.title);
      b.append(title, mark, node("i", "beam"));
      b.style.setProperty("--wx", x + "%");
      b.style.setProperty("--wy", y + "%");
      b.style.setProperty("--i", j);
      pins.append(b);
    });
    const [u, v] = small ? [52, 41] : points[5];
    relic.style.left = u + "%";
    relic.style.top = v + "%";
    relic.dataset.x = u;
    relic.dataset.y = v;
    viewer?.layout();
    detail();
  }
  function detail() {
    const item = items[current];
    const nav = el("trail-nav");
    info.replaceChildren();
    actions.replaceChildren();
    nav.replaceChildren();
    if (!item) return;
    const game = getGame();
    const { visited, shelf } = game.status(item);
    const meta = [item.topicName, item.district, item.sourceLabel, item.at ? date.format(item.at) : null].filter(
      Boolean,
    );
    const caption = node("small", "source", [...new Set(meta)].join(" · "));
    const seen = node(
      "span",
      visited ? "visited" : "unseen",
      !item.hasLink ? "Link unavailable" : visited ? "Revisited" : "New to you",
    );
    const title = node("h3", "", item.title);
    title.title = item.title;
    info.append(group("byline", seen, caption), title);
    const open = item.hasLink
      ? anchor("Open link", item.url, "original")
      : node("span", "offline-link", "Unavailable");
    if (item.hasLink) {
      open.target = "_blank";
      open.rel = "noopener noreferrer";
      open.append(icon("external"));
      open.title = game.atlas.demo ? "Search for this sample title" : "Open original";
      function opened() {
        act("visits", item);
        stats();
        const mark = pins.querySelector('[aria-pressed="true"] .waymark');
        if (mark) {
          mark.classList.add("seen");
          mark.replaceChildren(icon("check"));
        }
        seen.className = "visited";
        seen.textContent = "Revisited";
        if (["new", "visits"].includes(options.filter)) {
          clearTimeout(waiting);
          waiting = setTimeout(() => refresh(), 120);
        }
      }
      open.onclick = opened;
      open.onauxclick = (e) => {
        if (e.button === 1) opened();
      };
    }
    const shelfMenu = select(
      "Shelf for " + item.title,
      [["", "Set shelf"], ...SHELVES.map((s) => [s, s])],
      shelf,
      (value) => {
        act("files", item, value);
        if (["files", "unsorted", ...SHELVES].includes(options.filter)) refresh();
        else {
          stats();
          shelfMenu.parentElement.classList.toggle("filed", !!value);
        }
      },
    );
    if (options.sort === "queue") {
      const move = (delta, direction) => {
        const b = control(
          "Move " + item.title + " " + direction,
          "down",
          () => {
            const other = items[current + delta];
            if (!other) return;
            game.swap(item, other);
            refresh();
            actions
              .querySelector(".move:" + (delta < 0 ? "first-child" : "last-child"))
              ?.focus({ preventScroll: true });
          },
          "move",
        );
        b.disabled = !items[current + delta];
        return b;
      };
      actions.append(group("order", move(-1, "up"), move(1, "down")));
    }
    actions.append(field("shelf" + (shelf ? " filed" : ""), shelfMenu, "layers"), open);
    const prev = control("Previous save", "left", () => pick(current - 1, true));
    const next = control("Next save", "left", () => pick(current + 1, true));
    prev.disabled = next.disabled = items.length < 2;
    const counter = group(
      "trail-progress",
      node("span", "", current + 1 + " / " + items.length),
      node("small", "", items.length === 1 ? "save" : "saves"),
    );
    counter.setAttribute("aria-live", "polite");
    nav.append(prev, counter, next);
  }

  function leave(immediate = false) {
    clearTimeout(waiting);
    clearTimeout(exitTimer);
    const wasOpen = active;
    active = false;
    epoch++;
    clearTimeout(pendingStart);
    const duration = !wasOpen || immediate || motion.matches ? 0 : 760;
    if (wasOpen) map.travel(locationIndex, duration, true);
    view.getAnimations().forEach((a) => a.cancel());
    view.classList.remove("waiting");
    view.inert = true;
    const finish = () => {
      viewer?.stop();
      view.hidden = true;
      view.inert = false;
      view.removeAttribute("data-site");
      for (const host of [
        pins,
        tools,
        actions,
        info,
        backdrop,
        el("topic-picker"),
        el("trail-nav"),
        el("expedition-stats"),
      ])
        host.replaceChildren();
      items = [];
      input = null;
      region = null;
      options = null;
      island.classList.remove("descending");
      island.inert = false;
      if (!immediate) focusBefore?.focus({ preventScroll: true });
      focusBefore = null;
    };
    if (duration) {
      view.animate([{ opacity: 1 }, { opacity: 0 }], { duration: duration * 0.74, fill: "forwards" });
      exitTimer = setTimeout(finish, duration);
    } else finish();
  }
  function back() {
    leave();
    if (history.state?.[stateTag]) history.back();
  }
  el("island-back").onclick = back;
  window.addEventListener("popstate", () => {
    closeMenu();
    if (active) leave();
    else if (history.state?.[stateTag]) enter();
  });
  window.addEventListener("resize", () => {
    if (active) draw();
  });
  let start;
  pins.addEventListener(
    "touchstart",
    (e) => {
      start = e.touches.length === 1 && !(viewer?.zoom > 1) ? e.touches[0].clientX : null;
    },
    { passive: true },
  );
  pins.addEventListener(
    "touchend",
    (e) => {
      if (start === null || viewer?.zoom > 1) return;
      const movement = start - e.changedTouches[0].clientX;
      start = null;
      if (Math.abs(movement) > 55) pick(current + Math.sign(movement));
    },
    { passive: true },
  );
  function keydown(e) {
    if (e.key === "Escape") {
      if (e.target === input && input.value) {
        e.preventDefault();
        input.value = "";
        input.oninput();
        return;
      }
      back();
      return;
    }
    if (e.target.matches("input,select")) return;
    if (e.key === "+" || e.key === "=") el("place-camera").querySelector(".closer").click();
    if (e.key === "-") el("place-camera").querySelector(".further").click();
    if (e.key === "0") viewer?.reset();
    if (e.key === "/") {
      e.preventDefault();
      input.focus();
      return;
    }
    if (e.key === "ArrowRight" || e.key === "ArrowLeft") {
      e.preventDefault();
      pick(current + (e.key === "ArrowRight" ? 1 : -1), true);
    }
    if (e.key === "PageDown" || e.key === "PageUp") {
      e.preventDefault();
      pick(Math.max(0, Math.min(items.length - 1, current + (e.key === "PageDown" ? 1 : -1) * pointCount)), true);
    }
  }
  return {
    get active() {
      return active;
    },
    enter,
    refresh,
    keydown,
    reset() {
      leave(true);
      if (history.state?.[stateTag]) history.replaceState(null, "");
    },
  };
}
