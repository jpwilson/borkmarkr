import { coastalBirds } from "./seabirds.js";

export const el = (id) => document.getElementById(id);
export function node(tag, cls = "", content) {
  const n = document.createElement(tag);
  if (cls) n.className = cls;
  if (content != null) n.textContent = content;
  return n;
}

const icons = {
  left: "M20 12H4m7-7-7 7 7 7",
  shuffle: "M3 6h3c5 0 7 12 12 12h3m-4-4 4 4-4 4M3 18h3q2 0 4-3m4-6q2-3 4-3h3m-4-4 4 4-4 4",
  layers: "m3 7 9-5 9 5-9 5zM3 12l9 5 9-5M3 17l9 5 9-5",
  filter: "M3 6h6m4 0h8M9 3v6m-6 9h11m4 0h3m-7-3v6",
  sunrise: "M2 18h20M6 18a6 6 0 1 1 12 0M12 3v5m-9 2 2 2m16-2-2 2M6 22h12",
  map: "M2 5l7-3 6 3 7-3v17l-7 3-6-3-7 3zM9 2v17m6-14v17",
  badge: "M12 2l9 5v10l-9 5-9-5V7Z",
  play: "M6 3l14 9-14 9Z",
  orbit: "M18 8a7 7 0 1 0 .7 6M8 9c-5 3-7 5-6 7 1 2 8 1 13-1s8-5 7-7c-.3-1-2-1-4-1",
  eye: "M2 12q10-15 20 0-10 15-20 0ZM15 12a3 3 0 1 1-6 0 3 3 0 1 1 6 0Z",
  invisible: "M2 2l20 20M4 9l-2 3q6 9 14 6m4-3 2-3Q16 3 8 6",
  books: "M3 4h4v16H3zm5 0h4v16H8zm6 1 4-1 4 15-4 1ZM3 8h4m1 8h4",
  cup: "M6 3h12v4q0 8-6 8T6 7Zm0 2H2q0 7 5 7m11-7h4q0 7-5 7m-5 3v5M7 21h10",
  ship: "M3 15h18l-3 5H6ZM11 2 4 12h7Zm3 3v7h6Z",
  compass: "M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0Zm-5-5-3 7-7 3 3-7ZM10 10l4 4",
  star: "m12 2 3 6 7 1-5 5 1 7-6-3-6 3 1-7-5-5 7-1Z",
  down: "M6 9l6 6 6-6",
  right: "M9 5l7 7-7 7",
  close: "M6 6l12 12M18 6L6 18",
  plus: "M12 5v14M5 12h14",
  minus: "M5 12h14",
  check: "M4 12l5 5L20 6",
  center: "M12 2v5m0 10v5M2 12h5m10 0h5M20 12a8 8 0 1 1-16 0 8 8 0 1 1 16 0Z",
  external: "M7 17 18 6M7 6h11v11",
  search: "M17 10a7 7 0 1 1-14 0 7 7 0 1 1 14 0Zm-2 5 6 6",
  sound: "M3 9h4l5-5v16l-5-5H3zM16 8q4 4 0 8m3-11q7 7 0 14",
  mute: "M3 9h4l5-5v16l-5-5H3zM16 10l5 5m0-5-5 5",
  bookmark: "M6 3h12v18l-6-4-6 4Z",
  flag: "M5 21V4c5-5 8 5 15 0v10c-7 5-10-5-15 0",
};
icons.chest = icons.flag;
export function icon(name) {
  const ns = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(ns, "svg");
  svg.setAttribute("viewBox", "0 0 24 24");
  svg.setAttribute("aria-hidden", "true");
  svg.setAttribute("class", "glyph");
  const path = document.createElementNS(ns, "path");
  path.setAttribute("d", icons[name] || icons.bookmark);
  svg.append(path);
  return svg;
}

// Each pin points to the same landmark in the landscape, square and portrait views.
// The order matches SITES in island-layout.js.
const landmarks = [
  [41, 19, 41, 30, 45, 39],
  [83, 36, 82, 39, 83, 45],
  [58, 49, 58, 49, 62, 50],
  [40, 43, 40, 44, 40, 50],
  [18, 44, 18, 43, 17, 46],
  [19, 64, 19, 58, 20, 58],
  [73, 73, 73, 65, 78, 62],
  [17, 23, 17, 31, 17, 38],
  [58, 30, 58, 33, 66, 38],
];

let loadWorld;
export function drawIslands(atlas, visit) {
  const pins = el("destinations");
  pins.replaceChildren();
  atlas.regions.forEach((region, i) => {
    const [x, y, tx, ty, u, v] = landmarks[i];
    const b = node("button", "island");
    b.style.cssText =
      "--x:" + x + "%;--y:" + y + "%;--tx:" + tx + "%;--ty:" + ty + "%;--u:" + u + "%;--v:" + v + "%";
    const star = node("i", "art star");
    star.append(icon("star"));
    star.hidden = true;
    const pill = node("span", "pin");
    pill.append(node("b", "", region.name), node("span", "count", region.total), star);
    b.append(pill);
    b.onclick = () => visit(region);
    const warm = () => import("./bay-expedition.js").then(({ preload }) => preload(i));
    b.addEventListener("pointerenter", warm, { once: true });
    b.addEventListener("focus", warm, { once: true });
    pins.append(b);
  });
  loadWorld({ atlas, visit });
}

export function mapControls() {
  document.querySelectorAll("#bay [data-icon]").forEach((e) => e.append(icon(e.dataset.icon)));
  let live,
    ticket = 0,
    timer;
  const world = el("world"),
    status = el("world-status"),
    toggle = el("orbit");
  const labels = el("toggle-pins");
  function setLabels(hidden) {
    view.classList.toggle("clean", hidden);
    labels.setAttribute("aria-pressed", hidden);
    labels.title = hidden ? "Show labels" : "Hide labels";
    labels.setAttribute("aria-label", labels.title);
    labels.replaceChildren(icon(hidden ? "invisible" : "eye"));
  }
  labels.onclick = () => setLabels(!view.classList.contains("clean"));
  function message(text) {
    clearTimeout(timer);
    status.textContent = text;
    status.hidden = false;
    timer = setTimeout(() => (status.hidden = true), 4000);
  }
  function spin(auto) {
    toggle.setAttribute("aria-pressed", auto);
    toggle.querySelector("span").textContent = auto ? "Pause" : "Orbit";
    toggle.title = auto ? "Pause orbit" : "Slowly circle the island";
    if (live) live.auto = auto;
  }
  function syncLabels() {
    if (!live) return;
    for (const [i, label] of [...el("orbit-labels").children].entries()) {
      const pin = el("destinations").children[i];
      label.title = pin.title;
      label.setAttribute("aria-label", pin.getAttribute("aria-label"));
      label.querySelector(".star")?.remove();
      label.append(pin.querySelector(".star").cloneNode(true));
    }
  }
  function reset() {
    spin(false);
    setLabels(false);
    live?.home();
    zoom(1);
  }
  toggle.onclick = () => spin(!live?.auto);
  loadWorld = async (dataset) => {
    const seq = ++ticket;
    live?.destroy();
    live = null;
    reset();
    world.hidden = true;
    chart.hidden = false;
    view.classList.add("preparing");
    toggle.disabled = true;
    message("Preparing the 3D island…");
    try {
      const { openOrbit } = await import("./bay-orbit.js");
      const start = await openOrbit();
      if (seq !== ticket) return;
      live = start(el("orbit-scene"), el("orbit-labels"), dataset);
      world.hidden = false;
      chart.hidden = true;
      toggle.disabled = false;
      toggle.hidden = false;
      syncLabels();
      render();
      message("Drag to turn · Scroll or pinch to zoom");
    } catch (error) {
      console.warn("3D view unavailable", error);
      toggle.hidden = true;
      message("WebGL unavailable · Explore the illustrated map");
    } finally {
      if (seq === ticket) view.classList.remove("preparing");
    }
  };
  const chart = el("chart"),
    view = el("viewport");
  coastalBirds(chart, el("panel"));
  let scale = 1,
    x = 0,
    y = 0,
    dragged = false,
    start;
  const pointers = new Map();
  const distance = () => {
    const [a, b] = pointers.values();
    return b ? Math.hypot(a.x - b.x, a.y - b.y) : 0;
  };
  function render() {
    if (live) {
      live.render();
      el("minus").disabled = live.scale <= 1;
      el("plus").disabled = live.scale >= 4.5;
      return;
    }
    const edgeX = (view.clientWidth * (scale - 1)) / 2;
    const edgeY = (view.clientHeight * (scale - 1)) / 2;
    x = Math.min(edgeX, Math.max(-edgeX, x));
    y = Math.min(edgeY, Math.max(-edgeY, y));
    chart.style.transform = "translate(" + x + "px," + y + "px) scale(" + scale + ")";
    chart.style.setProperty("--inv", 1 / scale);
    view.classList.toggle("zoomed", scale > 1);
    el("minus").disabled = scale <= 1;
    el("plus").disabled = scale >= 2.5;
  }
  function zoom(k, cx = innerWidth / 2, cy = innerHeight / 2) {
    if (live) {
      if (live.auto) spin(false);
      live.zoomAt(Math.min(4.5, Math.max(1, k)), cx, cy);
      render();
      return;
    }
    const next = Math.min(2.5, Math.max(1, k));
    x += (x - cx + innerWidth / 2) * (next / scale - 1);
    y += (y - cy + innerHeight / 2) * (next / scale - 1);
    scale = next;
    render();
  }
  el("plus").onclick = () => zoom((live?.scale ?? scale) + 0.5);
  el("minus").onclick = () => zoom((live?.scale ?? scale) - 0.5);
  el("center").onclick = el("map").onclick = reset;
  window.addEventListener("resize", () => {
    live?.resize();
    render();
  });
  view.addEventListener(
    "wheel",
    (e) => {
      if (e.metaKey) return;
      e.preventDefault();
      zoom((live?.scale ?? scale) * Math.exp(-e.deltaY / (e.ctrlKey ? 120 : 600)), e.clientX, e.clientY);
    },
    { passive: false },
  );
  view.addEventListener("pointerdown", (e) => {
    if (live?.auto) spin(false);
    dragged = pointers.size > 0;
    pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
    start = {
      x,
      y,
      px: e.clientX,
      py: e.clientY,
      d: distance(),
      scale: live?.scale ?? scale,
      az: live?.az,
      pol: live?.pol,
    };
    e.target.setPointerCapture(e.pointerId);
  });
  view.addEventListener("pointermove", (e) => {
    if (!pointers.has(e.pointerId)) {
      if (live && e.target === el("orbit-scene") && e.pointerType === "mouse") live.hover(e.clientX, e.clientY);
      return;
    }
    pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
    if (pointers.size === 2 && start.d) {
      const [a, b] = pointers.values();
      zoom((start.scale * distance()) / start.d, (a.x + b.x) / 2, (a.y + b.y) / 2);
    } else if (pointers.size === 1 && !start.d) {
      const dx = e.clientX - start.px,
        dy = e.clientY - start.py;
      if (Math.hypot(dx, dy) > 6) dragged = true;
      if (dragged) {
        if (live) {
          live.az = start.az - dx * 0.005;
          live.pol = Math.min(1.45, Math.max(0.12, start.pol - dy * 0.004));
        } else {
          x = start.x + dx;
          y = start.y + dy;
        }
        render();
      }
    }
  });
  for (const type of ["pointerup", "pointercancel", "lostpointercapture"]) {
    view.addEventListener(type, (e) => pointers.delete(e.pointerId));
  }
  view.addEventListener(
    "click",
    (e) => {
      if (dragged && e.detail && !e.target.closest(".zone-label")) e.stopPropagation();
      else if (live && e.target === el("orbit-scene")) live.pick(e.clientX, e.clientY);
    },
    true,
  );
  render();
  return {
    syncLabels,
    travel(index, duration, returning) {
      status.hidden = true;
      if (live) {
        spin(false);
        live.travel(index, duration, returning);
        return;
      }
      const pin = (index === -1 ? el("cave-door") : el("destinations").children[index]) || el("cave-door");
      const rect = pin.getBoundingClientRect();
      const dx = innerWidth / 2 - (rect.left + rect.width / 2);
      const dy = innerHeight / 2 - rect.bottom;
      const zoom = 3.85;
      const path = [
        { transform: "none" },
        { transform: "translate(" + dx * zoom + "px," + dy * zoom + "px) scale(" + zoom + ")" },
      ];
      view.getAnimations().forEach((a) => a.cancel());
      if (duration)
        view.animate(path, {
          duration,
          direction: returning ? "reverse" : "normal",
          easing: "cubic-bezier(.6,.04,.67,.92)",
        });
    },
  };
}
