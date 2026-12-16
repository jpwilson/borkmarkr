// The photographic far wall is the horizon of each clearing. Beacons,
// fireflies and the camera are in metres in front of it. All DOM controls
// retain their normal tab order as their anchors move through the frustum.
import * as T from "three";

export function placeView() {
  const host = document.getElementById("landscape");
  const controls = document.getElementById("place-camera");
  const pins = document.getElementById("waypoints"),
    relic = document.getElementById("relic");
  const motion = matchMedia("(prefers-reduced-motion: reduce)");
  const scene = new T.Scene();
  const camera = new T.PerspectiveCamera(51, 1, 0.1, 65);
  const renderer = new T.WebGLRenderer({ antialias: true, powerPreference: "low-power" });
  const canvas = renderer.domElement;
  canvas.setAttribute("aria-hidden", "true");
  const wall = new T.Mesh(new T.PlaneGeometry(1, 1), new T.MeshBasicMaterial());
  wall.position.z = -42;
  scene.add(wall);
  const ring = new T.TorusGeometry(1, 0.044, 6, 40);
  const halos = Array.from({ length: 5 }, () => {
    const m = new T.Mesh(
      ring,
      new T.MeshBasicMaterial({
        color: 0xffd492,
        transparent: true,
        depthWrite: false,
        blending: T.AdditiveBlending,
      }),
    );
    m.rotation.x = -1.19;
    scene.add(m);
    return m;
  });
  const motes = new T.BufferGeometry(),
    positions = [];
  for (let i = 0; i < 410; i++)
    positions.push(31 * Math.sin(i * 421.3), 12 * Math.cos(i * 913.1), -3 - ((i * 17.3) % 32));
  motes.setAttribute("position", new T.Float32BufferAttribute(positions, 3));
  const particles = new T.ShaderMaterial({
    transparent: true,
    depthWrite: false,
    blending: T.AdditiveBlending,
    uniforms: { uTime: { value: 0 }, uPixels: { value: 1 } },
    vertexShader: `
      uniform float uTime,uPixels;
      varying float lum;
      void main(){
        vec3 p=position;
        p.x+=.63*sin(uTime*.49+p.z);
        p.y+=.91*cos(uTime*.41+p.x);
        vec4 eye=modelViewMatrix*vec4(p,1.);
        lum=(.45+.41*cos(2.*p.x+p.z+uTime)) * smoothstep(1.,4.,-eye.z);
        gl_Position=projectionMatrix*eye;
        gl_PointSize=clamp(uPixels*(-.11/eye.z),2.,30.);
      }`,
    fragmentShader: `
      varying float lum;
      void main(){
        float r=length(gl_PointCoord-.5);
        gl_FragColor=vec4(1.,.69,.24,lum*(.84*exp(-115.*r*r)+.26*exp(-18.*r*r)));
      }`,
  });
  scene.add(new T.Points(motes, particles));
  let anchors = [],
    frame = 0,
    active = false,
    zoom = 1,
    now = 0,
    last = 0,
    dirty = true;
  const half = Math.tan((51 * Math.PI) / 360);
  const framePoint = new T.Vector3();
  function render(t) {
    if (!active) return;
    frame = requestAnimationFrame(render);
    if (
      document.hidden ||
      !document.getElementById("panel").hidden ||
      (!dirty && (motion.matches || t - last < 33))
    )
      return;
    if (!motion.matches) now += Math.min(100, t - last) * 0.001;
    last = t;
    particles.uniforms.uTime.value = now;
    camera.updateMatrixWorld();
    anchors.forEach(({ el, p }, i) => {
      const selected = el.getAttribute("aria-pressed") === "true";
      if (dirty) {
        framePoint.copy(p).project(camera);
        const x = 50 + framePoint.x * 50,
          y = 50 - framePoint.y * 50;
        if (el === relic) {
          el.style.left = x + "%";
          el.style.top = y + "%";
        } else {
          el.style.setProperty("--wx", x + "%");
          el.style.setProperty("--wy", y + "%");
          el.style.visibility = x < -3 || x > 103 || y < 13 || y > 95 ? "hidden" : "";
        }
      }
      if (el === relic) return;
      const halo = halos[i];
      halo.position.copy(p);
      halo.scale.setScalar((-p.z / innerHeight) * ((selected ? 20 : 9) + 4 * Math.sin(now * 1.7 + i)));
      halo.material.opacity = selected ? 0.64 : 0.25;
    });
    renderer.render(scene, camera);
    dirty = false;
  }
  function bound() {
    const range = 42 * half * (1 - 1 / zoom);
    const clamp = T.MathUtils.clamp;
    camera.position.x = clamp(camera.position.x, -range * camera.aspect, range * camera.aspect);
    camera.position.y = clamp(camera.position.y, -range, range);
    camera.position.z = -3 * (zoom - 1);
    camera.zoom = zoom * (1 + camera.position.z / 42);
    camera.updateProjectionMatrix();
    controls.querySelector(".closer").disabled = zoom >= 2.3;
    controls.querySelector(".further").disabled = zoom <= 1;
    dirty = true;
  }
  function reset() {
    zoom = 1;
    bound();
  }
  function layout() {
    if (!active) return;
    camera.aspect = innerWidth / innerHeight;
    renderer.setPixelRatio(Math.min(devicePixelRatio || 1, 2));
    renderer.setSize(innerWidth, innerHeight, false);
    particles.uniforms.uPixels.value = canvas.height;
    const img = wall.material.map.image;
    const aspect = img.naturalWidth / img.naturalHeight;
    const h = 84 * half * Math.max(1, camera.aspect / aspect);
    wall.scale.set(h * aspect, h, 1);
    for (const m of halos) m.visible = false;
    anchors = [...pins.querySelectorAll(".waypoint"), relic].map((el, i) => {
      const x = parseFloat(el.dataset.x) / 50 - 1,
        y = 1 - parseFloat(el.dataset.y) / 50;
      const d = el === relic ? 21 : 34 - 19 * Math.max(0, Math.min(1, (-y + 0.18) * 1.52));
      if (el !== relic) halos[i].visible = true;
      return { el, p: new T.Vector3(x * half * camera.aspect * d, y * half * d, -d) };
    });
    reset();
  }
  const gestures = new Map();
  const distance = () => {
    const [a, b] = gestures.values();
    return b ? Math.hypot(a.x - b.x, a.y - b.y) : 0;
  };
  let travelled = false;
  function adjust(k, x = innerWidth * 0.5, y = innerHeight * 0.5) {
    const next = T.MathUtils.clamp(k, 1, 2.3);
    const span = 42 * half * (1 / zoom - 1 / next);
    camera.position.x += ((x * 2) / innerWidth - 1) * span * camera.aspect;
    camera.position.y += (1 - (y * 2) / innerHeight) * span;
    zoom = next;
    bound();
  }
  controls.querySelector(".closer").onclick = () => adjust(zoom + 0.33);
  controls.querySelector(".further").onclick = () => adjust(zoom - 0.33);
  controls.querySelector(".recentre").onclick = reset;
  pins.addEventListener(
    "wheel",
    (e) => {
      if (!active || e.metaKey) return;
      e.preventDefault();
      adjust(zoom * Math.exp(-e.deltaY / (e.ctrlKey ? 120 : 570)), e.clientX, e.clientY);
    },
    { passive: false },
  );
  pins.addEventListener("pointerdown", (e) => {
    if (!active) return;
    travelled = false;
    gestures.set(e.pointerId, { x: e.clientX, y: e.clientY });
    e.target.setPointerCapture(e.pointerId);
  });
  pins.addEventListener("pointermove", (e) => {
    const p = gestures.get(e.pointerId);
    if (!p) return;
    const before = distance(),
      dx = p.x - e.clientX,
      dy = p.y - e.clientY;
    if (!travelled && Math.hypot(dx, dy) < 4) return;
    p.x = e.clientX;
    p.y = e.clientY;
    if (before) {
      travelled = true;
      adjust((zoom * distance()) / before);
    } else if (zoom > 1) {
      travelled = true;
      const scale = (84 * half) / (innerHeight * zoom);
      camera.position.x += dx * scale;
      camera.position.y -= dy * scale;
      bound();
    }
  });
  for (const type of ["pointerup", "lostpointercapture", "pointercancel"])
    pins.addEventListener(type, (e) => gestures.delete(e.pointerId));
  pins.addEventListener(
    "click",
    (e) => {
      if (travelled && e.detail) e.stopPropagation();
    },
    true,
  );
  function stop() {
    cancelAnimationFrame(frame);
    canvas.remove();
    controls.hidden = true;
    active = false;
    gestures.clear();
    wall.material.map?.dispose();
    wall.material.map = null;
  }
  return {
    stop,
    layout,
    reset,
    get zoom() {
      return active ? zoom : 1;
    },
    focus() {
      dirty = true;
      const target = anchors.find((a) => a.el.getAttribute("aria-pressed") === "true");
      if (!active || !target || zoom === 1) return;
      framePoint.copy(target.p).project(camera);
      if (Math.abs(framePoint.x) > 0.87 || Math.abs(framePoint.y) > 0.58) reset();
    },
    start(img) {
      stop();
      if (!img.naturalWidth) return;
      const tex = new T.Texture(img);
      tex.colorSpace = T.SRGBColorSpace;
      tex.needsUpdate = true;
      wall.material.map = tex;
      wall.material.needsUpdate = true;
      active = true;
      layout();
      render(performance.now());
      host.append(canvas);
      controls.hidden = false;
    },
  };
}
