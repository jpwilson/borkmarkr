/* island-scene.js — assembles the world and draws it.

   Owns the renderer, the one shared uniform block every shader reads, the
   build/dispose cycle (a library switch tears down every geometry, material
   and texture it made), the HTML zone labels projected into the frame, marker
   picking, and the quality ladder used outside capture mode. */
import * as THREE from "three";
import { buildField, buildTerrain, detailTexture, groundAt, sampleGrid, SUN_AZ, SUN_EL } from "./island-terrain.js";
import { buildStacks, buildTemple, buildBoulders } from "./island-props.js";
import { buildLandmarks } from "./island-landmarks.js";
import { buildFlora, setFloraDensity } from "./island-flora.js";
import { buildOcean, buildInland, buildFalls, depthTexture } from "./island-water.js";
import { buildSky, buildMist, buildSmoke, buildSpray } from "./island-sky.js";
import { buildMarkers, buildSelectRing } from "./island-markers.js";
import { buildBirds } from "./island-fauna.js";
import { Post } from "./island-post.js";
import { TERRAIN_HALF, STACKS, clamp, mix, zoneBySite } from "./island-layout.js";

/* THREE.ColorManagement is on, so `new THREE.Color(hex)` already lands in the
   renderer's linear working space; converting again here used to darken every
   light and every fog colour by a second gamma. */
const lin = (hex, scale = 1) => new THREE.Color(hex).multiplyScalar(scale);

// Start conservatively before the first expensive frame; capture ignores hints.
export function initialTier() {
  const cores = navigator.hardwareConcurrency || 4;
  const memory = navigator.deviceMemory || 8;
  const small = Math.min(window.innerWidth, window.innerHeight) < 600;
  const touch = navigator.maxTouchPoints > 0;
  if (cores <= 4 || memory <= 4 || (small && touch)) return "low";
  if (cores <= 8 || small || touch || window.devicePixelRatio > 1.5) return "mid";
  return "high";
}

// Share decoded images, never WebGL textures. Keep procedural fallbacks
// available independently, including when opening the site offline.
const sources = new Map();
export async function loadSurface() {
  await Promise.all(["ground", "leaves", "sky", "bay"].map(async (name) => {
    if (sources.has(name)) return;
    const img = new Image();
    img.src = new URL("art/" + name + ".webp", import.meta.url).href;
    try {
      await img.decode();
      sources.set(name, img);
    } catch { /* Optional detail. */ }
  }));
}

export class IslandScene {
  constructor({ canvas, labelHost, layout, capture = false }) {
    this.canvas = canvas;
    this.labelHost = labelHost;
    this.layout = layout;
    this.capture = capture;
    this.width = 1; this.height = 1;
    this.quality = { pixelRatio: 1, flora: 1, particles: 1, post: 1, tier: "high" };
    this.labels = [];
    this.selected = null;
    this.disposables = [];
  }

  init() {
    const renderer = new THREE.WebGLRenderer({
      canvas: this.canvas, antialias: !this.capture, alpha: false,
      powerPreference: "high-performance", stencil: false,
    });
    renderer.setPixelRatio(this.capture ? 1 : Math.min(window.devicePixelRatio || 1, 2));
    renderer.outputColorSpace = THREE.SRGBColorSpace;
    renderer.toneMapping = THREE.ACESFilmicToneMapping;
    renderer.toneMappingExposure = 1.0;
    renderer.setClearColor(0x9fb0b4, 1);
    this.renderer = renderer;
    /* The grade. Materials write linear radiance into its buffer; with it
       switched off they tone-map straight to the canvas instead, so the low
       tier loses the bloom and the shafts and nothing else. */
    this.post = new Post(renderer, { capture: this.capture });

    this.scene = new THREE.Scene();
    this.camera = new THREE.PerspectiveCamera(40, 16 / 9, 2, 120000);

    const sun = new THREE.Vector3(
      Math.cos(SUN_AZ) * Math.cos(SUN_EL), Math.sin(SUN_EL), Math.sin(SUN_AZ) * Math.cos(SUN_EL),
    ).normalize();
    this.sun = sun;

    this.detail = detailTexture(256);
    const texture = (name) => {
      if (!sources.has(name)) return null;
      const tex = new THREE.Texture(sources.get(name));
      tex.anisotropy = Math.min(4, renderer.capabilities.getMaxAnisotropy());
      if (name === "sky" || name === "bay") tex.colorSpace = THREE.SRGBColorSpace;
      tex.needsUpdate = true;
      return tex;
    };
    this.environment = texture("bay");
    this.surface = texture("ground");
    this.skyMap = texture("sky");
    this.leaves = texture("leaves");
    /* Afternoon light: warm highlights, a cool sky fill that owns the
       shadows, and a horizon haze that is nearly the colour of the sun. The
       separation between those two is the whole look — a single grey fill
       for both is what made this read as an overcast afternoon. */
    this.uniforms = {
      uSunDir: { value: sun },
      uSunColor: { value: lin("#ffdb9d", 2.25) },
      uSunDeep: { value: lin("#ff9a4e", 1.0) },
      uSkyColor: { value: lin("#92b7cd", 0.96) },
      uSkyMid: { value: lin("#89adc1", 1.0) },
      uZenith: { value: lin("#325479", 1.0) },
      uGroundColor: { value: lin("#4a3c22", 0.30) },
      uFogColor: { value: lin("#89a7b7", 1.0) },
      uHazeColor: { value: lin("#ffd9b5", 1.0) },
      uSunHaze: { value: lin("#ffb468", 1.0) },
      uFogDensity: { value: 0.000046 },
      uFogHeight: { value: 340 },
      uTime: { value: 0 },
      uExposure: { value: 0.93 },
      uDetail: { value: this.detail },
      uSurface: { value: this.surface || this.detail },
      uTextured: { value: !!this.surface },
      uEnvironment: {value:this.environment || this.detail},
      uEnvMap: {value:!!this.environment},
      uShadowTransform: {value:new THREE.Matrix4()},
      uOcclusion: {value:this.detail},
      uHasShadow: {value:false},
      uClouds: { value: this.skyMap || this.detail },
      uSkyMap: { value: !!this.skyMap },
      uLeaves: { value: this.leaves },
      uHalf: { value: TERRAIN_HALF },
      uDeep: { value: lin("#032d42", 1) },
      uShallow: { value: lin("#18aca6", 1) },
      uFoam: { value: lin("#eef4ee", 1) },
      uSway: { value: 1.0 },
      uDepth: { value: null },
    };
    this.build();
    this.buildLabels();
    this.setQuality(this.capture ? "high" : initialTier());
    return this;
  }

  build() {
    const t0 = performance.now();
    const u = this.uniforms;
    const field = buildField(this.layout, this.capture ? 449 : 449);
    this.field = field;
    u.uDepth.value = depthTexture(field, STACKS);
    this.disposables.push(u.uDepth.value);

    const root = new THREE.Group();
    root.name = "island";
    this.root = root;

    this.sky = buildSky(u);
    this.terrain = buildTerrain(field, u, this.layout.clearings);
    this.stacks = buildStacks(field, u);
    this.boulders = buildBoulders(field, this.layout, u);
    const templeZone = zoneBySite(this.layout, "temple");
    this.temple = buildTemple(field, u, templeZone || { x: 150, z: 450 });
    this.temple.userData.site = "temple";
    this.landmarks = buildLandmarks(field, u);
    this.flora = buildFlora(field, this.layout, u, this.stacks.userData.list);
    this.oceanFar = buildOcean(field, u, { inner: false });
    this.oceanNear = buildOcean(field, u, { inner: true });
    this.inland = buildInland(field, u);
    this.falls = buildFalls(field, u);
    this.mist = buildMist(field, this.layout, u, (x, z) => groundAt(field, x, z));
    const volcanoZone = zoneBySite(this.layout, "volcano");
    this.smoke = buildSmoke(u, volcanoZone || { x: -150, z: -330 });
    this.spray = buildSpray(u);
    this.markers = buildMarkers(field, this.layout, u);
    this.selectRing = buildSelectRing(u);
    this.birds = buildBirds(field, this.layout, u);

    for (const o of [this.sky, this.oceanFar, this.oceanNear, this.terrain, this.stacks, this.boulders,
      this.temple, this.landmarks, this.flora, this.inland, this.falls, this.markers, this.selectRing,
      this.birds, this.mist, this.spray, this.smoke]) root.add(o);
    this.scene.add(root);
    if (!this.capture) setFloraDensity(this.flora, {low:.4,mid:.67,high:1}[initialTier()]);
    this.bakeShadows();

    this.stats = {
      buildMs: Math.round(performance.now() - t0),
      // filled in from renderer.info after the first frame: an estimate that
      // guessed 40 triangles per crown while the geometry carried 120, and
      // left out the water and the markers entirely, was not worth reporting
      tris: 0,
      flora: this.flora.userData.counts,
      markers: this.layout.markers.length,
      drawn: this.layout.markers.length,
      total: this.layout.total,
    };
  }

  // A static sun means one depth pass at build time, including the canopy,
  // all the structures and the rock spires. Reuse it for every camera pose.
  bakeShadows() {
    if (!this.renderer.capabilities.isWebGL2) return;
    const size = this.capture || initialTier() === "high" ? 3072 : 2048;
    const buffer = new THREE.WebGLRenderTarget(size,size);
    buffer.depthTexture = new THREE.DepthTexture(size,size,THREE.UnsignedIntType);
    const camera = new THREE.OrthographicCamera(-1760,1760,1280,-1280,20,6300);
    camera.position.copy(this.sun).multiplyScalar(3260);
    camera.position.y+=212;
    camera.lookAt(0,212,0);
    camera.updateMatrixWorld();
    const { scene, renderer, uniforms }=this;
    const hidden=[this.mist,this.spray,this.smoke,this.sky,this.birds,this.markers,
      this.selectRing,this.falls,this.oceanFar,this.oceanNear,this.inland,
      ...this.landmarks.children.filter(m=>!m.userData.site || m.userData.site==="balloon")];
    const restore=hidden.map(o=>o.visible);
    const depth = new THREE.MeshDepthMaterial({side:THREE.DoubleSide});
    const prev=renderer.getRenderTarget();
    try {
      hidden.forEach(o=>o.visible=false);
      scene.overrideMaterial=depth;
      renderer.setRenderTarget(buffer);
      renderer.render(scene,camera);
      uniforms.uShadowTransform.value.multiplyMatrices(camera.projectionMatrix,camera.matrixWorldInverse);
      uniforms.uOcclusion.value=buffer.depthTexture;
      uniforms.uHasShadow.value=true;
      this.disposables.push(buffer);
    } finally {
      renderer.setRenderTarget(prev);
      scene.overrideMaterial=null;
      hidden.forEach((o,i)=>o.visible=restore[i]);
      depth.dispose();
    }
  }

  dispose() {
    const seen = new Set();
    this.root?.traverse((o) => {
      if (o.isInstancedMesh) o.dispose();
      if (o.geometry && !seen.has(o.geometry)) { seen.add(o.geometry); o.geometry.dispose(); }
      const mats = Array.isArray(o.material) ? o.material : o.material ? [o.material] : [];
      for (const m of mats) if (!seen.has(m)) { seen.add(m); m.dispose(); }
    });
    if (this.root) this.scene.remove(this.root);
    for (const d of this.disposables) d.dispose?.();
    this.disposables = [];
    this.clearLabels();
  }

  destroy() {
    this.dispose();
    this.environment?.dispose();
    this.surface?.dispose();
    this.skyMap?.dispose();
    this.leaves?.dispose();
    this.detail?.dispose();
    this.post?.dispose();
    this.renderer?.dispose();
  }

  /* ── labels ───────────────────────────────────────────────────────────── */
  buildLabels() {
    this.clearLabels();
    if (!this.labelHost) return;
    for (const zone of this.layout.zones) {
      const el = document.createElement("button");
      el.type = "button";
      el.addEventListener("pointerdown", e => e.stopPropagation());
      el.addEventListener("pointerup", e => e.stopPropagation());
      el.className = "zone-label";
      el.dataset.zone = zone.id;
      const name = document.createElement("span");
      name.className = "zl-name";
      name.textContent = zone.name;
      const count = document.createElement("span");
      count.className = "zl-count";
      count.textContent = String(zone.total);
      const place = document.createElement("small");
      place.textContent = zone.place;
      el.append(name, count, place);
      el.addEventListener("click", () => this.onLabelClick?.(zone));
      this.labelHost.appendChild(el);
      this.labels.push({ el, zone, pos: new THREE.Vector3(zone.x, zone.labelY, zone.z) });
    }
  }
  clearLabels() {
    for (const l of this.labels) l.el.remove();
    this.labels = [];
  }

  updateLabels() {
    const cam = this.camera;
    const p = new THREE.Vector3();
    // biggest zones place first; a label that would collide steps aside
    const order = [...this.labels].sort((a, b) => b.zone.total - a.zone.total);
    const taken = [];
    const small = this.width < 680 && this.labelHost?.id === 'orbit-labels';
    for (const l of order) {
      p.copy(l.pos).project(cam);
      const behind = p.z > 1;
      let x = (p.x * 0.5 + 0.5) * this.width;
      let y = (-p.y * 0.5 + 0.5) * this.height;
      const dist = l.pos.distanceTo(cam.position);
      const inside = x > (small ? -12 : 40) && x < this.width - (small ? -12 : 40) && y > 30 && y < this.height - 30;
      let show = !behind && inside && dist < (small ? 9800 : 6800) && this.showLabels !== false
        && (this.onlyZone == null || this.onlyZone === l.zone.index);
      // measure before deciding: an element hidden with display:none reports
      // zero, so the collision test would fall back to a guess on the first
      // frame and to the real box on the second
      const w = Math.max(small ? 54 : 96, l.el.offsetWidth), h = Math.max(26, l.el.offsetHeight);
      if (show) {
        const px=x, py=y;
        x=clamp(x, w/2+7, this.width-w/2-7);
        const box = { x0: x - w / 2, x1: x + w / 2, y0: y - h, y1: y + 4 };
        const hits = (o) => !(box.x1 < o.x0 - 6 || box.x0 > o.x1 + 6 || box.y1 < o.y0 - 4 || box.y0 > o.y1 + 4);
        // On portrait screens spread nearby labels into adjacent rows.
        if(small){
          const sign = py>this.height*.5?1:-1;
          const fits=()=>box.y0>112 && box.y1<this.height-136 && !taken.some(hits);
          const portrait=this.centered && this.height>this.width*1.5 && this.height>690;
          const slot=portrait && {volcano:[.46,.28],highland:[.16,.36],falls:[.16,.48],
            swamp:[.18,.72],temple:[.49,.52],river:[.41,.41],lagoon:[.72,.74],karst:[.81,.37],crater:[.76,.28]}[l.zone.siteId];
          if(slot){
            x=clamp(this.width*slot[0],w/2+6,this.width-w/2-6);
            box.x0=x-w/2;box.x1=x+w/2;
          }
          for(const row of [0,1,-1,2,-2,3,-3,4,-4]){
            y=(slot?slot[1]*this.height:py)+sign*(h+12)*row;
            box.y0=y-h;box.y1=y+4;
            if(fits())break;
          }
          if(!fits())show=false;
          const dx=px-x,dy=py-y+(y>py?h:0);
          l.el.style.setProperty("--leader",Math.hypot(dx,dy)+"px");
          l.el.style.setProperty("--angle",Math.atan2(-dx,dy)+"rad");
          l.el.style.setProperty("--tip",y>py?"0%":"100%");
        }else if(taken.some(hits)) show=false;
        if(show)taken.push(box);
      }
      // visibility, not display: the box stays measurable
      l.el.classList.toggle("is-off", !show);
      if (!show) continue;
      const fade = clamp(1 - (dist - 4100) / 2600, 0.75, 1) * clamp((dist - 90) / 160, 0, 1);
      l.el.style.transform = `translate(-50%, -100%) translate(${Math.round(x)}px, ${Math.round(y)}px)`;
      l.el.style.opacity = fade.toFixed(3);
      l.el.classList.toggle("is-focus", this.focusZone === l.zone.index);
    }
  }

  /* ── camera ───────────────────────────────────────────────────────────── */
  setView(view) {
    const cam = this.camera;
    cam.position.set(view.pos.x, view.pos.y, view.pos.z);
    cam.up.set(0, 1, 0);
    cam.lookAt(view.target.x, view.target.y, view.target.z);
    if (view.roll) cam.rotateZ(view.roll);
    /* Framings are authored for a wide frame. On a narrow one the vertical
       angle opens up so the same island still fits across the screen — but
       only so far: past about a 70-degree lens a phone frame is all sky and
       a tiny island, so the rest of the fit is bought by moving the camera
       in instead, which keeps the subject big and the perspective sane. */
    const ref = 16 / 9, aspect = this.width / Math.max(1, this.height);
    const narrow = clamp((ref / Math.max(0.2, aspect) - 1) / 2.4, 0, 1);
    const fov = aspect >= ref ? view.fov
      : Math.min(68, 2 * Math.atan(Math.tan((view.fov * Math.PI) / 360) * Math.pow(ref / aspect, 0.48)) * (180 / Math.PI));
    if (narrow > 0) {
      const k = mix(1, 0.80, narrow);
      cam.position.set(
        view.target.x + (view.pos.x - view.target.x) * k,
        view.target.y + (view.pos.y - view.target.y) * k,
        view.target.z + (view.pos.z - view.target.z) * k,
      );
      cam.lookAt(view.target.x, view.target.y, view.target.z);
      if (view.roll) cam.rotateZ(view.roll);
    }
    if (cam.fov !== fov) cam.fov = fov;
    cam.updateProjectionMatrix();
    // project() and sunScreen() both read matrixWorldInverse; without this
    // they would use the pose from the previous render, so a capture overlay
    // could belong to a different camera than the pixels under it
    cam.updateMatrixWorld(true);
    this.view = view;
  }

  groundAt(x, z) { return groundAt(this.field, x, z); }

  /* ── markers ──────────────────────────────────────────────────────────── */
  markerScreen(marker) {
    const p = new THREE.Vector3(marker.x, marker.worldY ?? marker.y + 8, marker.z).project(this.camera);
    return { x: (p.x * 0.5 + 0.5) * this.width, y: (-p.y * 0.5 + 0.5) * this.height, z: p.z };
  }

  /* Is there a mountain between the camera and this camp? March the
     heightfield along the ray; screen distance alone will happily select a
     bookmark that is not on screen at all, because it is behind a ridge. */
  visible(marker) {
    const cam = this.camera.position;
    const tx = marker.x, ty = marker.worldY ?? marker.y + 8, tz = marker.z;
    const dx = tx - cam.x, dy = ty - cam.y, dz = tz - cam.z;
    const len = Math.hypot(dx, dy, dz);
    if (len < 1) return true;
    const steps = Math.min(90, Math.max(12, Math.round(len / 24)));
    for (let i = 1; i < steps; i++) {
      const u = i / steps;
      const y = cam.y + dy * u;
      // a few metres of slack so standing on the ground does not self-occlude
      if (y < groundAt(this.field, cam.x + dx * u, cam.z + dz * u) - 4) return false;
    }
    return true;
  }

  // Intersect the actual structures first. Reject hits through a ridge.
  pickSite(px, py) {
    const ray = new THREE.Raycaster();
    ray.setFromCamera({x: 2 * px / this.width - 1, y: 1 - 2 * py / this.height}, this.camera);
    const hits = ray.intersectObjects([this.temple, ...this.landmarks.children], false);
    for (const {object, point} of hits) {
      if (!object.userData.site || point.y < -2) continue;
      if (this.visible({x:point.x, z:point.z, worldY:point.y})) return object.userData.site;
    }
    // A thin plank or cable is smaller than a finger at the wide framing.
    // Widen only the walkable paths, preserving the terrain occlusion test.
    for(const [x,y,z,sag,dx,dy,dz,site] of [
      [-1050,224,268,55,485,-25,0,"falls"],[1390,371,140,83,310,-154,290,"karst"]]){
      for(let j=0;j<=26;j++){
        const u=j/26;
        const p=new THREE.Vector3(x+u*dx,y+u*dy-4*sag*u*(1-u),z+u*dz);
        if(ray.ray.distanceToPoint(p)<24 && this.visible({x:p.x,z:p.z,worldY:p.y}))return site;
      }
    }
    return null;
  }

  // Terrain targets only require a short ray march over the existing grid.
  // This also makes the caldera, cascades and open jungle clickable.
  surfacePoint(x, y) {
    const ray = new THREE.Raycaster();
    ray.setFromCamera({x:x*2/this.width-1, y:1-y*2/this.height},this.camera);
    const p = new THREE.Vector3();
    for(let d=32;d<10500;d+=16){
      ray.ray.at(d,p);
      if(p.y < -16)break;
      if(p.y>960 || Math.abs(p.z)>1530 || Math.abs(p.x)>1530)continue;
      const h = this.groundAt(p.x,p.z);
      if(p.y<=h+2 && h>0)return p;
    }
    return null;
  }

  pick(px, py, radius = 26) {
    let best = null, bestD = radius;
    for (const m of this.layout.markers) {
      const s = this.markerScreen(m);
      if (s.z > 1) continue;
      const d = Math.hypot(s.x - px, s.y - py);
      if (d >= bestD) continue;
      if (!this.visible(m)) continue;
      bestD = d; best = m;
    }
    return best;
  }

  /* Which beacon the cursor is over. Null in capture mode — a frame must
     not depend on where a pointer happens to be. */
  setHover(marker) {
    const u = this.markers?.userData?.glow?.userData?.uniforms;
    // marker.index is the position in layout.markers, which is the order
    // the beacon buffer was built in; marker.slot is per-kind and would
    // light the wrong camp
    if (this.capture) marker = null;
    if (u) u.uHover.value = marker ? marker.index ?? -1 : -1;
  }

  setSelected(marker) {
    this.selected = marker || null;
    const u = this.markers?.userData?.glow?.userData?.uniforms;
    if (u) u.uSelected.value = marker ? marker.index ?? -1 : -1;
    const ring = this.selectRing;
    if (!marker) { ring.visible = false; return; }
    ring.visible = true;
    ring.position.set(marker.x, marker.y + 1.6, marker.z);
    const s = 16;
    ring.scale.set(s, s, s);
  }

  /* ── quality ──────────────────────────────────────────────────────────── */
  setQuality(tier) {
    // particles are the other half of the cost: 236 large mist quads plus the
    // smoke column and the spray are all full-screen overdraw on a slow GPU,
    // and dropping them costs far less of the look than dropping the jungle
    const tiers = {
      high: { pixelRatio: Math.min(window.devicePixelRatio || 1, 2), flora: 1, particles: 1, post: 1 },
      mid: { pixelRatio: Math.min(window.devicePixelRatio || 1, 1.5), flora: 0.67, particles: 0.5, post: 0.5 },
      low: { pixelRatio: 1, flora: 0.4, particles: 0, post: 0 },
    };
    if (!tiers[tier]) tier = "high";
    const q = tiers[tier];
    this.quality = { ...q, tier };
    this.renderer.setPixelRatio(this.capture ? 1 : q.pixelRatio);
    setFloraDensity(this.flora, this.capture ? 1 : q.flora);
    this.setParticles(this.capture ? 1 : q.particles);
    this.post.enabled = q.post > 0;
    this.post.scale = q.post || 1;
    if (this.birds) this.birds.visible = q.particles > 0 || q.post > 0;
    this.resize(this.width, this.height);
    return this.quality;
  }

  setParticles(level) {
    const hi = level >= 1;
    // the low banks are the ones doing the work; the mid and high layers are
    // the first thing a slow GPU can afford to lose
    for (const m of this.mist?.children || []) m.visible = level > 0 && (hi || m.name === "mist-low");
    if (this.smoke) this.smoke.visible = true;
    if (this.spray) this.spray.visible = hi;
  }

  resize(w, h) {
    this.width = Math.max(1, w); this.height = Math.max(1, h);
    this.renderer.setSize(this.width, this.height, false);
    this.post.setSize(this.width, this.height);
    this.camera.aspect = this.width / this.height;
    this.camera.updateProjectionMatrix();
  }

  setTime(t) { this.uniforms.uTime.value = t; this.landmarks.userData.update(t); }

  /* Where the sun lands on screen, so the overlay bloom can sit on it. */
  sunScreen() {
    const p = new THREE.Vector3().copy(this.sun).multiplyScalar(40000).add(this.camera.position).project(this.camera);
    return { x: (p.x * 0.5 + 0.5) * 100, y: (-p.y * 0.5 + 0.5) * 100, front: p.z < 1 };
  }

  render() {
    const s = this.sunScreen();
    this.post.render(this.scene, this.camera, { x: s.x / 100, y: 1 - s.y / 100, front: s.front });
    const info = this.post.info || this.renderer.info.render;
    this.stats.tris = Math.round(info.triangles / 1000);
    this.stats.calls = info.calls;
    this.updateLabels();
  }
}
