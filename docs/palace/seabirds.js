// Local axes are span, height and heading. The tour and the map share the
// same geometry, including the bent leading edge and swept-back primaries.
export const gull = [
  [
    [0, 0, 0.39],
    [-0.078, 0, 0.15],
    [-0.04, 0, -0.21],
    [-0.125, 0.01, -0.36],
    [0.125, 0.01, -0.36],
    [0.04, 0, -0.21],
    [0.078, 0, 0.15],
  ],
  ...[1, -1].flatMap((side) => [
    [
      [0, 0, 0.1],
      [side * 0.44, 0.17, 0.21],
      [side * 0.43, 0.15, -0.015],
      [0, 0, -0.12],
    ],
    [
      [side * 0.44, 0.17, 0.21],
      [side * 0.77, 0.115, 0.07],
      [side, 0.03, -0.13],
      [side * 0.73, 0.08, -0.028],
      [side * 0.43, 0.15, -0.015],
    ],
  ]),
];

// Small distant flocks in the aerial view. Project just the silhouettes here
// so the overview doesn't have to create a WebGL context or fetch Three.js.
export function coastalBirds(chart, panel) {
  const reduce = matchMedia("(prefers-reduced-motion: reduce)");
  const phone = matchMedia("(max-aspect-ratio:7/10)");
  const tablet = matchMedia("(max-aspect-ratio:5/4)");
  const ns = "http://www.w3.org/2000/svg";
  const birds = document.createElementNS(ns, "svg");
  birds.setAttribute("aria-hidden", "true");
  birds.setAttribute("width", "100%");
  birds.setAttribute("height", "100%");
  birds.style.cssText = "position:absolute;inset:0;pointer-events:none";
  chart.insertBefore(birds, chart.lastElementChild);
  const flocks = [
    [0.68, 0.177, 0.235, 0.305, 5],
    [0.125, 0.64, 0.555, 0.52, 3],
  ].map(([x, y, ty, py, count], j) => {
    const path = document.createElementNS(ns, "path");
    path.setAttribute("fill", j ? "#fff4dcd1" : "#132631bc");
    path.setAttribute("fill-rule", "nonzero");
    birds.append(path);
    return { x, y, ty, py, count, path };
  });
  let last = 0,
    frame;
  function draw(now) {
    frame = requestAnimationFrame(draw);
    if (now - last < 42 || chart.hidden || !panel.hidden || chart.closest("[inert]")) return;
    last = now;
    const t = now / 1000,
      width = chart.clientWidth,
      height = chart.clientHeight;
    const focal = Math.max(540, width * 0.92);
    for (const flock of flocks) {
      const cx = width * flock.x,
        cy = height * (phone.matches ? flock.py : tablet.matches ? flock.ty : flock.y);
      let d = "";
      for (let i = 0; i < flock.count; i++) {
        const a = t * (0.119 + i * 0.002) + i * 0.41 + flock.y * 11;
        const sn = Math.sin(a),
          cs = Math.cos(a);
        const radius = (width / focal) * (11 + 3 * Math.sin(i * 5.3));
        const depth = 132 + sn * radius + i * 4;
        const flap = Math.sin(t * 14 + i * 1.83) * Math.max(0, Math.cos(t * 1.28 + i)) * 0.52;
        const bank = 0.24 + 0.09 * Math.sin(2 * a);
        for (const part of gull) {
          for (let k = 0; k < part.length; k++) {
            const [x, y, z] = part[k];
            const dx = x * cs - z * sn,
              dz = x * sn + z * cs;
            const scale = focal / (depth - dz);
            const u = cx + (cs * radius + dx) * scale;
            const v =
              cy +
              (sn * radius * 0.19 +
                1.9 * Math.cos(i * 4 + a * 0.7) -
                y -
                x * bank -
                Math.abs(x) * flap +
                dz * 0.22) *
                scale;
            d += (k ? "L" : "M") + u.toFixed(2) + " " + v.toFixed(2);
          }
          d += "Z";
        }
      }
      flock.path.setAttribute("d", d);
    }
  }
  function sync() {
    cancelAnimationFrame(frame);
    if (!reduce.matches && !document.hidden) frame = requestAnimationFrame(draw);
    else for (const f of flocks) f.path.removeAttribute("d");
  }
  reduce.addEventListener("change", sync);
  document.addEventListener("visibilitychange", sync);
  sync();
}
