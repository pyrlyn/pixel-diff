//! Self-contained interactive HTML diff viewer. Images are embedded as base64
//! data URIs and all CSS/JS is inline, so the page makes no network requests.
const std = @import("std");
const Allocator = std.mem.Allocator;
const cmp = @import("compare.zig");
const png = @import("png.zig");
const render = @import("render.zig");
const report = @import("report.zig");
const Image = @import("image.zig").Image;
const Writer = std.Io.Writer;

const head =
    \\<!DOCTYPE html>
    \\<html lang="en">
    \\<head>
    \\<meta charset="utf-8">
    \\<meta name="viewport" content="width=device-width, initial-scale=1">
    \\<meta name="generator" content="pixel-diff">
    \\<title>pixel-diff</title>
    \\<style>
    \\:root{--bg:#1c1c1e;--panel:#2c2c2e;--line:#3a3a3c;--text:#f2f2f7;--muted:#aeaeb2;--accent:#ff2d55;--pass:#30d158;--fail:#ff453a}
    \\*{box-sizing:border-box}
    \\html,body{margin:0;height:100%;background:var(--bg);color:var(--text);font:13px/1.4 -apple-system,BlinkMacSystemFont,"Helvetica Neue",sans-serif}
    \\body{display:flex;flex-direction:column}
    \\header{display:flex;flex-wrap:wrap;align-items:center;gap:8px 16px;padding:8px 12px;border-bottom:1px solid var(--line)}
    \\header h1{font-size:14px;margin:0;font-weight:600}
    \\.badge{padding:2px 8px;border-radius:4px;font-weight:700;color:#000}
    \\.badge.pass{background:var(--pass)}.badge.fail{background:var(--fail)}
    \\.metrics{color:var(--muted);font-variant-numeric:tabular-nums}
    \\.group{display:flex;align-items:center;gap:4px}
    \\button{background:var(--panel);color:var(--text);border:1px solid var(--line);border-radius:4px;padding:3px 8px;font:inherit;cursor:pointer}
    \\button.on{background:var(--accent);border-color:var(--accent);color:#fff}
    \\label{color:var(--muted);display:flex;align-items:center;gap:3px;cursor:pointer}
    \\main{flex:1;display:flex;min-height:0}
    \\#stage{flex:1;display:flex;gap:4px;padding:4px;min-width:0}
    \\.view{flex:1;position:relative;background:var(--panel);border:1px solid var(--line);border-radius:4px;overflow:hidden;min-width:0}
    \\.view canvas{position:absolute;inset:0;width:100%;height:100%;cursor:grab;image-rendering:pixelated}
    \\.view canvas.drag{cursor:grabbing}
    \\.view .tag{position:absolute;top:4px;left:6px;color:var(--muted);font-size:11px;pointer-events:none;text-transform:uppercase;letter-spacing:.05em}
    \\aside{width:320px;border-left:1px solid var(--line);display:flex;flex-direction:column;min-height:0}
    \\aside h2{font-size:12px;margin:8px 10px 4px;color:var(--muted);text-transform:uppercase;letter-spacing:.05em}
    \\#regions{flex:1;overflow:auto;margin:0;padding:0;list-style:none}
    \\#regions li{padding:6px 10px;border-bottom:1px solid var(--line);cursor:pointer}
    \\#regions li.sel{background:#3a1a22}
    \\#regions li b{color:var(--accent)}
    \\#regions li .k{color:var(--text);font-weight:600}
    \\#regions li .d{color:var(--muted)}
    \\#info{padding:8px 10px;border-top:1px solid var(--line);font:12px/1.5 ui-monospace,Menlo,monospace;white-space:pre;min-height:64px}
    \\.hint{padding:4px 10px 8px;color:var(--muted);font-size:11px}
    \\.hidden{display:none!important}
    \\</style>
    \\</head>
    \\<body>
    \\<header>
    \\<span id="badge" class="badge"></span><h1 id="title"></h1><span id="metrics" class="metrics"></span>
    \\<div class="group" id="modes"><button data-mode="side">Side by side</button><button data-mode="slider">Slider</button><button data-mode="onion">Onion skin</button><button data-mode="diff">Diff</button></div>
    \\<div class="group"><label><input type="checkbox" id="l-overlay">Overlay</label><label><input type="checkbox" id="l-contours" checked>Regions</label><label><input type="checkbox" id="l-grid" checked>Pixel grid</label></div>
    \\<div class="group" id="g-slider"><label>Split <input type="range" id="slider" min="0" max="1000" value="500"></label></div>
    \\<div class="group" id="g-onion"><label>Opacity <input type="range" id="onion" min="0" max="1000" value="500"></label></div>
    \\<div class="group"><button id="z-out" title="Zoom out (-)">&minus;</button><span id="zoom" class="metrics">100%</span><button id="z-in" title="Zoom in (+)">+</button><button id="z-fit" title="Fit (f)">Fit</button><button id="z-1" title="Actual pixels (1)">1:1</button></div>
    \\</header>
    \\<main>
    \\<div id="stage"></div>
    \\<aside><h2>Regions</h2><ul id="regions"></ul><div id="info">Move the cursor over an image.</div><div class="hint">Wheel or pinch: zoom to cursor &middot; drag: pan &middot; n / p: next / previous region &middot; f: fit &middot; 1: 1:1</div></aside>
    \\</main>
    \\<script>
    \\
;

const script =
    \\
    \\(function () {
    \\  "use strict";
    \\  const MIN_ZOOM = 0.1, MAX_ZOOM = 32, GRID_ZOOM = 8, WHEEL_SPEED = 0.0015, STEP = 1.25, FIT_FILL = 0.95, REGION_FILL = 0.6;
    \\  const CHANNELS = 4, HEX_RADIX = 16, HEX_DIGITS = 2, SLIDER_LINE = 2;
    \\  const CONTOUR_PAD = 3, CONTOUR_WIDTH = 2, CONTOUR_OUTLINE_WIDTH = 4, LABEL_HEIGHT = 15, LABEL_PAD_X = 3, LABEL_PAD_Y = 2;
    \\  const SLIDER_MAX = 1000, CONTOUR = "#ff2d55", OUTLINE = "#ffffff", GRID = "rgba(160,160,160,0.35)", SELECTED = "#ffcc00";
    \\  const W = DATA.canvas.width, H = DATA.canvas.height;
    \\  const state = { mode: "side", scale: 1, tx: 0, ty: 0, selected: -1, overlay: false, contours: true, grid: true, slider: 0.5, onion: 0.5 };
    \\  const load = (src) => new Promise((ok) => { const i = new Image(); i.onload = () => ok(i); i.src = src; });
    \\  const pixels = (image) => { const c = document.createElement("canvas"); c.width = image.width; c.height = image.height; const x = c.getContext("2d"); x.drawImage(image, 0, 0); return x.getImageData(0, 0, c.width, c.height); };
    \\  const $ = (id) => document.getElementById(id);
    \\  let views = [], imgs = {}, data = {};
    \\
    \\  function header() {
    \\    $("title").textContent = DATA.title || "pixel-diff";
    \\    document.title = (DATA.passed ? "PASS " : "FAIL ") + (DATA.title || "pixel-diff");
    \\    const b = $("badge"); b.textContent = DATA.passed ? "PASS" : "FAIL"; b.className = "badge " + (DATA.passed ? "pass" : "fail");
    \\    $("metrics").textContent = DATA.diffPixels + " px differ (" + (DATA.diffRatio * 100).toFixed(4) + "%) \u00b7 threshold " + DATA.options.threshold + " \u00b7 " + DATA.regions.length + " region(s) \u00b7 " + DATA.expected.width + "\u00d7" + DATA.expected.height + " vs " + DATA.actual.width + "\u00d7" + DATA.actual.height;
    \\    const list = $("regions");
    \\    DATA.regions.forEach((r, i) => {
    \\      const li = document.createElement("li");
    \\      li.innerHTML = "<b>#" + r.id + "</b> <span class=k></span><div class=d></div>";
    \\      li.querySelector(".k").textContent = r.kind + " \u00b7 " + r.bbox.width + "\u00d7" + r.bbox.height + " at " + r.bbox.x + "," + r.bbox.y;
    \\      li.querySelector(".d").textContent = r.description;
    \\      li.onclick = () => select(i);
    \\      list.appendChild(li);
    \\    });
    \\    if (DATA.omittedRegions > 0) { const li = document.createElement("li"); li.textContent = "+" + DATA.omittedRegions + " more region(s) omitted"; list.appendChild(li); }
    \\  }
    \\
    \\  function layout() {
    \\    const stage = $("stage"); stage.innerHTML = ""; views = [];
    \\    const names = state.mode === "side" ? ["expected", "actual"] : [state.mode];
    \\    for (const name of names) {
    \\      const box = document.createElement("div"); box.className = "view";
    \\      const canvas = document.createElement("canvas");
    \\      const tag = document.createElement("div"); tag.className = "tag";
    \\      tag.textContent = { expected: "Expected", actual: "Actual", slider: "Expected | Actual", onion: "Expected + Actual", diff: "Diff" }[name];
    \\      box.appendChild(canvas); box.appendChild(tag); stage.appendChild(box);
    \\      const view = { name, canvas, ctx: canvas.getContext("2d") };
    \\      bind(view); views.push(view);
    \\    }
    \\    document.querySelectorAll("#modes button").forEach((b) => b.classList.toggle("on", b.dataset.mode === state.mode));
    \\    $("g-slider").classList.toggle("hidden", state.mode !== "slider");
    \\    $("g-onion").classList.toggle("hidden", state.mode !== "onion");
    \\    resize();
    \\  }
    \\
    \\  function resize() {
    \\    const dpr = window.devicePixelRatio || 1;
    \\    for (const v of views) { v.canvas.width = Math.round(v.canvas.clientWidth * dpr); v.canvas.height = Math.round(v.canvas.clientHeight * dpr); }
    \\    draw();
    \\  }
    \\
    \\  function setScale(next, cx, cy) {
    \\    next = Math.min(MAX_ZOOM, Math.max(MIN_ZOOM, next));
    \\    state.tx = cx - (cx - state.tx) * (next / state.scale);
    \\    state.ty = cy - (cy - state.ty) * (next / state.scale);
    \\    state.scale = next; draw();
    \\  }
    \\
    \\  function viewSize() { const v = views[0]; return { w: v.canvas.clientWidth, h: v.canvas.clientHeight }; }
    \\
    \\  function fit() {
    \\    const s = viewSize();
    \\    state.scale = Math.min(MAX_ZOOM, Math.max(MIN_ZOOM, Math.min(s.w / W, s.h / H) * FIT_FILL));
    \\    state.tx = (s.w - W * state.scale) / 2; state.ty = (s.h - H * state.scale) / 2; draw();
    \\  }
    \\
    \\  function actualSize() { const s = viewSize(); setScale(1, s.w / 2, s.h / 2); }
    \\
    \\  function select(i) {
    \\    if (!DATA.regions.length) return;
    \\    state.selected = (i + DATA.regions.length) % DATA.regions.length;
    \\    const r = DATA.regions[state.selected].bbox, s = viewSize();
    \\    state.scale = Math.min(MAX_ZOOM, Math.max(MIN_ZOOM, Math.min(s.w / r.width, s.h / r.height) * REGION_FILL));
    \\    state.tx = s.w / 2 - (r.x + r.width / 2) * state.scale; state.ty = s.h / 2 - (r.y + r.height / 2) * state.scale;
    \\    document.querySelectorAll("#regions li").forEach((li, k) => li.classList.toggle("sel", k === state.selected));
    \\    const li = $("regions").children[state.selected]; if (li) li.scrollIntoView({ block: "nearest" });
    \\    draw();
    \\  }
    \\
    \\  function bind(v) {
    \\    let drag = null;
    \\    v.canvas.addEventListener("wheel", (e) => { e.preventDefault(); const r = v.canvas.getBoundingClientRect(); setScale(state.scale * Math.exp(-e.deltaY * WHEEL_SPEED), e.clientX - r.left, e.clientY - r.top); }, { passive: false });
    \\    let gestureStart = 1;
    \\    v.canvas.addEventListener("gesturestart", (e) => { e.preventDefault(); gestureStart = state.scale; });
    \\    v.canvas.addEventListener("gesturechange", (e) => { e.preventDefault(); const r = v.canvas.getBoundingClientRect(); setScale(gestureStart * e.scale, e.clientX - r.left, e.clientY - r.top); });
    \\    v.canvas.addEventListener("pointerdown", (e) => { drag = { x: e.clientX, y: e.clientY, tx: state.tx, ty: state.ty }; v.canvas.setPointerCapture(e.pointerId); v.canvas.classList.add("drag"); });
    \\    v.canvas.addEventListener("pointerup", () => { drag = null; v.canvas.classList.remove("drag"); });
    \\    v.canvas.addEventListener("pointermove", (e) => {
    \\      if (drag) { state.tx = drag.tx + e.clientX - drag.x; state.ty = drag.ty + e.clientY - drag.y; draw(); }
    \\      const r = v.canvas.getBoundingClientRect();
    \\      info(Math.floor((e.clientX - r.left - state.tx) / state.scale), Math.floor((e.clientY - r.top - state.ty) / state.scale));
    \\    });
    \\  }
    \\
    \\  function rgba(d, x, y) {
    \\    if (x < 0 || y < 0 || x >= d.width || y >= d.height) return "outside";
    \\    const i = (y * d.width + x) * CHANNELS, p = d.data;
    \\    const hex = "#" + [p[i], p[i + 1], p[i + 2]].map((n) => n.toString(HEX_RADIX).padStart(HEX_DIGITS, "0")).join("").toUpperCase();
    \\    return hex + " rgba(" + p[i] + "," + p[i + 1] + "," + p[i + 2] + "," + p[i + 3] + ")";
    \\  }
    \\
    \\  function info(x, y) {
    \\    const hit = DATA.regions.find((r) => x >= r.bbox.x && y >= r.bbox.y && x < r.bbox.x + r.bbox.width && y < r.bbox.y + r.bbox.height);
    \\    $("info").textContent = "x " + x + "  y " + y + "\nexpected " + rgba(data.expected, x, y) + "\nactual   " + rgba(data.actual, x, y) + (hit ? "\nregion   #" + hit.id + " " + hit.kind : "");
    \\  }
    \\
    \\  function draw() {
    \\    const dpr = window.devicePixelRatio || 1;
    \\    $("zoom").textContent = Math.round(state.scale * 100) + "%";
    \\    for (const v of views) {
    \\      const c = v.ctx, cw = v.canvas.clientWidth, ch = v.canvas.clientHeight;
    \\      c.setTransform(1, 0, 0, 1, 0, 0); c.clearRect(0, 0, v.canvas.width, v.canvas.height);
    \\      c.setTransform(dpr * state.scale, 0, 0, dpr * state.scale, dpr * state.tx, dpr * state.ty);
    \\      c.imageSmoothingEnabled = false;
    \\      if (v.name === "expected") c.drawImage(imgs.expected, 0, 0);
    \\      else if (v.name === "actual") c.drawImage(imgs.actual, 0, 0);
    \\      else if (v.name === "diff") c.drawImage(imgs.diff, 0, 0);
    \\      else if (v.name === "onion") { c.drawImage(imgs.expected, 0, 0); c.globalAlpha = state.onion; c.drawImage(imgs.actual, 0, 0); c.globalAlpha = 1; }
    \\      else if (v.name === "slider") {
    \\        c.drawImage(imgs.expected, 0, 0);
    \\        const split = W * state.slider;
    \\        c.save(); c.beginPath(); c.rect(split, 0, W - split, H); c.clip(); c.drawImage(imgs.actual, 0, 0); c.restore();
    \\      }
    \\      if (state.overlay && v.name !== "diff") c.drawImage(imgs.overlay, 0, 0);
    \\      c.setTransform(dpr, 0, 0, dpr, 0, 0);
    \\      if (state.grid && state.scale >= GRID_ZOOM) grid(c, cw, ch);
    \\      if (v.name === "slider") { const sx = state.tx + W * state.slider * state.scale; c.fillStyle = OUTLINE; c.fillRect(sx - SLIDER_LINE / 2, 0, SLIDER_LINE, ch); }
    \\      if (state.contours) contours(c);
    \\    }
    \\  }
    \\
    \\  function grid(c, cw, ch) {
    \\    const s = state.scale, x0 = Math.max(0, Math.floor(-state.tx / s)), y0 = Math.max(0, Math.floor(-state.ty / s));
    \\    const x1 = Math.min(W, Math.ceil((cw - state.tx) / s)), y1 = Math.min(H, Math.ceil((ch - state.ty) / s));
    \\    c.beginPath(); c.strokeStyle = GRID; c.lineWidth = 1;
    \\    for (let x = x0; x <= x1; x++) { const px = Math.round(state.tx + x * s) + 0.5; c.moveTo(px, state.ty + y0 * s); c.lineTo(px, state.ty + y1 * s); }
    \\    for (let y = y0; y <= y1; y++) { const py = Math.round(state.ty + y * s) + 0.5; c.moveTo(state.tx + x0 * s, py); c.lineTo(state.tx + x1 * s, py); }
    \\    c.stroke();
    \\  }
    \\
    \\  function contours(c) {
    \\    c.font = "bold 11px -apple-system, sans-serif"; c.textBaseline = "top";
    \\    DATA.regions.forEach((r, i) => {
    \\      const x = state.tx + r.bbox.x * state.scale - CONTOUR_PAD, y = state.ty + r.bbox.y * state.scale - CONTOUR_PAD;
    \\      const w = r.bbox.width * state.scale + 2 * CONTOUR_PAD, h = r.bbox.height * state.scale + 2 * CONTOUR_PAD;
    \\      const color = i === state.selected ? SELECTED : CONTOUR;
    \\      c.lineWidth = CONTOUR_OUTLINE_WIDTH; c.strokeStyle = OUTLINE; c.strokeRect(x, y, w, h);
    \\      c.lineWidth = CONTOUR_WIDTH; c.strokeStyle = color; c.strokeRect(x, y, w, h);
    \\      const label = String(r.id), lw = c.measureText(label).width + 2 * LABEL_PAD_X;
    \\      c.fillStyle = color; c.fillRect(x, y - LABEL_HEIGHT, lw, LABEL_HEIGHT); c.fillStyle = "#000"; c.fillText(label, x + LABEL_PAD_X, y - LABEL_HEIGHT + LABEL_PAD_Y);
    \\    });
    \\  }
    \\
    \\  function controls() {
    \\    document.querySelectorAll("#modes button").forEach((b) => b.onclick = () => { state.mode = b.dataset.mode; layout(); });
    \\    $("l-overlay").onchange = (e) => { state.overlay = e.target.checked; draw(); };
    \\    $("l-contours").onchange = (e) => { state.contours = e.target.checked; draw(); };
    \\    $("l-grid").onchange = (e) => { state.grid = e.target.checked; draw(); };
    \\    $("slider").oninput = (e) => { state.slider = e.target.value / SLIDER_MAX; draw(); };
    \\    $("onion").oninput = (e) => { state.onion = e.target.value / SLIDER_MAX; draw(); };
    \\    const center = () => { const s = viewSize(); return [s.w / 2, s.h / 2]; };
    \\    $("z-in").onclick = () => setScale(state.scale * STEP, ...center());
    \\    $("z-out").onclick = () => setScale(state.scale / STEP, ...center());
    \\    $("z-fit").onclick = fit; $("z-1").onclick = actualSize;
    \\    window.addEventListener("resize", resize);
    \\    window.addEventListener("keydown", (e) => {
    \\      if (e.target.tagName === "INPUT" && e.target.type !== "checkbox") return;
    \\      if (e.key === "n") select(state.selected + 1);
    \\      else if (e.key === "p") select(state.selected - 1);
    \\      else if (e.key === "f") fit();
    \\      else if (e.key === "1") actualSize();
    \\      else if (e.key === "+" || e.key === "=") setScale(state.scale * STEP, ...center());
    \\      else if (e.key === "-") setScale(state.scale / STEP, ...center());
    \\    });
    \\  }
    \\
    \\  Promise.all([load(IMAGES.expected), load(IMAGES.actual), load(IMAGES.diff), load(IMAGES.overlay)]).then(([e, a, d, o]) => {
    \\    imgs = { expected: e, actual: a, diff: d, overlay: o };
    \\    data = { expected: pixels(e), actual: pixels(a) };
    \\    header(); controls(); layout(); fit();
    \\  });
    \\})();
    \\</script>
    \\</body>
    \\</html>
    \\
;

fn writeDataUri(w: *Writer, gpa: Allocator, image: Image) !void {
    const bytes = try png.encode(gpa, image, .fast);
    defer gpa.free(bytes);
    const encoder = std.base64.standard.Encoder;
    const encoded = try gpa.alloc(u8, encoder.calcSize(bytes.len));
    defer gpa.free(encoded);
    try w.writeAll("\"data:image/png;base64,");
    try w.writeAll(encoder.encode(encoded, bytes));
    try w.writeByte('"');
}

/// Renders the HTML viewer for `r`. The caller owns the returned bytes.
pub fn renderHtml(gpa: Allocator, r: cmp.Result, title: []const u8, style: render.Style) ![]u8 {
    var out: Writer.Allocating = .init(gpa);
    defer out.deinit();
    const w = &out.writer;
    try w.writeAll(head);
    try w.writeAll("const DATA = ");
    try report.writeResult(w, r, title);
    try w.writeAll(";\nconst IMAGES = {\"actual\":");
    try writeDataUri(w, gpa, r.actual);
    var panel = try render.diffPanel(gpa, r, style);
    defer panel.deinit(gpa);
    try w.writeAll(",\"diff\":");
    try writeDataUri(w, gpa, panel);
    try w.writeAll(",\"expected\":");
    try writeDataUri(w, gpa, r.expected);
    var overlay = try render.overlay(gpa, r, style);
    defer overlay.deinit(gpa);
    try w.writeAll(",\"overlay\":");
    try writeDataUri(w, gpa, overlay);
    try w.writeAll("};");
    try w.writeAll(script);
    return out.toOwnedSlice();
}
