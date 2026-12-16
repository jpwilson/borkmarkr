// The free camera uses the tour's actual mesh, beacons, labels and camera
// model. The illustrated chart remains available if the renderer cannot start.
import { Vector3 } from "three";
import { preload } from "./bay-expedition.js";
import { IslandScene, loadSurface } from "./island-scene.js";
import { computeIsland, mix, clearanceAt, zoneField } from "./island-layout.js";
import { zonePose, overviewPose, explorerPose, orbitFromView } from "./island-tour.js";

export async function openOrbit() {
  await loadSurface();
  return start;
}

function start(canvas, labelHost, { atlas, visit }) {
  const layout = computeIsland(atlas);
  const scene = new IslandScene({ canvas, labelHost, layout });
  function initial() {
    const wide = innerWidth / innerHeight;
    const base = orbitFromView(overviewPose(layout));
    base.target = { x: wide < 0.74 ? 87 : 156, y: 268, z: 70 };
    base.dist *= wide < 1 ? Math.min(1.74, Math.pow(1 / wide, 0.83)) : Math.max(0.85, Math.pow(1.45 / wide, 0.35));
    base.pol = wide < 1 ? 0.92 : 1.315;
    return base;
  }
  const camera = initial();
  camera.scale = 1;
  const reduce = matchMedia("(prefers-reduced-motion: reduce)");
  const panel = document.getElementById("panel");
  const place = document.getElementById("expedition");
  let flight;
  let frame,
    elapsed = 0,
    last,
    dirty = true,
    slow = 0;
  const frames = {
    highland: [-840, 912, -160],
    volcano: [-390, 898, -310],
    swamp: [-865, 181, 635],
    river: [-430, 441, 174],
    temple: [150, 389, 451],
    falls: [-980, 358, 264],
    lagoon: [621, 257, 960],
    karst: [1130, 452, 100],
    crater: [380, 690, -740],
  };
  const poses = {
    highland: [
      [-608, 906, 245],
      [-820, 760, -159],
    ],
    falls: [
      [-771, 315, 713],
      [-817, 305, 169],
    ],
    river: [
      [-493, 445, 599],
      [-474, 300, 185],
    ],
    swamp: [
      [-944, 191, 1061],
      [-829, 54, 688],
    ],
    lighthouse: [
      [1170, 465, 762],
      [770, 398, 368],
    ],
    lagoon: [
      [822, 142, 1432],
      [653, 66, 1017],
    ],
    temple: [
      [244, 359, 912],
      [150, 230, 448],
    ],
    karst: [
      [1750, 464, 850],
      [1350, 205, 160],
    ],
    volcano: [
      [-49, 1097, 253],
      [-150, 712, -330],
    ],
    cave: [
      [-352, 74, 1600],
      [-350, 41, 1250],
    ],
  };
  let arrival;
  function destination(index) {
    const id = layout.zones[index]?.siteId || "cave";
    const p = poses[id === "lagoon" && arrival === "lighthouse" ? "lighthouse" : id];
    arrival = null;
    if (!p) return zonePose(layout, layout.zones[index]);
    const [pos, target] = p.map(([x, y, z]) => ({ x, y, z }));
    return { pos, target, fov: 40 };
  }
  function orbitView() {
    const pose = explorerPose(camera);
    if (camera.scale > 1.2) {
      const p = pose.pos;
      p.y = Math.max(p.y, clearanceAt(p.x, p.z, layout.clearings, 100));
    }
    return pose;
  }
  function animate(now) {
    frame = requestAnimationFrame(animate);
    if (
      document.hidden ||
      !panel.hidden ||
      (!flight && (!place.hidden || (reduce.matches && !dirty && !camera.auto)))
    ) {
      last = null;
      return;
    }
    const dt = last == null ? 0 : now - last;
    if (!dirty && dt < 32) return;
    last = now;
    if (dt > 65 && ++slow >= 26) {
      if (scene.quality.tier === "high") scene.setQuality("mid");
      else if (scene.quality.tier === "mid") scene.setQuality("low");
      slow = 0;
    }
    if (!reduce.matches) elapsed += Math.min(dt, 80) / 1000;
    scene.setTime(elapsed);
    scene.centered = camera.scale === 1 && Math.abs(camera.az - initial().az) < 0.02;
    if (camera.auto && !flight) {
      camera.az += Math.min(dt, 80) * 0.000105;
      dirty = true;
    }
    if (flight) {
      const t = Math.min(1, Math.max(0, (now - flight.start) / flight.ms));
      const k = t * t * (3 - 2 * t);
      const from = flight.from,
        to = flight.to;
      const vector = (key) =>
        Object.fromEntries(["x", "y", "z"].map((axis) => [axis, mix(from[key][axis], to[key][axis], k)]));
      const pos = vector("pos");
      pos.y = Math.max(pos.y + Math.sin(t * Math.PI) * 130, clearanceAt(pos.x, pos.z, layout.clearings, 75));
      scene.setView({ pos, target: vector("target"), fov: mix(from.fov, to.fov, k) });
      if (t === 1) flight = null;
    } else if (dirty) scene.setView(orbitView());
    dirty = false;
    scene.render();
  }
  try {
    scene.init();
    scene.onLabelClick = (zone) => visit(atlas.regions[zone.index]);
    for (const { zone, pos, el } of scene.labels) {
      if (frames[zone.siteId]) pos.set(...frames[zone.siteId]);
      el.addEventListener("pointerenter", () => preload(zone.index), { once: true });
      el.addEventListener("focus", () => preload(zone.index), { once: true });
    }
    scene.resize(innerWidth, innerHeight);
    animate(performance.now());
  } catch (error) {
    cancelAnimationFrame(frame);
    scene.destroy();
    throw error;
  }
  let lastHover = 0;
  function hit(x, y) {
    const id = scene.pickSite(x, y);
    if (id) return { id };
    const marker = scene.pick(x, y, 17);
    if (marker) return { marker };
    const p = scene.surfacePoint(x, y);
    if (!p) return null;
    if (Math.hypot(p.x + 150, p.z + 330) < 315) return { id: "volcano" };
    if (Math.hypot(p.x + 824, p.z - 160) < 144) return { id: "falls" };
    return { region: atlas.regions[zoneField(p.x, p.z, layout.sites).zone] };
  }
  return Object.assign(camera, {
    home() {
      Object.assign(camera, initial());
      flight = null;
    },
    zoomAt(k, x, y) {
      const start = initial().target;
      if (k <= 1) camera.target = start;
      else if (k < camera.scale) {
        const retain = (1 - 1 / k) / (1 - 1 / camera.scale);
        for (const axis of ["x", "y", "z"]) camera.target[axis] = mix(start[axis], camera.target[axis], retain);
      } else if (k > camera.scale) {
        // Keep the point beneath the pointer fixed on the focal plane.
        const offset = new Vector3((2 * x) / innerWidth - 1, 1 - (2 * y) / innerHeight, 0).unproject(scene.camera);
        const axis = scene.camera.getWorldDirection(new Vector3());
        offset.sub(scene.camera.position);
        const d = new Vector3().copy(camera.target).sub(scene.camera.position);
        offset.multiplyScalar(d.length() / offset.dot(axis)).sub(d);
        const focus = offset.multiplyScalar(1 - camera.scale / k).add(camera.target);
        camera.target = {
          x: Math.max(-1300, Math.min(1670, focus.x)),
          y: Math.max(30, Math.min(850, focus.y)),
          z: Math.max(-1200, Math.min(1290, focus.z)),
        };
      }
      camera.scale = k;
    },
    hover(x, y) {
      if (performance.now() - lastHover < 65) return;
      lastHover = performance.now();
      const target = hit(x, y);
      scene.setHover(target?.marker);
      canvas.style.cursor = target ? "pointer" : "";
    },
    travel(index, ms, returning) {
      const home = orbitView();
      const target = destination(index);
      flight = ms
        ? { from: scene.view || home, to: returning ? home : target, start: performance.now(), ms }
        : null;
      dirty = true;
    },
    resize() {
      if (camera.scale === 1 && scene.centered) Object.assign(camera, initial());
      else camera.dist = initial().dist;
      scene.resize(innerWidth, innerHeight);
    },
    render() {
      dirty = true;
    },
    pick(x, y) {
      const { id, marker, region } = hit(x, y) || {};
      if (region) return visit(region);
      if (id === "balloon" && layout.markers.length) {
        const prize = layout.markers[Math.floor(Math.random() * layout.markers.length)];
        return visit(atlas.regions[prize.zone], prize.item);
      }
      if (id) {
        arrival = id;
        const site = id === "lighthouse" ? "lagoon" : id;
        return visit(atlas.regions[layout.zones.findIndex((z) => z.siteId === site)]);
      }
      if (marker) visit(atlas.regions[marker.zone], marker.item);
    },
    destroy() {
      cancelAnimationFrame(frame);
      scene.destroy();
    },
  });
}
