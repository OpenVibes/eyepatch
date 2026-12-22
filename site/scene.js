// The face from the icon, in 3D. It hangs between two cables, one for the eye and one for the ear. Scrolling rolls it over:
// its back is the picture your call sees, and the picture then comes apart in layers. Everything is built from code here.
// main.js feeds it the scroll position `u`, in screens from the top of the story, and where the page left room for it.
import {
  WebGLRenderer, Scene, PerspectiveCamera, Group, Mesh, InstancedMesh, Vector2, Vector3, Quaternion, Matrix4, Color, Raycaster,
  MeshStandardMaterial, MeshPhysicalMaterial, MeshBasicMaterial, ShaderMaterial, ShadowMaterial, PlaneGeometry, BoxGeometry, CylinderGeometry,
  TorusGeometry, CircleGeometry, SphereGeometry, LatheGeometry, ExtrudeGeometry, ShapeGeometry, Shape, BufferGeometry, BufferAttribute,
  DynamicDrawUsage, CanvasTexture, DirectionalLight, HemisphereLight, PMREMGenerator, SRGBColorSpace, NeutralToneMapping, PCFShadowMap,
  DoubleSide, RoomEnvironment,
} from "./vendor/three.js";

const FOV = 30, FAR = 16, TAN = Math.tan((FOV * Math.PI) / 360);
const BONE = "#f7eddd", INK = "#140d0e", WINE = "#7a1730", EYE = "#ffc247", EAR = "#7fe0cb", RED = "#ff4b3e", PORT = "#6b5458";

const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x));
const lerp = (a, b, t) => a + (b - a) * t;
const ramp = (a, b, x) => { const t = clamp((x - a) / (b - a)); return t * t * (3 - 2 * t); };
const damp = (a, b, rate, dt) => lerp(a, b, 1 - Math.exp(-rate * dt));

// ------------------------------------------------------------------ shapes
const HX = 1.7, HY = 1.7, HZ = 0.8, RC = 0.9, RB = 0.42;   // half sizes of the head, its corners and its soft edge

function rounded(w, h, r) {
  const s = new Shape(), x = -w / 2, y = -h / 2;
  s.moveTo(x + r, y); s.lineTo(x + w - r, y); s.absarc(x + w - r, y + r, r, -Math.PI / 2, 0);
  s.lineTo(x + w, y + h - r); s.absarc(x + w - r, y + h - r, r, 0, Math.PI / 2);
  s.lineTo(x + r, y + h); s.absarc(x + r, y + h - r, r, Math.PI / 2, Math.PI);
  s.lineTo(x, y + r); s.absarc(x + r, y + r, r, Math.PI, Math.PI * 1.5);
  return s;
}
/** How far a point is from the head's skin; negative inside. */
function skin(x, y, z) {
  const qx = Math.abs(x) - HX + RC, qy = Math.abs(y) - HY + RC;
  const flat = Math.hypot(Math.max(qx, 0), Math.max(qy, 0)) + Math.min(Math.max(qx, qy), 0) - RC;
  const a = flat + RB, b = Math.abs(z) - HZ + RB;
  return Math.hypot(Math.max(a, 0), Math.max(b, 0)) + Math.min(Math.max(a, b), 0) - RB;
}
function out(x, y, z, v) {
  const e = 1e-3;
  return v.set(skin(x + e, y, z) - skin(x - e, y, z), skin(x, y + e, z) - skin(x, y - e, z), skin(x, y, z + e) - skin(x, y, z - e)).normalize();
}
/** A thick slab facing you, with a soft edge all round. */
function block(w, h, d, r, bevel = 0.03, seg = 4) {
  const g = new ExtrudeGeometry(rounded(w - bevel * 2, h - bevel * 2, Math.max(0.01, r - bevel)), { depth: Math.max(0.001, d - bevel * 2), bevelEnabled: true, bevelSize: bevel, bevelThickness: bevel, bevelSegments: seg, curveSegments: 16 });
  g.translate(0, 0, bevel);
  return g;
}
function headShape() {
  const g = new ExtrudeGeometry(rounded((HX - RB) * 2, (HY - RB) * 2, RC - RB), { depth: (HZ - RB) * 2, bevelEnabled: true, bevelSize: RB, bevelThickness: RB, bevelSegments: 14, curveSegments: 28 });
  g.translate(0, 0, RB - HZ);
  const p = g.attributes.position, n = g.attributes.normal, v = new Vector3();
  for (let i = 0; i < p.count; i++) { out(p.getX(i), p.getY(i), p.getZ(i), v); n.setXYZ(i, v.x, v.y, v.z); }
  return g;
}
function sheet(w, h, r) {
  const g = new ShapeGeometry(rounded(w, h, r), 14), p = g.attributes.position, uv = g.attributes.uv;
  for (let i = 0; i < p.count; i++) uv.setXY(i, p.getX(i) / w + 0.5, p.getY(i) / h + 0.5);
  return g;
}
const mould = (profile, seg = 72) => new LatheGeometry(profile.map(([r, z]) => new Vector2(r, z)), seg).rotateX(Math.PI / 2);

// The icon's own drawing, 1024 wide, moved onto the head.
const U = (1.13 / 1024) * HX * 2, SLOPE = (17 * Math.PI) / 180;
const at = (x, y) => [((x * 1.13 - 62) / 1024 - 0.5) * HX * 2, -((y * 1.13 - 106) / 1024 - 0.5) * HY * 2];
const tilted = (x, y) => { const dx = x - 512, dy = y - 512, c = Math.cos(SLOPE), s = Math.sin(SLOPE); return at(512 + c * dx + s * dy, 512 - s * dx + c * dy); };

/** The patch: a stitched cushion of cloth, hanging from its top edge at 0, 0. */
function patchShape() {
  const o = (x, y) => [(x - 310) * U, -(y - 322) * U], s = new Shape();
  s.moveTo(...o(118, 330)); s.bezierCurveTo(...o(220, 304), ...o(400, 304), ...o(502, 330)); s.bezierCurveTo(...o(520, 520), ...o(440, 722), ...o(310, 722)); s.bezierCurveTo(...o(180, 722), ...o(100, 520), ...o(118, 330));
  const edge = s.getSpacedPoints(96).slice(0, -1), mid = new Vector2(...o(310, 500)), RINGS = 14, HIGH = 0.15, pos = [], idx = [], n = edge.length;
  const high = (t) => HIGH * Math.pow(Math.max(0, 1 - t * t), 0.55) + 0.012;
  for (let k = 0; k <= RINGS; k++) { const t = Math.sin((k / RINGS) * Math.PI / 2); for (const e of edge) pos.push(mid.x + (e.x - mid.x) * t, mid.y + (e.y - mid.y) * t, high(t)); }
  for (const e of edge) pos.push(e.x, e.y, -0.03);
  for (let k = 0; k <= RINGS; k++) for (let i = 0; i < n; i++) { const a = k * n + i, b = k * n + ((i + 1) % n); idx.push(a, a + n, b, b, a + n, b + n); }
  const g = new BufferGeometry(); g.setAttribute("position", new BufferAttribute(new Float32Array(pos), 3)); g.setIndex(idx); g.computeVertexNormals();
  if (g.attributes.normal.getZ(n * 4) < 0) { idx.reverse(); g.setIndex(idx); g.computeVertexNormals(); }
  const inner = edge.map((e) => new Vector2(mid.x + (e.x - mid.x) * 0.86, mid.y + (e.y - mid.y) * 0.86)), stitches = [];
  for (let i = 0; i < n; i += 4) { const p = inner[i], q = inner[(i + 2) % n]; stitches.push({ x: (p.x + q.x) / 2, y: (p.y + q.y) / 2, a: Math.atan2(q.y - p.y, q.x - p.x), z: high(0.86) }); }
  return { g, stitches };
}

/** The strap: a ribbon that hugs the head all the way round. */
function strapShape() {
  const along = new Vector3(Math.cos(SLOPE), Math.sin(SLOPE), 0), across = new Vector3(-Math.sin(SLOPE), Math.cos(SLOPE), 0), [cx, cy] = tilted(512, 359);
  const mid = across.clone().multiplyScalar(new Vector3(cx, cy, 0).dot(across)), WIDE = 74 * U, N = 200, M = 6, pos = [], nor = [], idx = [], d = new Vector3(), p = new Vector3(), v = new Vector3();
  for (let i = 0; i <= N; i++) {
    const t = (i / N) * Math.PI * 2; d.copy(along).multiplyScalar(Math.cos(t)); d.z = Math.sin(t);
    for (let j = 0; j <= M; j++) {
      p.copy(mid).addScaledVector(across, (j / M - 0.5) * WIDE);
      for (let k = 0; k < 70; k++) { const s = -skin(p.x, p.y, p.z); if (s < 1e-4) break; p.addScaledVector(d, s); }
      out(p.x, p.y, p.z, v); const lift = j === 0 || j === M ? -0.01 : 0.028;
      pos.push(p.x + v.x * lift, p.y + v.y * lift, p.z + v.z * lift); nor.push(v.x, v.y, v.z);
    }
  }
  for (let i = 0; i < N; i++) for (let j = 0; j < M; j++) { const a = i * (M + 1) + j, b = a + M + 1; idx.push(a, a + 1, b, a + 1, b + 1, b); }
  const g = new BufferGeometry(); g.setAttribute("position", new BufferAttribute(new Float32Array(pos), 3)); g.setAttribute("normal", new BufferAttribute(new Float32Array(nor), 3)); g.setIndex(idx);
  return g;
}

const canvas2d = (w, h) => Object.assign(document.createElement("canvas"), { width: w, height: h });
function texture(c) { const t = new CanvasTexture(c); t.colorSpace = SRGBColorSpace; t.anisotropy = 8; return t; }
/** Fill a box with a picture, like background-size: cover. `fx` says which side to keep. */
function cover(x, im, w, h, fx = 0.5, zoom = 1) {
  const iw = im.naturalWidth || im.width, ih = im.naturalHeight || im.height, k = Math.max(w / iw, h / ih) * zoom;
  x.drawImage(im, (w - iw * k) * fx, (h - ih * k) * 0.5, iw * k, ih * k);
}
const picture = async (src) => { const im = new Image(); im.src = src; await im.decode(); return im; };

// ------------------------------------------------------------------ the lens: rings going down a barrel, and blades that blink
const eyeMaterial = () => new ShaderMaterial({
  uniforms: { open: { value: 1 }, look: { value: new Vector2() }, brass: { value: new Color(EYE) } },
  vertexShader: "varying vec2 q; void main(){ q = uv * 2. - 1.; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.); }",
  fragmentShader: `uniform float open; uniform vec2 look; uniform vec3 brass; varying vec2 q;
    void main(){
      vec3 c = vec3(.012, .005, .007);
      for (int i = 0; i < 5; i++) {
        float f = float(i), R = .98 - .125 * f, d = length(q + look * .075 * f), w = fwidth(d) + .004;
        vec3 wall = mix(vec3(.052, .020, .027), vec3(.009, .004, .005), f / 4.);
        wall *= .55 + .75 * smoothstep(-.8, .9, -q.x * .5 - q.y * .9);
        c = mix(wall, c, smoothstep(R - w, R + w, d));
        c += brass * (i == 2 ? .32 : .035) * (1. - smoothstep(0., w * 1.4, abs(d - R + .012)));
      }
      vec2 p = q + look * .34; float far = -9., which = 0.;
      for (int i = 0; i < 8; i++) { float a = float(i) * .7853982 + (1. - open) * 1.15; float d = dot(p, vec2(cos(a), sin(a))); if (d > far) { far = d; which = float(i); } }
      float R = length(p), hole = mix(-.02, .33, open), w = fwidth(far) + .003, blades = 1. - smoothstep(.46, .475, R);
      vec3 blade = mix(vec3(.03, .014, .018), vec3(.085, .042, .052), fract(which * .375 + .2)) * (.6 + .6 * (far - hole));
      c = mix(c, blade, blades * smoothstep(hole - w, hole + w, far));
      c = mix(c, vec3(.002, .001, .001), blades * (1. - smoothstep(hole - w, hole + w, far)));
      gl_FragColor = vec4(c, 1.);
      #include <colorspace_fragment>
    }`,
});

// ------------------------------------------------------------------ a cable: hangs between two plugs and swings
class Cable {
  constructor(color, plugMat, tipMat) {
    this.N = 52; this.R = 10; const n = (this.N + 1) * (this.R + 1), idx = [];
    const g = new BufferGeometry(); this.pos = new BufferAttribute(new Float32Array(n * 3), 3).setUsage(DynamicDrawUsage); this.nor = new BufferAttribute(new Float32Array(n * 3), 3).setUsage(DynamicDrawUsage);
    g.setAttribute("position", this.pos); g.setAttribute("normal", this.nor);
    for (let i = 0; i < this.N; i++) for (let j = 0; j < this.R; j++) { const a = i * (this.R + 1) + j, b = a + this.R + 1; idx.push(a, a + 1, b, b, a + 1, b + 1); }
    g.setIndex(idx);
    this.group = new Group(); this.mesh = new Mesh(g, new MeshPhysicalMaterial({ color, roughness: 0.4, clearcoat: 0.5, clearcoatRoughness: 0.35 }));
    this.mesh.castShadow = true; this.mesh.frustumCulled = false; this.group.add(this.mesh);
    const body = mould([[0, 0], [0.62, 0], [0.8, 0.12], [1, 0.5], [1, 2.9], [0.86, 3.2], [0.42, 3.3], [0.42, 4.2]], 28), tip = mould([[0.42, -1.5], [0.42, 0.1]], 20);
    this.plugs = [0, 1].map(() => { const p = new Group(), b = new Mesh(body, plugMat), t = new Mesh(tip, tipMat); b.castShadow = true; p.add(b, t); this.group.add(p); return p; });
    this.p = [0, 1, 2, 3].map(() => new Vector3()); this.v = [new Vector3(), new Vector3()]; this.fresh = true;
  }
  point(t, v) { const s = 1 - t, [a, b, c, d] = this.p; return v.set(0, 0, 0).addScaledVector(a, s * s * s).addScaledVector(b, 3 * s * s * t).addScaledVector(c, 3 * s * t * t).addScaledVector(d, t * t * t); }
  /** From A, leaving along dA, to B, leaving along dB. `r` is how thick, `sag` how much cable there is to spare. */
  update(A, dA, B, dB, r, sag, dt, most = 46) {
    const [p0, p1, p2, p3] = this.p, L = r * 5.2 * 0.62;
    this.plugs[0].position.copy(A); this.plugs[1].position.copy(B);
    for (const [k, d] of [dA, dB].entries()) { this.plugs[k].quaternion.setFromUnitVectors(Z, d); this.plugs[k].scale.setScalar(r * 1.75); }
    p0.copy(A).addScaledVector(dA, L); p3.copy(B).addScaledVector(dB, L);
    const reach = clamp(p0.distanceTo(p3) * 0.5, r * 10, r * most);
    for (const [k, [end, d, p]] of [[p0, dA, p1], [p3, dB, p2]].entries()) {
      T.copy(end).addScaledVector(d, reach); T.y -= sag;
      if (this.fresh) p.copy(T);
      const v = this.v[k];
      for (let i = 0; i < 2; i++) { const h = dt / 2; v.addScaledVector(T2.copy(T).sub(p), 130 * h).multiplyScalar(Math.exp(-9 * h)); p.addScaledVector(v, h); }
    }
    this.fresh = false;
    const { N, R } = this, P = this.pos.array, M = this.nor.array; let o = 0;
    F.set(0, 0, 1);
    for (let i = 0; i <= N; i++) {
      const t = i / N; this.point(t, C1); this.point(Math.min(1, t + 0.01), C2); this.point(Math.max(0, t - 0.01), T); C2.sub(T).normalize();
      F.addScaledVector(C2, -F.dot(C2)).normalize(); G.crossVectors(C2, F);
      for (let j = 0; j <= R; j++) { const a = (j / R) * Math.PI * 2, c = Math.cos(a), s = Math.sin(a); for (const [q, k] of [["x", 0], ["y", 1], ["z", 2]]) { const n = F[q] * c + G[q] * s; M[o + k] = n; P[o + k] = C1[q] + n * r; } o += 3; }
    }
    this.pos.needsUpdate = this.nor.needsUpdate = true;
  }
}
const Z = new Vector3(0, 0, 1), T = new Vector3(), T2 = new Vector3(), C1 = new Vector3(), C2 = new Vector3(), F = new Vector3(), G = new Vector3();

// ------------------------------------------------------------------ the scene
export async function createScene({ canvas, eyes, ears, pics, onPatch }) {
  const renderer = new WebGLRenderer({ canvas, alpha: true, antialias: true, powerPreference: "high-performance" });
  renderer.outputColorSpace = SRGBColorSpace; renderer.toneMapping = NeutralToneMapping; renderer.shadowMap.enabled = true; renderer.shadowMap.type = PCFShadowMap;
  const small = matchMedia("(max-width: 760px)").matches;
  let dpr = Math.min(devicePixelRatio || 1, small ? 1.75 : 2);
  const scene = new Scene(), camera = new PerspectiveCamera(FOV, 1, 1, 60); camera.position.z = FAR;
  const pm = new PMREMGenerator(renderer); scene.environment = pm.fromScene(new RoomEnvironment(), 0.035).texture; pm.dispose();

  const sun = new DirectionalLight("#fff1dc", 2.5); sun.position.set(-5, 7.5, 9); sun.castShadow = true;
  sun.shadow.mapSize.setScalar(small ? 1024 : 2048); sun.shadow.radius = 7; sun.shadow.bias = -0.0005; sun.shadow.normalBias = 0.03;
  Object.assign(sun.shadow.camera, { left: -9, right: 9, top: 7, bottom: -7, near: 1, far: 30 });
  const sky = new HemisphereLight("#ffe9d6", "#4a0c1b", 0.7); scene.add(sun, sky);

  const mesh = (g, m, parent, x = 0, y = 0, z = 0) => { const o = new Mesh(g, m); o.position.set(x, y, z); o.castShadow = o.receiveShadow = true; parent.add(o); return o; };
  const bone = new MeshPhysicalMaterial({ color: BONE, roughness: 0.46, clearcoat: 0.45, clearcoatRoughness: 0.42 });
  const cloth = new MeshPhysicalMaterial({ color: WINE, roughness: 0.78, sheen: 0.7, sheenRoughness: 0.5, sheenColor: new Color("#ff7d95"), side: DoubleSide });
  const thread = new MeshStandardMaterial({ color: "#efd9c6", roughness: 0.8 });
  const black = new MeshPhysicalMaterial({ color: INK, roughness: 0.38, clearcoat: 0.6, clearcoatRoughness: 0.3, side: DoubleSide });
  const brass = new MeshStandardMaterial({ color: "#f3b13c", metalness: 0.92, roughness: 0.26, side: DoubleSide });
  const glass = new MeshPhysicalMaterial({ color: "#2a171c", transparent: true, opacity: 0.17, roughness: 0.03, clearcoat: 1, clearcoatRoughness: 0.02, envMapIntensity: 2.4, depthWrite: false });
  const metal = new MeshStandardMaterial({ color: "#d8cdbd", metalness: 0.85, roughness: 0.3 });
  const shine = new MeshBasicMaterial({ color: "#fffdf8", toneMapped: false });
  const eyeInk = new MeshBasicMaterial({ color: EYE, toneMapped: false }), earInk = new MeshBasicMaterial({ color: EAR, toneMapped: false }), redInk = new MeshBasicMaterial({ color: RED, toneMapped: false });

  // ---------------------------------------------------------------- the head
  const head = new Group(); head.rotation.order = "YXZ"; scene.add(head);
  const face = mesh(headShape(), bone, head);
  const { g: patchGeo, stitches } = patchShape();
  const band = cloth.clone(); band.sheen = 0.15; band.color.set("#6d142b");
  mesh(strapShape(), band, head).castShadow = false;
  const sew = (parent) => { const m = new InstancedMesh(new BoxGeometry(0.095, 0.026, 0.02), thread, stitches.length), o = new Group(); for (const [i, s] of stitches.entries()) { o.position.set(s.x, s.y, s.z + 0.004); o.rotation.z = s.a; o.updateMatrix(); m.setMatrixAt(i, o.matrix); } parent.add(m); return m; };
  const patch = new Group(); patch.position.set(...tilted(310, 322), HZ + 0.045); patch.rotation.order = "ZXY"; patch.rotation.z = SLOPE; head.add(patch);
  const flap = mesh(patchGeo, cloth, patch); sew(patch);
  // the other eye, under the patch
  const [ox, oy] = tilted(310, 500), other = new Group(); other.position.set(ox, oy, HZ + 0.012); head.add(other);
  const lid = new Mesh(new CircleGeometry(0.34, 48), new MeshBasicMaterial({ color: INK })); other.add(lid);
  const spark = new Mesh(new CircleGeometry(0.1, 32), shine); spark.position.set(-0.11, 0.12, 0.004); other.add(spark);

  // the lens
  const lens = new Group(); lens.position.set(...at(702, 560), HZ - 0.04); head.add(lens);
  mesh(mould([[0.795, -0.1], [0.795, 0.36], [0.765, 0.44], [0.70, 0.46], [0.68, 0.42]]), black, lens);
  mesh(mould([[0.715, 0.40], [0.715, 0.50], [0.68, 0.54], [0.60, 0.54], [0.565, 0.49], [0.565, 0.24]]), brass, lens).castShadow = false;
  const iris = eyeMaterial(), eye = new Mesh(new CircleGeometry(0.575, 72), iris); eye.position.z = 0.27; lens.add(eye);
  const dome = new Mesh(new SphereGeometry(0.98, 48, 16, 0, Math.PI * 2, 0, 0.61).rotateX(Math.PI / 2).translate(0, 0, -0.42), glass); dome.renderOrder = 4; lens.add(dome);
  const big = new Mesh(new CircleGeometry(0.15, 40), shine), little = new Mesh(new CircleGeometry(0.06, 28), shine); lens.add(big, little);
  // and it finds this funny
  {
    const pts = [], N = 26, a = at(452, 850), b = at(520, 880), c = at(600, 872), d = at(664, 822);
    for (let i = 0; i <= N; i++) { const t = i / N, s = 1 - t, f = (k) => s * s * s * a[k] + 3 * s * s * t * b[k] + 3 * s * t * t * c[k] + t * t * t * d[k]; pts.push([f(0), f(1)]); }
    const s = new Shape(), w = 0.062, side = (k) => pts.map((p, i) => { const q = pts[Math.min(N, i + 1)], o = pts[Math.max(0, i - 1)], L = Math.hypot(q[0] - o[0], q[1] - o[1]); return [p[0] - ((q[1] - o[1]) / L) * w * k, p[1] + ((q[0] - o[0]) / L) * w * k]; });
    const up = side(1), down = side(-1).reverse(); s.moveTo(...up[0]); up.slice(1).forEach((p) => s.lineTo(...p));
    const arc = (p, from) => { for (let i = 1; i < 10; i++) { const r = from - (i / 10) * Math.PI; s.lineTo(p[0] + Math.cos(r) * w, p[1] + Math.sin(r) * w); } };
    const ang = (p, q) => Math.atan2(q[1] - p[1], q[0] - p[0]); arc(pts[N], ang(pts[N - 1], pts[N]) + Math.PI / 2); down.forEach((p) => s.lineTo(...p)); arc(pts[0], ang(pts[0], pts[1]) - Math.PI / 2);
    const smirk = new Mesh(new ShapeGeometry(s), new MeshBasicMaterial({ color: INK, side: DoubleSide })); smirk.position.z = HZ + 0.006; head.add(smirk);
  }
  // the two sockets it hangs from: the axis it rolls on
  for (const [s, m] of [[-1, eyeInk], [1, earInk]]) { const o = mesh(new TorusGeometry(0.17, 0.05, 14, 40).rotateY(Math.PI / 2), m, head, s * (HX + 0.01), 0, 0); o.castShadow = false; mesh(new CylinderGeometry(0.16, 0.16, 0.04, 32).rotateZ(Math.PI / 2), black, head, s * HX, 0, 0).castShadow = false; }

  // ---------------------------------------------------------------- its back: the picture the call sees
  const back = new Group(); back.rotation.x = Math.PI; head.add(back);
  const SW = 2.86, SH = 2.16, SY = 0.24;
  mesh(block(SW + 0.22, SH + 0.22, 0.12, 0.34, 0.05), black, back, 0, SY, HZ - 0.03).castShadow = false;
  const shot = canvas2d(1144, 864), sx = shot.getContext("2d"), shotTex = texture(shot);
  const show = new Mesh(sheet(SW, SH, 0.24), new MeshBasicMaterial({ map: shotTex, toneMapped: false })); show.position.set(0, SY, HZ + 0.094); back.add(show);
  { // a little speaker, a knob and the light that says it's live
    const dots = new InstancedMesh(new CylinderGeometry(0.026, 0.026, 0.02, 14).rotateX(Math.PI / 2), black, 33), m = new Matrix4();
    for (let i = 0; i < 33; i++) dots.setMatrixAt(i, m.makeTranslation(-0.62 + (i % 11) * 0.09, -1.23 - Math.floor(i / 11) * 0.09, HZ + 0.004)); back.add(dots);
    mesh(mould([[0, 0.12], [0.1, 0.12], [0.125, 0.09], [0.125, -0.02]], 40), brass, back, 0.62, -1.32, HZ);
    mesh(new CylinderGeometry(0.045, 0.045, 0.03, 24).rotateX(Math.PI / 2), redInk, back, 0.94, -1.32, HZ + 0.01).castShadow = false;
  }
  // Cover: the big patch that swings over the picture
  const hatch = new Group(); hatch.position.set(0, SY + SH / 2 + 0.06, HZ + 0.13); hatch.scale.set(2.02, 1.62, 1.5); back.add(hatch);
  mesh(patchGeo, cloth, hatch); sew(hatch); hatch.visible = false;

  // the picture in layers: a backdrop, you, your name, and a pane to hold effects up to it
  const crop = (g, zoom = 1) => { const uv = g.attributes.uv, k = (SW / SH) / (16 / 9); for (let i = 0; i < uv.count; i++) uv.setXY(i, 0.5 + (uv.getX(i) - 0.5) * k / zoom, 0.5 + (uv.getY(i) - 0.5) / zoom); return g; };
  const flat = (im) => { const c = canvas2d(im.naturalWidth, im.naturalHeight); c.getContext("2d").drawImage(im, 0, 0); return texture(c); };
  const layer = (map, clear) => { const o = new Mesh(crop(sheet(SW, SH, 0.24)), new MeshBasicMaterial({ map, transparent: true, toneMapped: false, alphaTest: clear ? 0.02 : 0 })); o.position.y = SY; back.add(o); return o; };
  const rooms = Object.fromEntries(pics.rooms.map(([id, im]) => [id, flat(im)])), dressed = Object.fromEntries(pics.effects.map(([id, im]) => [id, flat(im)]));
  const room = layer(rooms[pics.rooms[0][0]]), you = layer(flat(pics.you), true); room.renderOrder = 1; you.renderOrder = 2;
  const tagC = canvas2d(620, 132), tx = tagC.getContext("2d"), tagTex = texture(tagC), tag = new Mesh(new PlaneGeometry(1.24, 0.264), new MeshBasicMaterial({ map: tagTex, transparent: true, toneMapped: false })); tag.renderOrder = 3; back.add(tag);
  const drawTag = () => { tx.clearRect(0, 0, 620, 132); tx.fillStyle = INK; tx.beginPath(); tx.roundRect(2, 14, 616, 104, 20); tx.fill(); tx.strokeStyle = "#f7eddd99"; tx.lineWidth = 3; tx.setLineDash([12, 9]); tx.beginPath(); tx.roundRect(12, 24, 596, 84, 13); tx.stroke(); tx.fillStyle = BONE; tx.textBaseline = "middle"; tx.font = '700 46px "Gabarito", sans-serif'; tx.fillText("Sam Vale", 40, 68); tx.fillStyle = "#b9a79e"; tx.font = '500 36px "Gabarito", sans-serif'; tx.fillText("Painter", 262, 69); tagTex.needsUpdate = true; };
  const PANE = 1.16, pane = new Group(); pane.renderOrder = 5; back.add(pane);
  const paneGeo = sheet(PANE, PANE, 0.2), paneMat = new MeshBasicMaterial({ map: dressed[pics.effects[0][0]], toneMapped: false }), paneFace = new Mesh(paneGeo, paneMat); paneFace.renderOrder = 5; pane.add(paneFace);
  { const ring = rounded(PANE + 0.13, PANE + 0.13, 0.26); ring.holes.push(rounded(PANE, PANE, 0.2)); const g = new ExtrudeGeometry(ring, { depth: 0.05, bevelEnabled: true, bevelSize: 0.022, bevelThickness: 0.022, bevelSegments: 4, curveSegments: 14 }); mesh(g, brass, pane, 0, 0, -0.03).castShadow = false; }
  const paneUV = Float32Array.from(paneGeo.attributes.uv.array);

  // ---------------------------------------------------------------- the jacks: cameras as lenses, microphones as meters
  const shell = mould([[0, 0], [0.96, 0], [1, 0.05], [1, 0.34], [0.95, 0.42], [0.86, 0.42], [0.84, 0.36]], 64), rim = mould([[0.95, 0.40], [0.95, 0.455], [0.92, 0.475], [0.87, 0.475], [0.845, 0.44]], 64);
  const disc = new CircleGeometry(0.86, 56), capGlass = new SphereGeometry(1.7, 40, 10, 0, Math.PI * 2, 0, 0.53).rotateX(Math.PI / 2).translate(0, 0, -1.06), nub = new TorusGeometry(0.13, 0.055, 12, 28).rotateY(Math.PI / 2);
  const jack = (kind, item, i) => {
    const g = new Group(), side = kind === "eye" ? 1 : -1, ring = new MeshBasicMaterial({ color: PORT, toneMapped: false }); mesh(shell, black, g); mesh(rim, ring, g).castShadow = false;
    let bars = null;
    if (kind === "eye") {
      const c = canvas2d(256, 256), x = c.getContext("2d"); cover(x, item.pic, 256, 256, item.fx, item.zoom);
      const f = new Mesh(disc, new MeshBasicMaterial({ map: texture(c), toneMapped: false })); f.position.z = 0.34; g.add(f);
      const d = new Mesh(capGlass, glass); d.renderOrder = 4; g.add(d);
    } else {
      const f = new Mesh(disc, new MeshBasicMaterial({ color: "#0c0708" })); f.position.z = 0.34; g.add(f);
      bars = [0, 1, 2, 3, 4].map((k) => { const b = new Mesh(new BoxGeometry(0.1, 1, 0.08), new MeshBasicMaterial({ color: PORT, toneMapped: false })); b.position.set((k - 2) * 0.2, 0, 0.4); b.scale.y = 0.1; g.add(b); return b; });
    }
    const port = mesh(nub, ring, g, side * 1.04, 0, 0.2); port.castShadow = false;
    scene.add(g);
    return { kind, i, g, ring, bars, port, out: side, side, lift: 0, on: 0, tx: 0, ty: 0, slot: null, stagger: clamp(i * 0.16 + (kind === "ear" ? 0.1 : 0)), spin: ((i * 53) % 7) / 7 - 0.5 };
  };
  const jacks = [...eyes.map((e, i) => jack("eye", e, i)), ...ears.map((e, i) => jack("ear", e, i))];
  const yolk = new Cable(EYE, bone, metal), mint = new Cable(EAR, bone, metal); scene.add(yolk.group, mint.group);

  // ---------------------------------------------------------------- sound: a row of bars going through the ear
  const sound = new Group(); scene.add(sound);
  const BARS = 47, barGeo = new CylinderGeometry(0.036, 0.036, 1, 10), noise = new InstancedMesh(barGeo, new MeshBasicMaterial({ color: "#8b6f72", toneMapped: false }), BARS), dog = new InstancedMesh(barGeo, eyeInk, BARS), voice = new InstancedMesh(barGeo, earInk, BARS);
  for (const m of [noise, dog, voice]) { m.instanceMatrix.setUsage(DynamicDrawUsage); m.frustumCulled = false; sound.add(m); }
  const hoop = mesh(new TorusGeometry(1.16, 0.105, 20, 90).rotateY(Math.PI / 2), new MeshPhysicalMaterial({ color: EAR, roughness: 0.35, clearcoat: 0.6 }), sound); hoop.castShadow = false;
  { const collar = mesh(new TorusGeometry(1.31, 0.075, 16, 90).rotateY(Math.PI / 2), black, sound); collar.castShadow = false; }

  // ---------------------------------------------------------------- the house: a phone, the hub and a laptop
  const house = new Group(); scene.add(house);
  const phone = new Group(), hub = new Group(), mac = new Group(); house.add(phone, hub, mac);
  const screenOf = (im, w, h, px) => { const c = canvas2d(px, Math.round((px * h) / w)); cover(c.getContext("2d"), im, c.width, c.height); return new MeshBasicMaterial({ map: texture(c), toneMapped: false }); };
  mesh(block(1.02, 2.1, 0.13, 0.17, 0.045), black, phone); { const s = new Mesh(sheet(0.93, 2.01, 0.13), screenOf(pics.phone, 0.93, 2.01, 420)); s.position.z = 0.132; phone.add(s); }
  mesh(block(2.7, 1.8, 0.09, 0.13, 0.03), metal, mac); { const s = new Mesh(sheet(2.56, 1.66, 0.08), screenOf(pics.mac, 2.56, 1.66, 1100)); s.position.z = 0.092; mac.add(s); }
  { const k = mesh(block(2.7, 1.5, 0.1, 0.13, 0.03), metal, mac, 0, -0.9, 0.05); k.rotation.x = -Math.PI / 2 + 0.2; k.position.set(0, -1.02, 0.72); }
  mesh(block(2.0, 0.62, 1.2, 0.2, 0.07), black, hub, 0, 0, -0.6);
  mesh(new CylinderGeometry(0.05, 0.05, 0.03, 24).rotateX(Math.PI / 2), earInk, hub, 0.74, 0, 0.61).castShadow = false;
  for (let i = 0; i < 5; i++) mesh(block(0.05, 0.3, 0.02, 0.025, 0.008), metal, hub, -0.78 + i * 0.13, 0, 0.6).castShadow = false;
  const packets = Array.from({ length: 6 }, (_, i) => { const o = new Mesh(new SphereGeometry(1, 16, 12), shine); scene.add(o); return { o, cable: i < 3 ? yolk : mint, at: (i % 3) / 3 }; });

  // ---------------------------------------------------------------- the wall it all casts a shadow on
  const wall = new Mesh(new PlaneGeometry(60, 40), new ShadowMaterial({ color: "#16030a", opacity: 0.42 })); wall.position.z = -1.35; wall.receiveShadow = true; scene.add(wall);
  let smudge = null;
  if (!shadowsWork()) {   // Safari on iPhone: every shadow lookup says "dark", so draw one
    renderer.shadowMap.enabled = false; sun.castShadow = false; wall.visible = false;
    const c = canvas2d(256, 256), x = c.getContext("2d"), g = x.createRadialGradient(128, 128, 40, 128, 128, 128); g.addColorStop(0, "rgba(22,3,10,.75)"); g.addColorStop(0.55, "rgba(22,3,10,.45)"); g.addColorStop(1, "rgba(22,3,10,0)"); x.fillStyle = g; x.fillRect(0, 0, 256, 256);
    smudge = new Mesh(new PlaneGeometry(5.6, 5.6), new MeshBasicMaterial({ map: new CanvasTexture(c), transparent: true, depthWrite: false })); smudge.renderOrder = -2; scene.add(smudge);
  }
  function shadowsWork() {   // draw nothing but the empty wall: it must come out clear
    const seen = scene.children.filter((o) => o !== wall && !o.isLight), gl = renderer.getContext(), px = new Uint8Array(4), was = seen.map((o) => o.visible);
    seen.forEach((o) => { o.visible = false; }); renderer.setSize(16, 16, false); renderer.render(scene, camera); gl.readPixels(8, 8, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px); seen.forEach((o, i) => { o.visible = was[i]; });
    return px[3] < 12;
  }

  // ---------------------------------------------------------------- state
  const view = { w: 1, h: 1, k: 1, tall: false }, spot = {};
  let u = 0, uS = 0, born = 0, running = false, raf = 0, last = 0, slow = 0, frames = 0, onFrame = () => {};
  let eyeOn = 0, earOn = 0, shown = -1, next = 0, wipe = 1, covered = 0, coverWant = 0, hover = null, wink = 0, winkFor = 0, nextBlink = 2.6, snap = 0, effect = pics.effects[0][0], roomId = pics.rooms[0][0], filter = "steady", roomDrop = 1;
  const loud = { noise: 1, dog: 1 }, ptr = { x: 0, y: 0, sx: 0, sy: 0, inside: false }, hold = { x: 0.35, y: 0.3 };
  const eyeEnd = new Vector3(), earEnd = new Vector3(), v = new Vector3(), v1 = new Vector3(), v2 = new Vector3(), dA = new Vector3(), dB = new Vector3(), sockL = new Vector3(), sockR = new Vector3(), q = new Quaternion(), m4 = new Matrix4(), ray = new Raycaster(), mouse = new Vector2();
  /** A place on the page, in pixels, as a place in the scene. */
  const place = (x, y, z, to) => { const k = (view.k * (FAR - z)) / FAR; return to.set((x - view.w / 2) * k, (view.h / 2 - y) * k, z); };

  // the picture on its back
  function paint() {
    const w = shot.width, h = shot.height, draw = (i) => { const e = eyes[i]; if (e) cover(sx, e.pic, w, h, 0.5); };
    sx.fillStyle = "#0c0708"; sx.fillRect(0, 0, w, h);
    const t = clamp(wipe), shut = Math.abs(t * 2 - 1), r = Math.pow(shut, 1.4) * Math.hypot(w, h) * 0.52;
    sx.save(); sx.beginPath(); if (t < 1) { for (let i = 0; i < 8; i++) { const a = (i / 8) * Math.PI * 2 + (1 - shut) * 1.3; sx.lineTo(w / 2 + Math.cos(a) * r * 1.08, h / 2 + Math.sin(a) * r * 1.08); } sx.closePath(); sx.clip(); }
    draw(t < 0.5 ? shown : next); sx.restore(); shotTex.needsUpdate = true;
  }
  function look(i) { if (i === next && wipe >= 1) return; shown = wipe < 0.5 ? shown : next; next = i; wipe = 0; }

  function resize(w, h, rooms_, tall) {
    if (rooms_) view.room = rooms_; view.tall = tall ?? view.tall;
    Object.assign(view, { w, h, k: (2 * FAR * TAN) / h });
    renderer.setPixelRatio(dpr); renderer.setSize(w, h, false); camera.aspect = w / h; camera.updateProjectionMatrix();
    const R = view.room, size = (px) => (px * view.k) / (HX * 2), t = view.tall;
    const mid = (R.hero.top + R.hero.bottom) / 2, high = R.hero.bottom - R.hero.top;
    spot.hero = { x: R.hero.x, y: mid, s: size(Math.min(high * 0.86, R.hero.width * 0.9)), yaw: t ? 0 : -0.2, tilt: 0.05 };
    spot.bay = { x: R.bay.x, y: R.bay.y, s: size(R.bay.size), yaw: 0, tilt: 0 };
    const cx = t ? 0.5 * w : 0.69 * w, cy = R.steps;
    spot.room = { x: t ? 0.56 * w : 0.73 * w, y: cy, s: size(t ? Math.min(0.34 * h, 0.56 * w) : Math.min(0.56 * h, 0.33 * w)), yaw: t ? -0.62 : -0.66, tilt: 0.16 };
    spot.dress = { x: cx, y: cy, s: size(t ? Math.min(0.42 * h, 0.8 * w) : Math.min(0.74 * h, 0.43 * w)), yaw: -0.14, tilt: 0.05 };
    spot.sound = { x: cx, y: -0.62 * h, s: spot.dress.s, yaw: 0.3, tilt: 0.4 };
    spot.home = { x: cx, y: cy - (t ? 0.115 : 0.13) * h, s: size(t ? Math.min(0.2 * h, 0.42 * w) : Math.min(0.34 * h, 0.2 * w)), yaw: 0, tilt: 0.03 };
    spot.unit = view.k * (t ? Math.min(w, h * 0.56) : Math.min(w * 0.62, h * 0.98));   // how wide a picture may be, in scene units
  }

  function pose(dt, time) {
    const age = time - born, wide = !view.tall;
    const roll = ramp(0.16, 1.3, uS), k2 = ramp(2.2, 3.0, uS), k3 = ramp(3.95, 4.45, uS), k4 = ramp(5.0, 5.6, uS), k5 = ramp(6.1, 6.75, uS);
    const chain = (f) => { let a = f(spot.hero); a = lerp(a, f(spot.bay), roll); a = lerp(a, f(spot.room), k2); a = lerp(a, f(spot.dress), k3); a = lerp(a, f(spot.sound), k4); return lerp(a, f(spot.home), k5); };
    ptr.sx = damp(ptr.sx, ptr.x, 5, dt); ptr.sy = damp(ptr.sy, ptr.y, 5, dt);

    // --- the head
    const hello = clamp((age - 0.1) / 1.1), pop = 1 - Math.pow(1 - hello, 4), free = 1 - roll + k5, soft = 0.34 * free + 0.07 * (1 - free);
    const bob = Math.sin(time * 1.3) * 0.045 * free, hx = chain((s) => s.x), hy = chain((s) => s.y), hs = chain((s) => s.s);
    place(hx, hy, 0, head.position); head.position.y += bob * hs - (1 - pop) * 3.2 + Math.sin(roll * Math.PI) * 0.3 * hs; head.scale.setScalar(hs);
    const turns = roll + k5;   // it rolls over its own axis, so left stays left
    head.rotation.set(-turns * Math.PI + chain((s) => s.tilt) + ptr.sy * soft * 0.8, chain((s) => s.yaw) + ptr.sx * soft, 0);
    head.updateMatrixWorld(true);

    // --- its eye
    nextBlink -= dt; if (nextBlink < 0) nextBlink = 2.4 + Math.random() * 3.6;
    snap = Math.max(0, snap - dt);
    const lidT = Math.min(nextBlink < 0.2 ? Math.abs(nextBlink - 0.1) / 0.1 : 1, snap > 0 ? Math.abs(snap - 0.16) / 0.16 : 1), wake = clamp((age - 0.8) / 0.4);
    const lx = ptr.sx * free, ly = ptr.sy * free; iris.uniforms.open.value = lidT * wake; iris.uniforms.look.value.set(-lx * 0.95, ly * 0.95);
    lens.rotation.set(ly * 0.2, lx * 0.24, 0);
    big.position.set(-0.19 - lx * 0.05, 0.21 + ly * 0.05, 0.5); little.position.set(0.22 - lx * 0.07, -0.23 + ly * 0.07, 0.505);
    winkFor = Math.max(0, winkFor - dt); wink = damp(wink, winkFor > 0 ? 1 : 0, winkFor > 0 ? 9 : 6.5, dt);
    patch.rotation.x = -wink * 1.95; other.scale.set(1, clamp(winkFor > 0 && winkFor < 0.75 && winkFor > 0.55 ? Math.abs(winkFor - 0.65) / 0.1 : 1, 0.06), 1); spark.position.x = -0.11 + lx * 0.08; other.visible = wink > 0.02;
    face.visible = true;

    // --- the picture on its back
    covered = damp(covered, coverWant, coverWant ? 8 : 10, dt); hatch.visible = covered > 0.01 && turns > 0.3;
    if (hatch.visible) { hatch.rotation.x = -2.9 * (1 - covered) + Math.sin(covered * Math.PI) * 0.16; const s = Math.min(1, covered * 3); hatch.scale.set(2.02 * s, 1.62 * s, 1.5 * s); }
    const inLayers = k2 * (1 - k4); if (inLayers > 0.25 && next !== 0) look(0);
    if (wipe < 1) { wipe = Math.min(1, wipe + dt / 0.62); paint(); }
    const apart = k2 * (1 - k3), z0 = HZ + 0.1;
    roomDrop = damp(roomDrop, 1, 7, dt);
    const lay = ramp(2.55, 3.1, uS) * (1 - k4), youZ = z0 + 0.012 + apart * (wide ? 1.72 : 1.5), roomZ = z0 + 0.006 + apart * (wide ? 0.86 : 0.75);
    room.visible = you.visible = tag.visible = lay > 0.002; room.material.opacity = lay * roomDrop; room.position.set(0, SY + (1 - ramp(2.55, 3.15, uS)) * 1.4 + (1 - roomDrop) * 0.5, roomZ); you.material.opacity = Math.min(1, k2 * 2.2); you.position.z = youZ;
    tag.material.opacity = ramp(2.85, 3.2, uS) * (1 - k4); tag.position.set(-SW / 2 + 0.76, SY - SH / 2 + 0.26, youZ + 0.006 + apart * 0.5);
    show.material.color.setScalar(1 - apart * 0.5);

    // --- the pane
    const paneOn = ramp(4.0, 4.5, uS) * (1 - ramp(4.95, 5.3, uS)); pane.visible = paneOn > 0.01;
    if (pane.visible) {
      let gx = Math.sin(time * 0.7) * 0.55 + 0.15, gy = Math.sin(time * 1.13) * 0.3 + 0.1;
      if (ptr.inside && ptr.fine && ptr.x > -0.25) { place((ptr.x * 0.5 + 0.5) * view.w, (ptr.y * 0.5 + 0.5) * view.h, 0, v); back.worldToLocal(v); gx = v.x; gy = v.y - SY; }
      const mx = SW / 2 - PANE / 2 + 0.04, my = SH / 2 - PANE / 2 + 0.04; hold.x = damp(hold.x, clamp(gx, -mx, mx), 9, dt); hold.y = damp(hold.y, clamp(gy, -my, my), 9, dt);
      pane.position.set(hold.x, SY + hold.y + (1 - paneOn) * 2.6, z0 + 0.3); pane.rotation.set((hold.y - gy) * 0.1, (gx - hold.x) * 0.16, 0);
      const uv = paneGeo.attributes.uv, cropX = (SW / SH) / (16 / 9); for (let i = 0; i < uv.count; i++) uv.setXY(i, 0.5 + ((hold.x + (paneUV[i * 2] - 0.5) * PANE) / SW) * cropX, 0.5 + (hold.y + (paneUV[i * 2 + 1] - 0.5) * PANE) / SH); uv.needsUpdate = true;
    }

    // --- the jacks fly out of it and land on their labels
    const fly = clamp((uS - 0.42) / 0.98), gone = clamp((uS - 2.12) / 0.62);
    for (const j of jacks) {
      const s = j.slot; if (!s) { j.g.visible = false; continue; }
      const f = clamp(fly * 1.6 - j.stagger * 0.6), p = f * f * (3 - 2 * f), b = clamp(gone * 1.7 - j.stagger * 0.7), on = (j.kind === "eye" ? eyeOn : earOn) === j.i, hov = hover === j;
      j.on = damp(j.on, on ? 1 : 0, 12, dt); j.lift = damp(j.lift, hov ? 1 : 0, 13, dt); j.tx = damp(j.tx, hov ? ptr.tx || 0 : 0, 12, dt); j.ty = damp(j.ty, hov ? ptr.ty || 0 : 0, 12, dt);
      place(s.x, s.y, 0.1 + j.lift * 0.5, v); const size = (s.size / 2) * view.k * 0.93, arc = Math.sin(p * Math.PI);
      v1.copy(head.position); v1.z = -0.6; v1.lerp(v, p); v1.z += arc * 2.4; v1.y += arc * 0.9 - b * b * view.h * view.k * 1.15; v1.x += b * j.spin * 1.6;
      j.g.position.copy(v1); j.g.scale.setScalar(size * lerp(0.35, 1, p)); j.g.rotation.set(arc * j.spin * 5 + b * j.spin * 5 + j.ty * 0.4, arc * -j.side * 2.6 + j.side * -0.12 + j.tx * 0.45, arc * j.spin * 2 + b * j.spin * 4);
      j.g.visible = p > 0.02 && b < 1; const c = j.kind === "eye" ? EYE : EAR; j.ring.color.set(PORT).lerp(tint.set(c), j.on);
      if (j.bars) for (const [k, bar] of j.bars.entries()) { const a = 0.14 + j.on * (0.2 + 0.52 * Math.abs(Math.sin(time * (5.1 + k * 1.3) + k * 2.1) * Math.sin(time * 2.3 + k))); bar.scale.y = a; bar.material.color.copy(j.ring.color); }
    }

    // --- sound
    const heard = k4 * (1 - k5); sound.visible = heard > 0.004;
    if (sound.visible) {
      const s = (spot.unit * (wide ? 0.82 : 0.94)) / 6.3; place(spot.dress.x, view.room.steps + (1 - k4) * view.h * 0.95 - k5 * view.h * 0.9, 0, sound.position); sound.scale.setScalar(s); sound.rotation.set(0.1 + ptr.sy * 0.05, (wide ? -0.36 : -0.3) + ptr.sx * 0.1, 0);
      loud.noise = damp(loud.noise, filter === "off" ? 1 : 0.045, 6, dt); loud.dog = damp(loud.dog, filter === "voice" ? 0.02 : 1, 6, dt);
      for (let i = 0; i < BARS; i++) {
        const x = -3.1 + (i / (BARS - 1)) * 6.2, t = time * 1.15 - x * 0.62, done = ramp(-0.12, 0.12, x);
        const syll = Math.pow(Math.abs(Math.sin(t * 2.3) * 0.62 + Math.sin(t * 3.7 + 1) * 0.42), 1.3) * (0.68 + 0.32 * Math.sin(t * 11.3)), hum = 0.36 + 0.24 * Math.sin(i * 12.9898 + Math.floor(time * 14 + i * 0.37) * 78.233), bark = Math.pow(Math.max(0, Math.sin(t * 0.93 + 2.2)), 26) * (0.8 + 0.2 * Math.sin(i * 3));
        const h1 = 0.05 + syll * 1.45, h2 = Math.max(0.001, hum * lerp(1, loud.noise, done)), h3 = Math.max(0.001, bark * 1.75 * lerp(1, loud.dog, done));
        voice.setMatrixAt(i, m4.makeScale(1, h1, 1).setPosition(x, 0, 0.05)); noise.setMatrixAt(i, m4.makeScale(Math.min(1, h2 * 9), h1 + h2, 1).setPosition(x, 0, -0.03)); dog.setMatrixAt(i, m4.makeScale(Math.min(1, h3 * 9), h1 + h3, 1).setPosition(x, 0, 0));
      }
      voice.instanceMatrix.needsUpdate = noise.instanceMatrix.needsUpdate = dog.instanceMatrix.needsUpdate = true;
    }

    // --- the house
    house.visible = k5 > 0.004;
    if (house.visible) {
      const un = spot.unit, rise = (1 - k5) * view.h * 0.8, hsz = spot.home.s, base = spot.home.y + (HY * hsz) / view.k;
      hub.scale.setScalar(hsz * 1.15); place(spot.home.x, base + (0.36 * hsz) / view.k + rise, 0, hub.position); hub.rotation.y = ptr.sx * 0.1;
      const g = un * 0.34, low = base + (0.5 * g) / view.k * (wide ? 0.2 : 0.55);
      phone.scale.setScalar(un * (wide ? 0.13 : 0.15)); place(spot.home.x - (un * (wide ? 0.33 : 0.36)) / view.k, low + rise * 1.3, 0.5, phone.position); phone.rotation.set(-0.05, 0.42 + ptr.sx * 0.15, 0.05);
      mac.scale.setScalar(un * (wide ? 0.115 : 0.112)); place(spot.home.x + (un * (wide ? 0.29 : 0.3)) / view.k, low + rise * 1.6, 0.4, mac.position); mac.rotation.set(0.05, -0.44 + ptr.sx * 0.15, 0); house.updateMatrixWorld(true);
    }

    // --- the cables
    const r = clamp(view.h * 0.0062, 4, 7) * view.k * (view.tall ? 0.8 : 1), sideL = v.set(-(HX + 0.02), 0, 0).applyMatrix4(head.matrixWorld), eyeJack = jacks.find((j) => j.kind === "eye" && j.i === eyeOn), earJack = jacks.find((j) => j.kind === "ear" && j.i === earOn);
    sockL.copy(sideL); sockR.set(HX + 0.02, 0, 0).applyMatrix4(head.matrixWorld); dB.set(-1, 0, 0).transformDirection(head.matrixWorld);
    const run = (cable, sock, j, from, end, sgn, gear) => {
      // where its far end is: above the page, in a jack, dropped, then in a device
      place(from[0], from[1], -0.6, v1); dA.set(0, -1, 0);
      const inJack = ramp(0.95, 1.5, uS);
      if (inJack > 0 && j?.slot) { v2.set(j.plugX * 1.05, j.plugY * 1.05, 0.2).applyMatrix4(j.g.matrixWorld); v1.lerp(v2, inJack); dA.lerp(v2.set(j.plugX, j.plugY - 0.12, 0.25), inJack).normalize(); }
      if (gone > 0) { place(spot.bay.x + sgn * view.w * 0.16, view.h * 1.5, 0.4, v2); v1.lerp(v2, ramp(0, 0.5, gone)); dA.lerp(v2.set(0, 1, 0), ramp(0, 0.4, gone)).normalize(); }
      if (k5 > 0) { v2.set(sgn > 0 ? -1.38 : 0.53, sgn > 0 ? -0.2 : 0.1, 0.06).applyMatrix4(gear.matrixWorld); v1.lerp(v2, k5); dA.lerp(v2.set(-sgn, -0.1, 0.35), k5).normalize(); }
      if (cable.fresh) end.copy(v1); const quick = inJack >= 1 && gone <= 0 ? 11 : 26; end.set(damp(end.x, v1.x, quick, dt), damp(end.y, v1.y, quick, dt), damp(end.z, v1.z, quick, dt));
      v2.copy(dB).multiplyScalar(-sgn); v2.y -= view.tall ? lerp(0.05, 0.95, inJack * (1 - k5)) : 0.05; v2.normalize();
      cable.group.visible = (heard < 0.98 || k5 > 0) && !(gone >= 1 && k5 <= 0);
      if (cable.group.visible) cable.update(end, dA, sock, v2.clone(), r, lerp(view.h * view.k * 0.05, view.h * view.k * 0.075, inJack) * (1 - k5 * 0.4) * (view.tall ? 1 - 0.8 * inJack : 1), dt, view.tall ? 22 : 46); else cable.fresh = true;
    };
    for (const j of jacks) j.g.updateMatrixWorld();
    const h = view.room.hero; run(yolk, sockL, eyeJack, [h.left, h.from ?? -80], eyeEnd, -1, phone); run(mint, sockR, earJack, [h.right, h.from ?? -80], earEnd, 1, mac);
    for (const p of packets) { p.o.visible = k5 > 0.9; if (p.o.visible) { const t = (time * 0.36 + p.at) % 1; p.cable.point(p.cable === yolk ? t : 1 - t, p.o.position); p.o.scale.setScalar(r * 1.65 * Math.min(1, Math.sin(t * Math.PI) * 3)); } }

    // --- light
    const dim = ramp(2.2, 3, uS); sun.intensity = lerp(2.5, 1.9, dim); sky.intensity = lerp(0.7, 0.42, dim); scene.environmentIntensity = lerp(0.62, 0.5, dim);
    wall.material.opacity = lerp(0.42, 0.55, dim) * (sound.visible ? 1 - heard : 1);
    if (smudge) { smudge.position.set(head.position.x + 0.35 * hs, head.position.y - 0.55 * hs, -1.6); smudge.scale.setScalar(hs); }
    return { room: ramp(3.0, 3.15, uS) * (1 - ramp(3.8, 3.95, uS)), home: ramp(6.7, 6.9, uS) };
  }
  const tint = new Color();

  const anchors = {
    you: () => v.set(-0.1, SY + SH / 2 - 0.2, you.position.z).applyMatrix4(back.matrixWorld), backdrop: () => v.set(0.62, SY + SH / 2 - 0.12, room.position.z).applyMatrix4(back.matrixWorld), left: () => v.set(1.24, SY + SH / 2 - 0.3, HZ + 0.1).applyMatrix4(back.matrixWorld),
    phone: () => v.set(0, -1.05, 0).applyMatrix4(phone.matrixWorld), hub: () => v.set(0, -0.31, 0.6).applyMatrix4(hub.matrixWorld), mac: () => v.set(0, -1.2, 0.9).applyMatrix4(mac.matrixWorld),
  };
  const project = (id) => { const p = anchors[id]().project(camera); return { x: (p.x * 0.5 + 0.5) * view.w, y: (0.5 - p.y * 0.5) * view.h }; };

  function frame(now) {
    if (!running) return;
    raf = requestAnimationFrame(frame);
    const t = now / 1000, real = t - last, dt = Math.min(0.04, real || 0.016); last = t; if (!born) born = t;
    uS = Math.abs(u - uS) < 0.0004 ? u : damp(uS, u, 9, dt);
    const state = pose(dt, t); renderer.render(scene, camera); onFrame(uS, state);
    if (++frames > 40 && real < 0.2) { slow = slow * 0.95 + (real > 0.026 ? 0.05 : 0); if (slow > 0.6 && dpr > 1) { dpr = Math.max(1, dpr * 0.75); slow = 0; frames = 0; resize(view.w, view.h); } }
  }

  await document.fonts.load('700 46px "Gabarito"').catch(() => {}); drawTag(); shown = next = 0; paint();
  return {
    resize, project, place, shadows: renderer.shadowMap.enabled,
    set onFrame(f) { onFrame = f; },
    setSlots(a, b) { jacks.forEach((j) => { j.slot = (j.kind === "eye" ? a : b)[j.i]; j.side = view.tall ? -j.out : j.out; const up = view.tall ? 0.95 : 0; j.plugX = Math.cos(up) * j.side; j.plugY = Math.sin(up); j.port.position.set(j.plugX * 1.04, j.plugY * 1.04, 0.2); j.port.rotation.z = up * j.side; }); },
    setScroll(x, jump) { u = x; if (jump) uS = x; },
    pointer(x, y, inside, fine) { ptr.x = (x / view.w) * 2 - 1; ptr.y = (y / view.h) * 2 - 1; ptr.inside = inside; ptr.fine = fine; if (!inside) ptr.x = ptr.y = 0; },
    hover(kind, i, x = 0, y = 0) { hover = kind ? jacks.find((j) => j.kind === kind && j.i === i) : null; ptr.tx = x; ptr.ty = y; },
    patch(kind, i) { if (kind === "eye") { eyeOn = i; look(i); } else earOn = i; onPatch?.(kind, i); },
    cover(on) { coverWant = on ? 1 : 0; },
    room(id) { if (id === roomId) return; roomId = id; room.material.map = rooms[id]; roomDrop = 0; },
    effect(id) { effect = id; paneMat.map = dressed[id]; },
    filter(id) { filter = id; },
    /** What's under the pointer on the face: "patch", "lens" or nothing. */
    touch(x, y) { if (uS > 0.4) return ""; mouse.set((x / view.w) * 2 - 1, 1 - (y / view.h) * 2); ray.setFromCamera(mouse, camera); if (ray.intersectObject(flap, false).length) return "patch"; return ray.intersectObject(dome, false).length ? "lens" : ""; },
    wink() { winkFor = 1.7; }, snap() { snap = 0.32; },
    start() { if (!running) { running = true; last = performance.now() / 1000; raf = requestAnimationFrame(frame); } }, stop() { running = false; cancelAnimationFrame(raf); },
  };
}
