// Eyepatch's page: scrolling drives one 3D scene (scene.js); this file owns the words, the patch bay's buttons and the tools.
// Without WebGL or with reduced motion the page is still, and the patch bay and the tools work all the same.
const root = document.documentElement;
const $ = (s, el = document) => el.querySelector(s);
const $$ = (s, el = document) => [...el.querySelectorAll(s)];
const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x));
const ramp = (a, b, x) => { const t = clamp((x - a) / (b - a)); return t * t * (3 - 2 * t); };
const still = !root.classList.contains("live");

const story = $(".story"), stage = $(".stage"), nav = $(".nav"), bay = $(".bay");
const tall = matchMedia("(max-width: 760px), (max-aspect-ratio: 17/20)"), low = matchMedia("(min-width: 761px) and (max-height: 620px) and (min-aspect-ratio: 17/20)");
// where the story rests, in screens from its top
const REST = { top: 0, bay: 1.78, inside: 3.42, dress: 4.72, sound: 5.85, home: 7.05 };
let scene = null;

// ------------------------------------------------------------------ the patch bay
const eyes = $$(".eyes button"), ears = $$(".ears button"), cover = $(".cover"), slotPic = $(".slot img");
const pressed = (list, i) => list.forEach((b, k) => b.setAttribute("aria-pressed", String(k === i)));
function patch(kind, i) {
  const list = kind === "eye" ? eyes : ears;
  pressed(list, i);
  $(`[data-now=${kind}]`).textContent = $("b", list[i]).textContent;
  if (kind === "eye") slotPic.src = `assets/pic/${list[i].dataset.pic}.webp`;
  scene?.patch(kind, i);
}
for (const [kind, list] of [["eye", eyes], ["ear", ears]]) for (const [i, b] of list.entries()) {
  b.addEventListener("click", () => patch(kind, i));
  b.addEventListener("pointermove", (e) => { if (e.pointerType === "touch") return; const r = $(".face", b).getBoundingClientRect(); scene?.hover(kind, i, clamp((e.clientX - r.left) / r.width * 2 - 1, -1, 1), clamp((e.clientY - r.top) / r.height * 2 - 1, -1, 1)); });
  b.addEventListener("pointerleave", () => scene?.hover());
  b.addEventListener("focus", () => { if (!b.matches(":focus-visible")) return; scene?.hover(kind, i); if (scene && Math.abs(stageAt() - REST.bay) > 0.35) goTo("bay"); });
  b.addEventListener("blur", () => scene?.hover());
}
cover.addEventListener("click", () => {
  const on = cover.getAttribute("aria-pressed") !== "true";
  cover.setAttribute("aria-pressed", String(on)); $("span", cover).textContent = on ? "Uncover" : "Cover";
  $(".now").classList.toggle("off", on); scene?.cover(on);
  if (!scene) slotPic.style.filter = on ? "brightness(0)" : "";
});
for (const group of $$("[data-pick]")) group.addEventListener("click", (e) => {
  const b = e.target.closest("button"); if (!b) return;
  pressed($$("button", group), $$("button", group).indexOf(b)); scene?.[group.dataset.pick](b.dataset.id);
});

// ------------------------------------------------------------------ getting around
const screenH = () => stage.offsetHeight || innerHeight;
const stageAt = () => (scrollY - story.offsetTop) / screenH();
function goTo(id, smooth = true) {
  const behavior = smooth && !still ? "smooth" : "instant";
  if (!still && id in REST) scrollTo({ top: story.offsetTop + REST[id] * screenH(), behavior });
  else (id === "top" ? document.body : document.getElementById(id))?.scrollIntoView({ behavior });
}
document.addEventListener("click", (e) => {
  const a = e.target.closest('a[href^="#"]'); if (!a) return;
  e.preventDefault(); const id = a.getAttribute("href").slice(1); goTo(id); history.replaceState(null, "", id === "top" ? location.pathname : "#" + id);
  if (a.classList.contains("skip")) $("#install a").focus({ preventScroll: true });
});

// ------------------------------------------------------------------ the tools: a cable from the one you pick to its picture
const belt = $(".belt"), tabs = $$(".row button"), articles = $$(".screen article"), wire = $$(".wire path"), socket = $(".wire circle");
let tool = 0;
const end = { x: 0, y: 0, vx: 0, vy: 0 }, goal = { x: 0, y: 0 }, into = { x: 0, y: 0 };
let across = true, swinging = 0;
function wireEnds() {
  const b = belt.getBoundingClientRect(), t = tabs[tool].getBoundingClientRect(), p = $("img", articles[tool]).getBoundingClientRect();
  across = innerWidth > 860;
  if (across) { goal.x = t.right - b.left; goal.y = t.top + t.height / 2 - b.top; into.x = p.left - b.left; into.y = p.top + p.height * 0.5 - b.top; }
  else { goal.x = t.left + t.width / 2 - b.left; goal.y = t.bottom - b.top; into.x = p.left + p.width / 2 - b.left; into.y = p.top - b.top; }
}
function drawWire() {
  const { x, y } = end, d = across
    ? `M${x} ${y}C${x + (into.x - x) * 0.55 + end.vy * 0.012} ${y + 46},${into.x - (into.x - x) * 0.6} ${into.y + 60 + Math.abs(end.vy) * 0.02},${into.x} ${into.y}`
    : `M${x} ${y}C${x} ${y + 34},${into.x} ${into.y - 40},${into.x} ${into.y}`;
  wire.forEach((p) => p.setAttribute("d", d)); socket.setAttribute("cx", into.x); socket.setAttribute("cy", into.y);
}
function swing(now) {
  const dt = Math.min(0.033, (now - (swing.last || now)) / 1000 || 0.016); swing.last = now;
  for (const k of ["x", "y"]) { end["v" + k] += ((goal[k] - end[k]) * 190 - end["v" + k] * 20) * dt; end[k] += end["v" + k] * dt; }
  drawWire();
  if (Math.abs(goal.x - end.x) + Math.abs(goal.y - end.y) + Math.abs(end.vx) + Math.abs(end.vy) > 0.4) swinging = requestAnimationFrame(swing);
  else { swinging = 0; swing.last = 0; Object.assign(end, goal, { vx: 0, vy: 0 }); drawWire(); }
}
function pick(i, jump = false) {
  tool = i;
  tabs.forEach((t, k) => { t.setAttribute("aria-selected", String(k === i)); t.tabIndex = k === i ? 0 : -1; articles[k].classList.toggle("on", k === i); });
  const img = $("img", articles[i]); img.loading = "eager";
  wireEnds();
  if (jump || still) { Object.assign(end, goal, { vx: 0, vy: 0 }); drawWire(); } else if (!swinging) swinging = requestAnimationFrame(swing);
  if (!jump && !still) { img.animate([{ clipPath: "circle(0% at 0% 50%)" }, { clipPath: "circle(125% at 0% 50%)" }], { duration: 620, easing: "cubic-bezier(.3,.7,.2,1)" }); $("p", articles[i]).animate([{ opacity: 0, transform: "translateY(12px)" }, { opacity: 1, transform: "none" }], { duration: 380, delay: 140, easing: "cubic-bezier(.2,.8,.2,1)", fill: "backwards" }); }
}
tabs.forEach((t, i) => {
  t.setAttribute("aria-controls", "tool-" + t.dataset.tool); articles[i].id = "tool-" + t.dataset.tool; articles[i].setAttribute("role", "tabpanel");
  t.addEventListener("click", () => { if (tool !== i) pick(i); if (!across) t.scrollIntoView({ behavior: still ? "instant" : "smooth", inline: "center", block: "nearest" }); });
  t.addEventListener("keydown", (e) => { const d = { ArrowDown: 1, ArrowRight: 1, ArrowUp: -1, ArrowLeft: -1 }[e.key]; if (!d) return; e.preventDefault(); const k = (i + d + tabs.length) % tabs.length; pick(k); tabs[k].focus(); });
});
pick(0, true);
new ResizeObserver(() => { wireEnds(); if (!swinging) { Object.assign(end, goal); drawWire(); } }).observe(belt);
$(".row").addEventListener("scroll", () => { wireEnds(); Object.assign(end, goal); drawWire(); }, { passive: true });

// ------------------------------------------------------------------ the film: its still picture is the lens it opens with, and the lens is the button
const film = $(".film video"), play = $(".film .play");
film.controls = false;
play.addEventListener("click", () => { film.controls = true; film.play().catch(() => {}); film.focus(); });
film.addEventListener("play", () => { film.controls = true; play.hidden = true; });

// ------------------------------------------------------------------ the page's colours, the menu and the face at the end
const light = [[$(".film"), "deep"], [$(".tools"), "bone"], [$(".phone"), "eye"], [$(".install"), "bone"], [$(".end"), "wine"]], COLOUR = { wine: "#3d0a15", deep: "#17080c", bone: "#f7eddd", eye: "#ffc247" };
let lastY = scrollY;
function onScroll() {
  const y = scrollY;
  if (Math.abs(y - lastY) > 6) { nav.classList.toggle("away", y > lastY && y > innerHeight * 0.3); lastY = y; }
  let here = scene && stageAt() > 2.7 ? "deep" : "wine";
  for (const [el, c] of light) if (el.getBoundingClientRect().top < 40) here = c;
  nav.classList.toggle("on-light", here === "bone" || here === "eye"); nav.style.setProperty("--here", COLOUR[here]);
  if (root.dataset.at !== here) { root.dataset.at = here; $("meta[name=theme-color]").content = COLOUR[here]; }
  scene?.setScroll(stageAt());
}
addEventListener("scroll", onScroll, { passive: true });
onScroll();
const mask = $(".mask");
if (!still) addEventListener("pointermove", (e) => {
  const r = mask.getBoundingClientRect(); if (r.top > innerHeight || r.bottom < 0) return;
  mask.style.setProperty("--ex", clamp((e.clientX - r.left - r.width * 0.68) / 420, -1, 1)); mask.style.setProperty("--ey", clamp((e.clientY - r.top - r.height * 0.52) / 320, -1, 1));
}, { passive: true });

// ------------------------------------------------------------------ the 3D story
async function live() {
  const load = async (src) => { const im = new Image(); im.src = src; await im.decode(); return im; }, pic = (n) => load(`assets/pic/${n}.webp`);
  const roomIds = $$("[data-pick=room] button").map((b) => b.dataset.id), effectIds = $$("[data-pick=effect] button").map((b) => b.dataset.id);
  const [{ createScene }, eyePics, you, rooms, effects, phonePic, macPic] = await Promise.all([
    import("./scene.js"), Promise.all(eyes.map((b) => pic(b.dataset.pic))), pic("you"), Promise.all(roomIds.map(pic)), Promise.all(effectIds.map(pic)), load("assets/shots/phone-camera.webp"), load("assets/shots/backdrops.webp"),
  ]);
  const face = { desk: [0.5, 1.12], phone: [0.42, 1], shelf: [0.56, 1.12], window: [0.36, 1.15] };   // which part of each picture its lens shows
  const canvas = $("#scene"), words = $(".hero-words"), foot = $(".hero-foot"), deep = $(".deep"), steps = $$(".step"), pins = $$(".pin");
  const made = await createScene({
    canvas, ears, eyes: eyes.map((b, i) => ({ pic: eyePics[i], fx: face[b.dataset.pic][0], zoom: face[b.dataset.pic][1] })),
    pics: { you, rooms: roomIds.map((id, i) => [id, rooms[i]]), effects: effectIds.map((id, i) => [id, effects[i]]), phone: phonePic, mac: macPic },
  });

  const box = (el, s) => { const r = el.getBoundingClientRect(); return { x: r.left - s.left + r.width / 2, y: r.top - s.top + r.height / 2, size: r.width, top: r.top - s.top, bottom: r.bottom - s.top }; };
  const measure = () => {
    const keep = [words, bay].map((el) => el.style.transform); words.style.transform = bay.style.transform = "none";
    const s = stage.getBoundingClientRect(), w = stage.clientWidth, h = stage.clientHeight, t = tall.matches, slot = box($(".slot"), s), title = $("h1").getBoundingClientRect(), textTop = Math.min(...steps.map((el) => el.offsetTop || h));
    made.resize(w, h, {
      hero: t ? { x: w * 0.5, top: title.bottom - s.top + 6, bottom: foot.getBoundingClientRect().top - s.top - 6, width: w * 0.8, left: -0.06 * w, right: 1.06 * w, from: title.bottom - s.top - 8 }
        : { x: w * 0.735, top: h * 0.12, bottom: h * 0.92, width: w * 0.4, left: w * 0.555, right: w * 0.93 },
      bay: { x: slot.x, y: slot.y, size: Math.min(slot.size, slot.bottom - slot.top) * (t ? 1 : 0.98) },
      steps: t ? textTop * 0.5 + 18 : h * 0.5,
    }, t);
    made.setSlots(eyes.map((b) => box($(".face", b), s)), ears.map((b) => box($(".face", b), s)));
    [words, bay].forEach((el, i) => { el.style.transform = keep[i]; });
  };

  const set = (el, o, t) => { el.style.opacity = o.toFixed(3); el.style.transform = t; el.style.visibility = o < 0.005 ? "hidden" : ""; el.classList.toggle("here", o > 0.6); };
  const windows = [[2.95, 3.2, 3.78, 3.98], [4.28, 4.5, 4.98, 5.16], [5.42, 5.65, 6.1, 6.28], [6.62, 6.86, 99, 100]];
  made.onFrame = (u, on) => {
    set(words, 1 - ramp(0.06, 0.55, u), `translateY(${(-u * 26).toFixed(2)}vh)`);
    set(bay, ramp(1.12, 1.5, u) * (1 - ramp(2.12, 2.42, u)), `translateY(${((1 - ramp(1.05, 1.5, u)) * 40 - ramp(2.1, 2.5, u) * 70).toFixed(1)}px)`);
    deep.style.opacity = ramp(2.25, 3, u).toFixed(3);
    steps.forEach((el, k) => { const [a, b, c, d] = windows[k], i = ramp(a, b, u), o = ramp(c, d, u); set(el, i * (1 - o), `translateY(calc(${tall.matches ? "0%" : "-50%"} + ${((1 - i) * 60 - o * 60).toFixed(1)}px))`); });
    for (const p of pins) {
      const v = on[p.dataset.on]; p.classList.toggle("show", v > 0.6);
      if (v > 0.01) { const q = made.project(p.dataset.at), off = p.classList.contains("below") ? 14 : (tall.matches || low.matches) && p.classList.contains("high") ? -92 : -54; p.style.transform = `translate(${Math.round(q.x)}px, ${Math.round(q.y + off)}px) translateX(-50%)`; }
    }
  };

  scene = made; measure(); made.setScroll(stageAt(), true); onScroll();
  new ResizeObserver(() => { measure(); onScroll(); }).observe(stage);
  addEventListener("pointermove", (e) => { const s = stage.getBoundingClientRect(); made.pointer(e.clientX - s.left, e.clientY - s.top, e.pointerType !== "touch" && e.clientY < s.bottom, e.pointerType !== "touch"); if (stageAt() < 0.4) stage.style.cursor = !e.target.closest("a, button") && made.touch(e.clientX - s.left, e.clientY - s.top) ? "pointer" : ""; }, { passive: true });
  stage.addEventListener("click", (e) => { if (e.target.closest("a, button")) return; const s = stage.getBoundingClientRect(), hit = made.touch(e.clientX - s.left, e.clientY - s.top); if (hit === "patch") made.wink(); else if (hit) made.snap(); });

  let near = true;
  const run = () => (near && !document.hidden ? made.start() : made.stop());
  new IntersectionObserver(([e]) => { near = e.isIntersecting; run(); }).observe(stage);
  document.addEventListener("visibilitychange", run);
  run(); requestAnimationFrame(() => root.classList.add("ready"));
}

const wanted = location.hash.slice(1);
if (!still) await live().catch((err) => { console.warn("3D is off:", err); scene = null; root.classList.remove("live", "ready"); });
if (wanted) goTo(wanted, false);
