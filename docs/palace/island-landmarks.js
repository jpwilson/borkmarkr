// Hand-built island architecture. Batch by destination so a triangle hit is
// also a precise navigation target, even from the back of the island.
import * as T from "three";
import { Build } from "./island-props.js";
import { ATMOS_PARS, groundAt } from "./island-terrain.js";
const { PI, sin, cos } = Math,
  tau = PI * 2;
const stone = 0xb89769,
  sand = 0xe5bf83,
  wood = 0x63391f,
  dark = 0x30241d,
  gold = 0xd09035,
  metal = 0x234441,
  copper = 0x3e8977,
  red = 0xb23517,
  ivory = 0xf0d8ad,
  amber = 0xff9d26;
const up = new T.Vector3(0, 1, 0);
function material(uniforms) {
  return new T.ShaderMaterial({
    uniforms,
    side: T.DoubleSide,
    vertexColors: true,
    vertexShader: `
    attribute vec4 lit;
    varying vec3 vWorld, vN, vColor, vP;
    varying float vLight;
    void main(){
      vec4 p=modelMatrix*vec4(position,1.);
      vWorld=p.xyz;vP=position;vN=normalize(mat3(modelMatrix)*normal);
      vColor=color;vLight=lit.w;
      gl_Position=projectionMatrix*viewMatrix*p;
    }`,
    fragmentShader: `
    ${ATMOS_PARS}
    varying vec3 vN,vColor,vP;
    varying float vLight;
    void main(){
      vec3 n=normalize(vN);
      vec3 eye=normalize(cameraPosition-vWorld);
      if(dot(n,eye)<0.)n=-n;
      vec3 w=abs(n);
      vec2 uv=w.y>.65?vP.xz:(w.x>w.z?vP.zy:vP.xy);
      vec3 grain=surfaceTile(uv/82.,vec2(1.));
      float worn=uTextured?clamp(.36+1.42*grain.g,.48,1.12):1.;
      float spec=pow(max(0.,dot(n,normalize(eye+uSunDir))),23.);
      float direct=sunlight(vWorld,n);
      vec3 c=vColor*worn*(vec3(.16,.21,.26)+.105*n.y+uSunColor*(.034+.82*max(0.,dot(n,uSunDir))*(.19+.81*direct)));
      float rock=1.-smoothstep(90.,195.,distance(vWorld,vec3(-350.,48.,1225.)));
      if(rock>0. && uTextured)c*=mix(vec3(1.),.16+grain*grain*2.2,rock);
      c+=.28*spec*uSunColor*worn*direct+vColor*vLight*(1.+.12*sin(uTime*3.+vP.x*.2));
      gl_FragColor=vec4(applyAtmos(c,vWorld,-eye),1.);
      #include <tonemapping_fragment>
      #include <colorspace_fragment>
    }`,
  });
}
class Model extends Build {
  add(g, x, y, z, color, light = 0) {
    const c = new T.Color(color).toArray(),
      base = this.count;
    const { position: p, normal: n } = g.attributes;
    for (let i = 0; i < p.count; i++)
      this.vert(x + p.getX(i), y + p.getY(i), z + p.getZ(i), n.getX(i), n.getY(i), n.getZ(i), c, 1, 1, 0, light);
    if (g.index) for (const i of g.index.array) this.idx.push(base + i);
    else for (let i = 0; i < p.count; i++) this.idx.push(base + i);
    g.dispose();
  }
  block(x, y, z, w, h, d, c, yaw = 0, roll = 0, light = 0) {
    this.add(new T.BoxGeometry(w, h, d).rotateZ(roll).rotateY(yaw), x, y, z, c, light);
  }
  tower(x, y, z, r, top, h, c, light = 0, n = 24) {
    this.add(new T.CylinderGeometry(top, r, h, n), x, y + h / 2, z, c, light);
  }
  pole(a, b, r, c, light = 0, r2 = r) {
    const v = new T.Vector3().fromArray(b).sub(new T.Vector3().fromArray(a));
    const g = new T.CylinderGeometry(r2, r, v.length(), r > 4 ? 14 : 6);
    g.applyQuaternion(new T.Quaternion().setFromUnitVectors(up, v.normalize()));
    this.add(g, (a[0] + b[0]) / 2, (a[1] + b[1]) / 2, (a[2] + b[2]) / 2, c, light);
  }
  lamp(x, y, z, r = 4, c = amber) {
    this.add(new T.SphereGeometry(r, 8, 6), x, y, z, c, 6);
  }
  flag(x, y, z, s = 1) {
    this.pole([x, y, z], [x, y + 60 * s, z], 1.55 * s, wood);
    const g = new T.BufferGeometry();
    g.setAttribute(
      "position",
      new T.Float32BufferAttribute([0, 60, 0, 0, 37, 0, 24, 42, 6, 24, 52, 6, 47, 44, 0], 3),
    );
    g.setIndex([0, 1, 2, 0, 2, 3, 3, 2, 4]);
    g.computeVertexNormals();
    this.add(g.scale(s, s, s), x, y, z, 0xd23e17);
  }
}
function ring(n, r, fn) {
  for (let i = 0; i < n; i++) {
    const a = (tau * i) / n;
    fn(r * sin(a), r * cos(a), a, i);
  }
}
function observatory(b) {
  for (const [y, r, h, c] of [
    [-157, 119, 143, 0x7e674b],
    [-14, 124, 14, stone],
    [0, 86, 53, stone],
    [52, 96, 9, sand],
    [61, 77, 11, metal],
    [72, 80, 4, gold],
  ])
    b.tower(0, y, 0, r, r, h, c);
  ring(20, 86, (x, z, a, i) => {
    b.block(x, 25, z, 14, 37, 4, dark, a);
    b.block(x * 1.03, 25, z * 1.03, 8, 31, 3, i % 4 ? metal : amber, a, 0, i % 4 ? 0 : 3);
    b.tower(x * 1.15, 0, z * 1.15, 5, 4, 56, sand, 0, 8);
    b.block(x * 1.15, 49, z * 1.15, 14, 5, 14, stone, a);
    b.block(x * 1.37, 5, z * 1.37, 19, 10, 7, stone, a);
    if (i % 4 === 0) b.lamp(x * 1.36, 14, z * 1.36);
  });
  for (let i = 0; i < 16; i++) {
    const a = (tau * i) / 16;
    b.add(new T.SphereGeometry(76, 5, 12, a, PI / 8, 0, PI / 2), 0, 76, 0, i % 2 ? copper : 0x387869);
    b.add(new T.TorusGeometry(76, 2, 6, 14, PI / 2).rotateY(PI - a), 0, 76, 0, gold);
  }
  b.tower(0, 149, 0, 10, 2, 15, gold);
  const along = (d) => [d * 0.86, 92 + d * 0.39, d * 0.34];
  for (const [s, e, r, c] of [
    [48, 146, 12, gold],
    [64, 80, 17, metal],
    [92, 96, 14, metal],
    [126, 146, 17, gold],
    [145, 150, 18, wood],
    [150, 151, 15, metal],
  ])
    b.pole(along(s), along(e), r, c);
  b.flag(-111, 9, 17);
  for (let i = 0; i < 10; i++) b.block(0, -3 * i, 120 + i * 5, 40, 5, 7, sand);
}
function lighthouse(b) {
  b.tower(0, -140, 0, 68, 63, 140, 0x796045);
  b.tower(0, -5, 0, 71, 71, 10, stone);
  for (let i = 0; i < 5; i++) {
    b.tower(0, 5 + i * 39, 0, 39 - i * 3, 36 - i * 3, 39, i % 2 ? red : ivory);
    b.block(0, 23 + i * 39, 37 - i * 3, 7, 15, 4, dark);
  }
  for (const [y, r, rt, h, c, l] of [
    [198, 26, 38, 10, metal],
    [208, 39, 39, 5, dark],
    [213, 22, 22, 6, gold],
    [219, 20, 20, 35, amber, 7],
    [253, 28, 4, 24, metal],
    [277, 3, 1, 22, gold],
  ])
    b.tower(0, y, 0, r, rt, h, c, l);
  ring(14, 37, (x, z) => {
    b.pole([x, 213, z], [x, 232, z], 1.1, dark);
    b.pole([x * 0.57, 218, z * 0.57], [x * 0.57, 255, z * 0.57], 1.6, dark);
  });
  b.add(new T.TorusGeometry(37, 1.5, 5, 32).rotateX(PI / 2), 0, 231, 0, dark);
  hut(b, -83, 0, 10, 1.12, ivory);
}
function hut(b, x, y, z, s = 1, c = wood) {
  const box = (dx, dy, dz, w, h, d, color, roll = 0, l = 0) =>
    b.block(x + s * dx, y + s * dy, z + s * dz, w * s, h * s, d * s, color, 0, roll, l);
  box(0, 0, 0, 86, 5, 88, wood);
  for (const side of [-1, 1]) {
    for (const t of [-36, 0, 36]) box(side * 36, -28, t, 4, 75, 4, dark);
    box(side * 16, 21, 0, 33, 41, 65, c);
    box(side * 19, 24, 33, 15, 16, 3, amber, 0, 3);
    box(side * 19, 24, 35, 2, 17, 2, wood);
    box(side * 19, 50, 0, 48, 5, 85, red, -side * 0.51);
    for (let i = -4; i <= 4; i++) box(side * 19, 53, i * 10, 48, 1.5, 1.4, 0xdb6b39, -side * 0.51);
    box(side * 30, 21, 39, 3, 42, 3, sand);
  }
  box(0, 15, 33, 12, 30, 2, dark);
  box(0, 61, 0, 4, 5, 86, wood);
  b.lamp(x - 29 * s, y + 35 * s, z + 40 * s, 3 * s);
}
function bridge(b, from, to, sag) {
  const d = new T.Vector3(...to).sub(new T.Vector3(...from));
  const len = Math.hypot(d.x, d.z),
    angle = Math.atan2(-d.z, d.x);
  const p = (t, h = 0, w = 0) => [
    from[0] + d.x * t + w * sin(angle),
    from[1] + d.y * t + h - 4 * t * (1 - t) * sag,
    from[2] + d.z * t + w * cos(angle),
  ];
  const n = Math.ceil(len / 11);
  for (let i = 0; i < n; i++) {
    const t = (i + 0.5) / n;
    b.block(
      ...p(t),
      (len / n) * 0.94,
      4,
      35,
      i % 3 ? 0x985c2e : wood,
      angle,
      Math.atan2(d.y - 4 * (1 - 2 * t) * sag, len),
    );
    for (const s of [-1, 1]) {
      const at = (j) => p(j / n, 24 + 33 * (1 - (2 * j) / n) ** 2, s * 17);
      b.pole(at(i), at(i + 1), 1.75, sand);
      b.pole(p(i / n, 0, s * 16), p((i + 1) / n, 0, s * 16), 2.4, wood);
      if (i % 2 === 0) b.pole(p(i / n, 0, s * 16), at(i), 1, wood);
    }
  }
  for (const t of [0, 1]) {
    for (const s of [-1, 1]) {
      const [x, y, z] = p(t, 0, s * 18);
      b.tower(x, y - 181, z, 11, 7, 244, stone, 0, 8);
      b.tower(x, y + 58, z, 10, 10, 7, sand);
      b.lamp(x, y + 69, z);
    }
    b.flag(...p(t, 64, 18));
  }
}
function aqueduct(b) {
  for (let i = 0; i < 5; i++) {
    const x = -635 + i * 83;
    b.block(x, 244, 185, 22, 228, 42, stone);
    b.block(x, 306, 185, 30, 10, 48, sand);
    if (i === 4) break;
    b.block(x + 42, 361, 185, 84, 18, 48, stone);
    b.add(new T.TorusGeometry(41.5, 10, 8, 24, PI).scale(1, 1, 2), x + 41.5, 312, 185, sand);
    b.block(x + 42, 370, 185, 84, 4, 49, 0x687236);
    for (let j = 0; j < 9; j++) {
      const l = 9 + 24 * (0.5 + 0.5 * cos(j * 17 + i * 7));
      b.pole([x + j * 9, 372, 210], [x + j * 9 - 3, 372 - l, 211], 3, 0x4f6b26, 0, 1);
    }
  }
}
function harbor(b) {
  for (const [x, z, s] of [
    [-865, 604, 0.95],
    [-780, 664, 1.07],
    [-684, 664, 0.76],
    [-930, 675, 0.66],
    [-833, 754, 0.83],
  ])
    hut(b, x, 33, z, s);
  b.block(-872, 25, 717, 488, 5, 27, wood);
  b.block(-763, 25, 808, 25, 5, 167, wood);
  for (let i = 0; i < 13; i++) {
    for (const w of [-13, 13]) b.tower(-1100 + 38 * i, -39, 717 + w, 3, 3, 77, wood, 0, 6);
    if (i % 3 === 0) b.lamp(-1100 + 38 * i, 40, 730, 3);
  }
  for (let i = 0; i < 5; i++) b.tower(-763, -38, 755 + i * 32, 3, 3, 69, wood);
  for (const [x, z] of [
    [-991, 753],
    [-899, 835],
    [-1080, 689],
  ]) {
    b.add(new T.SphereGeometry(1, 14, 7, 0, tau, PI / 2, PI / 2).scale(46, 16, 14), x, 10, z, wood);
    for (const t of [-25, 0, 25]) b.block(x + t, 10, z, 5, 2, 23, sand);
    b.pole([x, 8, z], [x, 66, z], 1.5, wood);
    b.lamp(x, 54, z, 3);
  }
}
function galleon(b) {
  const rim = (i, s, y = 0) => [i * 12, 23 + i * i * 0.22 + y, s * (34 - 0.29 * i * i)];
  for (let i = -10; i < 10; i++) {
    const h = rim(i, 1)[1];
    b.block(i * 12, h - 34, 0, 13, 58, 2 * (34 - 0.29 * i * i), i % 3 === 0 ? wood : 0x512913);
    for (const s of [-1, 1]) {
      b.pole(rim(i, s), rim(i + 1, s), 2.3, gold);
      b.pole(rim(i, s, -10), rim(i + 1, s, -10), 2, wood);
      b.pole(rim(i, s, 2), rim(i, s, -45), 2.8, dark);
      if (i % 3 === 0) b.lamp(...rim(i, s, -17), 2);
    }
  }
  b.block(-88, 40, 0, 44, 29, 40, wood);
  b.pole([105, 38, 0], [171, 73, 0], 3, wood);
  for (const [x, h] of [
    [-36, 198],
    [47, 143],
  ]) {
    const top = [x + 10, h, 0];
    b.pole([x, 8, 0], top, 4, wood, 0, 2);
    b.pole([-119, 44, 0], top, 1.2, wood);
    b.pole([161, 68, 0], top, 1.2, wood);
    b.tower(x + 9, h - 21, 0, 6, 12, 11, dark);
    b.flag(...top, 0.57);
    for (const side of [-1, 1]) {
      b.pole([x, 22, 31 * side], top, 1, wood);
      b.pole([x + 9, h - 35, 0], [x + 9 + side * 45, h - 35, -side * 21], 2.8, wood);
    }
    const canvas = new T.PlaneGeometry(1, 1, 26, 10);
    const p = canvas.attributes.position;
    for (let i = 0; i < p.count; i++) {
      const u = p.getX(i),
        t = 0.5 - p.getY(i);
      const edge = 1 - Math.pow(2 * u, 2);
      const rag = 0.8 + 0.12 * sin(36 * u) + 0.13 * sin(81 * u);
      p.setXYZ(
        i,
        x + 8 + u * (88 - 11 * t),
        h - 38 - t * (h - 90) * rag + 10 * t * edge,
        -42 * u + 23 * edge * sin(PI * t),
      );
    }
    canvas.computeVertexNormals();
    b.add(canvas, 0, 0, 0, 0xa53316);
  }
}
function aerostat(b) {
  const profile = [
    [11, 0],
    [18, 23],
    [39, 51],
    [54, 82],
    [57, 101],
    [52, 122],
    [39, 139],
    [21, 149],
    [0, 151],
  ].map(([x, y]) => new T.Vector2(x, y));
  for (let i = 0; i < 16; i++) {
    b.add(new T.LatheGeometry(profile, 4, (tau * i) / 16, tau / 16), 0, 0, 0, i % 2 ? ivory : 0xd54913);
    const a = (tau * i) / 16;
    const at = ({ x, y }) => [x * sin(a), y, x * cos(a)];
    for (let j = 0; j < profile.length - 1; j++) b.pole(at(profile[j]), at(profile[j + 1]), 0.94, wood);
  }
  ring(4, 11, (x, z) => b.pole([x, -36, z], [x, 2, z], 1.1, wood));
  b.lamp(0, -5, 0, 7);
  b.tower(0, -49, 0, 10, 14, 19, wood, 0, 8);
  b.tower(0, -32, 0, 15, 15, 4, gold, 0, 8);
}
function vault(b) {
  // A recess in the cliff with concentric arches above the tide line.
  b.add(new T.CircleGeometry(94, 32, 0, PI).scale(1, 0.94, 1), 0, -3, 20, 0x021b21);
  for (let i = 0; i <= 28; i++) {
    const t = (PI * i) / 28;
    const r = 35 + 8 * cos(i * 2.24);
    b.add(
      new T.DodecahedronGeometry(r, 1).scale(1, 0.94, 2.8).rotateZ(i * 0.73),
      112 * cos(t),
      106 * sin(t) - 3,
      -31,
      i % 3 ? 0x625443 : 0x4a4136,
    );
    if (i % 2)
      b.pole([81 * cos(t), 79 * sin(t), 44], [81 * cos(t), 79 * sin(t) - r * 0.72, 44], 6, 0x4a4136, 0, 0.4);
  }
  b.lamp(0, 23, 31, 6, 0x2cffff);
  for (let i = 0; i < 21; i++) {
    const a = i * 1.134;
    b.lamp(52 * cos(a), 34 + 22 * sin(a * 4.34), 39 + 12 * sin(a), 0.6 + (i % 3) * 0.54, 0x30efff);
  }
}
function causeway(b, ground) {
  for (let i = 0; i < 31; i++) {
    const z = 573 + i * 11,
      x = 202 + sin(i / 7) * 37;
    const y = ground(x, z) + 4;
    b.block(x, y - 6, z, 56, 15, 12, i % 2 ? sand : stone);
    if (i % 5) continue;
    for (const s of [-1, 1]) {
      const xx = x + s * 39,
        yy = ground(xx, z) + 2;
      b.block(xx, yy, z, 24, 15, 22, stone);
      b.tower(xx, yy + 5, z, 10, 7, 28, 0x756044, 0, 6);
      b.block(xx, yy + 34, z, 17, 15, 14, stone);
      b.block(xx, yy + 42, z, 20, 5, 18, 0x695238);
      b.lamp(xx, yy + 50, z, 4);
    }
  }
  b.block(161, 299, 475, 12, 22, 8, amber, -0.42, 0, 5);
}
// A slowly sweeping fan of light, with the density along the optical
// axis and attenuation down its length evaluated in the fragment shader.
function beacon() {
  const g = new T.CylinderGeometry(59, 3, 535, 18, 1, true).translate(0, 267.5, 0).rotateZ(-PI / 2);
  return new T.Mesh(
    g,
    new T.ShaderMaterial({
      transparent: true,
      depthWrite: false,
      blending: T.AdditiveBlending,
      side: T.DoubleSide,
      vertexShader: `varying float power;
      void main(){power=1.-uv.y;gl_Position=projectionMatrix*modelViewMatrix*vec4(position,1.);}`,
      fragmentShader: `varying float power;void main(){gl_FragColor=vec4(1.,.65,.24,power*power*.18);}`,
    }),
  );
}
// Illuminated spray in front of each light. These quads are depth-tested
// in world space so a tree or the far rim can eclipse a light during orbit.
function halos(uniforms) {
  const sources = [
    [769, 537, 362, 101, 0xff9d36],
    [-350, 26, 1280, 119, 0x00cfff],
    [-150, 837, -320, 139, 0xff440a],
    [160, 298, 488, 52, 0xff8511],
    [-820, 716, -45, 46, 0xff9e31],
    [-776, 61, 716, 49, 0xff7821],
    [-865, 64, 650, 52, 0xff9f23],
    [-691, 57, 714, 38, 0xff8326],
    [201, 190, 572, 44, 0xff7a11],
  ];
  const g = new T.BufferGeometry();
  const p = [],
    uv = [],
    col = [],
    idx = [];
  for (const [x, y, z, size, c] of sources) {
    const start = p.length / 3;
    for (const [a, b] of [
      [-1, -1],
      [1, -1],
      [1, 1],
      [-1, 1],
    ]) {
      p.push(x, y, z);
      uv.push(a, b, size);
      col.push(...new T.Color(c).toArray());
    }
    idx.push(start, start + 1, start + 2, start, start + 2, start + 3);
  }
  g.setAttribute("position", new T.Float32BufferAttribute(p, 3));
  g.setAttribute("color", new T.Float32BufferAttribute(col, 3));
  g.setAttribute("corner", new T.Float32BufferAttribute(uv, 3));
  g.setIndex(idx);
  return new T.Mesh(
    g,
    new T.ShaderMaterial({
      uniforms,
      transparent: true,
      blending: T.AdditiveBlending,
      vertexColors: true,
      depthWrite: false,
      vertexShader: `
      attribute vec3 corner;
      varying vec2 vUv;varying vec3 c;
      void main(){
        vec4 p=modelViewMatrix*vec4(position,1.);
        p.xyz+=vec3(corner.xy,.32)*corner.z;
        vUv=corner.xy;c=color;
        gl_Position=projectionMatrix*p;
      }`,
      fragmentShader: `
      varying vec2 vUv;varying vec3 c;
      uniform float uTime;
      void main(){
        float r=length(vUv);
        float k=(1.-smoothstep(.08,.96,r))*(.19+.88*exp(-10.*r*r));
        gl_FragColor=vec4(c,k*(.88+.09*sin(2.*uTime)));
      }`,
    }),
  );
}
export function buildLandmarks(field, uniforms) {
  const group = new T.Group(),
    paint = material(uniforms);
  const ground = (x, z) => groundAt(field, x, z);
  function put(site, make, x = 0, y = 0, z = 0) {
    const b = new Model();
    make(b);
    const mesh = new T.Mesh(b.geometry(), paint);
    mesh.position.set(x, y, z);
    mesh.userData.site = site;
    group.add(mesh);
    return mesh;
  }
  put("highland", observatory, -820, 690, -159);
  put("falls", (b) => bridge(b, [-1050, 224, 268], [-565, 199, 268], 55));
  put("karst", (b) => bridge(b, [1390, 371, 140], [1700, 217, 430], 83));
  put("river", aqueduct);
  put("swamp", harbor);
  put("temple", (b) => causeway(b, ground));
  put("lighthouse", lighthouse, 769, 300, 361);
  const light = beacon();
  light.position.set(769, 536, 361);
  group.add(light, halos(uniforms));
  const ship = put("lagoon", galleon, 653, 0, 1017);
  ship.rotation.set(-0.15, 0.41, -0.16);
  put("cave", vault, -350, 0, 1235);

  const balloon = put("balloon", aerostat);
  group.userData.update = (t) => {
    balloon.position.set(715 + 83 * sin(0.089 * t), 834 + 31 * sin(0.28 * t), -421 + 56 * cos(0.14 * t));
    balloon.rotation.z = 0.042 * cos(0.32 * t);
    light.rotation.y = 0.5 * t;
  };
  group.userData.update(0);
  return group;
}
