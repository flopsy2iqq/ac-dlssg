// The site of ac-dlssg. Copied to docs/ by build.py; change it here.
(function () {
  "use strict";
  const race = document.getElementById("race");
  if (!race) return;
  const calm = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const real = +race.dataset.real, track = race.querySelector(".with");

  // ---- The line: left of it with generated frames, right of it only the real ones
  const handle = race.querySelector(".handle");
  const steps = { ArrowLeft: -2, ArrowDown: -2, ArrowRight: 2, ArrowUp: 2, PageDown: -10, PageUp: 10, Home: -100, End: 100 };
  let x = 66, pressed = false;
  function place(value) {
    x = Math.min(100, Math.max(0, value));
    race.style.setProperty("--x", x + "%");
    handle.setAttribute("aria-valuenow", Math.round(x));
  }
  function follow(event) {
    const box = track.getBoundingClientRect();
    // The line leans, so the place of the hand depends on its height too.
    const lean = (0.5 - (event.clientY - box.top) / box.height) * 0.364 * box.height;
    place((event.clientX - box.left - lean) / box.width * 100);
  }
  const elsewhere = (event) => event.target.closest("a, button") || event.clientY > track.getBoundingClientRect().bottom;
  race.addEventListener("pointerdown", (event) => {
    if (event.button || elsewhere(event)) return;
    pressed = true;
    if (event.pointerType === "mouse" || event.target.closest(".handle")) { race.setPointerCapture(event.pointerId); follow(event); }
  });
  race.addEventListener("pointermove", (event) => { if (pressed) follow(event); });
  for (const end of ["pointerup", "pointercancel"]) race.addEventListener(end, () => { pressed = false; });
  race.addEventListener("click", (event) => { if (!elsewhere(event)) follow(event); });
  if (innerWidth < 736) place(50);
  handle.addEventListener("keydown", (event) => {
    if (event.key in steps) { event.preventDefault(); place(x + steps[event.key]); }
  });

  // ---- The track, drawn as it is at one moment
  const SPEED = 38, FAR = 260, bend = (s) => 0.0011 * Math.sin(s / 170) + 0.0006 * Math.sin(s / 61);
  function draw(canvas, t) {
    const g = canvas.getContext("2d"), w = canvas.width, h = canvas.height, s = t * SPEED;
    const sky = h * 0.44, f = Math.max(h, w * 0.6) * 0.8, turn = bend(s + 60);
    const X = (side, z) => w * 0.5 + f * (side / z) + f * turn * z * 0.5, Y = (up, z) => sky + f * ((1.25 - up) / z);
    const quad = (colour, a, b, z1, z2, up) => {
      g.fillStyle = colour; g.beginPath();
      g.moveTo(X(a, z1), Y(up || 0, z1)); g.lineTo(X(b, z1), Y(up || 0, z1)); g.lineTo(X(b, z2), Y(up || 0, z2)); g.lineTo(X(a, z2), Y(up || 0, z2)); g.fill();
    };
    const glow = g.createLinearGradient(0, 0, 0, sky);
    glow.addColorStop(0, "#0b0a0c"); glow.addColorStop(0.62, "#23100f"); glow.addColorStop(1, "#7a1a0c");
    g.fillStyle = glow; g.fillRect(0, 0, w, sky + 1);
    // Hills far away move only with the bend
    g.fillStyle = "#130b0c"; g.beginPath(); g.moveTo(0, sky + 2);
    for (let i = 0; i <= 48; i++) { const p = i / 48 * 9 - turn * 900; g.lineTo(w * i / 48, sky - h * (0.055 + 0.03 * Math.sin(p) + 0.018 * Math.sin(p * 2.3 + 1))); }
    g.lineTo(w, sky + 2); g.fill();
    g.fillStyle = "#0e0d0e"; g.fillRect(0, sky, w, h - sky);
    // Slices of the road from far to near
    const LENGTH = 3, first = Math.floor((s + FAR) / LENGTH);
    for (let i = first; i * LENGTH + LENGTH > s + 1.2; i--) {
      const z1 = Math.max(1.2, i * LENGTH - s), z2 = i * LENGTH + LENGTH - s, odd = i & 1;
      quad(odd ? "#141314" : "#0f0e0f", -60, 60, z1, z2);
      quad(i % 4 < 2 ? "#232123" : "#282628", -5.4, 5.4, z1, z2);
      quad(odd ? "#d81207" : "#e9e4e1", -6.5, -5.4, z1, z2); quad(odd ? "#d81207" : "#e9e4e1", 5.4, 6.5, z1, z2);
      quad("#bdb8b5", -5.2, -5.02, z1, z2); quad("#bdb8b5", 5.02, 5.2, z1, z2);
      if (i % 4 === 0) quad("#8f8a88", -0.09, 0.09, z1, z2);
    }
    // Rails, posts with lamps, and a gantry now and then
    for (const side of [-9.5, 9.5]) for (let z = FAR; z > 1.6; z *= 0.86) {
      const near = Math.max(1.6, z * 0.86); g.fillStyle = "#3a3537"; g.beginPath();
      g.moveTo(X(side, z), Y(0.95, z)); g.lineTo(X(side, near), Y(0.95, near)); g.lineTo(X(side, near), Y(0.6, near)); g.lineTo(X(side, z), Y(0.6, z)); g.fill();
    }
    const GAP = 14;
    for (let i = Math.floor((s + FAR) / GAP); i * GAP - s > 1.4; i--) {
      const z = i * GAP - s, wide = f / z;
      for (const side of [-10, 10]) {
        g.fillStyle = "#2a2628"; g.fillRect(X(side, z) - wide * 0.07, Y(4.6, z), wide * 0.14, wide * 4.6);
        g.fillStyle = "#ffcf8a"; g.fillRect(X(side, z) - wide * 0.32, Y(4.75, z), wide * 0.64, Math.max(1, wide * 0.16));
      }
      if (i % 9 === 0) {
        g.fillStyle = "#1d1a1c"; g.fillRect(X(-10, z), Y(7.2, z), wide * 20, wide * 1.5);
        for (let k = -4; k <= 4; k++) { g.fillStyle = k & 1 ? "#e10600" : "#e9e4e1"; g.fillRect(X(k * 2.1 - 0.85, z), Y(6.95, z), wide * 1.7, wide * 1); }
      }
    }
  }

  // ---- Two canvases with a pace each
  let times = 2, screen = 0, time = 0, before = 0, moving = !calm, seen = true;
  const gaps = [];
  const layers = [
    { canvas: race.querySelector(".with"), pace: () => real * times, last: -1 },
    { canvas: race.querySelector(".without"), pace: () => real, last: -1 },
  ];
  function size() {
    const sharp = Math.min(devicePixelRatio || 1, 1.5);
    for (const layer of layers) {
      const w = Math.round(track.clientWidth * sharp), h = Math.round(track.clientHeight * sharp);
      if (layer.canvas.width !== w || layer.canvas.height !== h) { layer.canvas.width = w; layer.canvas.height = h; }
      layer.last = -1;
    }
  }
  function paint() {
    for (const layer of layers) {
      // Faster than the screen: a new picture whenever the screen asks for one.
      const pace = layer.pace(), free = screen && pace > screen * 0.95;
      const step = free ? time * 1000 : Math.floor(time * pace);
      if (step === layer.last) continue;
      layer.last = step;
      draw(layer.canvas, free ? time : step / pace);
    }
  }
  function tick(now) {
    if (!moving || !seen) { before = 0; return; }
    const gap = before ? now - before : 0;
    before = now;
    if (gap > 0 && gap < 100) time += gap / 1000;
    if (!screen && gap > 0 && gap < 60) {  // a hidden page gets a frame a second: not the screen's pace
      gaps.push(gap);
      if (gaps.length === 45) { gaps.sort((a, b) => a - b); screen = 1000 / gaps[22]; tell(); }
    }
    paint();
    requestAnimationFrame(tick);
  }
  const start = () => { if (moving && seen && !before) requestAnimationFrame(tick); };

  // ---- Words that depend on the screen and on the mode
  const note = document.getElementById("screen");
  function tell() {
    race.querySelector("[data-made]").textContent = times + "X";
    race.querySelector("[data-made-fps]").textContent = real * times + " fps";
    if (!screen) return;
    const common = [30, 48, 50, 60, 75, 90, 100, 120, 144, 160, 165, 180, 200, 240, 280, 300, 360, 480, 500];
    const n = common.reduce((a, b) => (Math.abs(b - screen) < Math.abs(a - screen) ? b : a));
    note.textContent = note.dataset.text.replace("{n}", n) + (real * times > n ? " " + note.dataset.limit.replace("{m}", times + "X") : "");
  }
  const gears = [...race.querySelectorAll("[data-times]")], hold = race.querySelector(".hold");
  for (const gear of gears) gear.addEventListener("click", () => {
    times = +gear.dataset.times;
    for (const other of gears) other.setAttribute("aria-pressed", other === gear);
    tell();
  });
  const label = () => { hold.textContent = moving ? hold.dataset.stop : hold.dataset.go; };
  hold.addEventListener("click", () => { moving = !moving; label(); start(); });
  new IntersectionObserver(([entry]) => { seen = entry.isIntersecting; start(); }).observe(race);
  new ResizeObserver(() => { size(); paint(); }).observe(race);
  label(); size(); paint(); start();
})();
