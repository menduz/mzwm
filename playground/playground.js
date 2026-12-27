// The page of the playground. The WebAssembly of kwm (src/playground/,
// `zig build playground`) draws the screen with the Zig files of kwm and
// decides what the pointer does; this file gives it the page: the glyphs of
// the fonts, the texts of the themes, the values of the controls, the text
// of the scene and the pointer, and shows its pixels, its inspector and its
// errors. Nothing here knows the look of kwm.
"use strict";

// An error of the page or of the wasm shows in the inspector.
for (const kind of ["error", "unhandledrejection"]) {
  window.addEventListener(kind, (ev) => {
    const status = document.querySelector("#status");
    if (status) status.textContent = `error: ${ev.message ?? ev.reason?.message ?? ev.reason ?? ev}`;
  });
}

(() => {
  const assets = window.KWM_ASSETS ?? { fonts: {}, themes: {} };
  const $ = (sel) => document.querySelector(sel);

  if (!window.KWM_WASM) {
    $("#banner-wasm").hidden = false;
    return;
  }
  if (!window.KWM_ASSETS) $("#banner").hidden = false;

  // ---------------------------------------------------------------------
  // The fonts. kwm shows Terminus with fcft, without antialiasing: the
  // bitmaps of assets.js give the same pixels. A font that assets.js does
  // not have comes from the browser, with antialiasing (as fcft gives an
  // outline font).

  // A glyph: the advance, the left bearing, the ascent, the size, and the
  // alpha of each pixel (0 to 255).
  class BitmapFont {
    constructor(data) {
      this.ascent = data.ascent;
      this.descent = data.descent;
      this.data = data.glyphs;
      this.cache = new Map();
    }
    glyph(cp) {
      let g = this.cache.get(cp);
      if (g !== undefined) return g;
      const raw = this.data[cp];
      if (!raw) {
        this.cache.set(cp, null);
        return null;
      }
      const [adv, lb, asc, w, h, b64] = raw;
      const bytes = Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
      const alpha = new Uint8Array(w * h);
      for (let i = 0; i < w * h; i++) alpha[i] = (bytes[i >> 3] >> (7 - (i & 7))) & 1 ? 255 : 0;
      g = { adv, lb, asc, w, h, alpha };
      this.cache.set(cp, g);
      return g;
    }
  }

  class CssFont {
    constructor(family, size, bold) {
      this.css = `${bold ? "bold " : ""}${size}px ${family}`;
      this.canvas = document.createElement("canvas");
      this.ctx = this.canvas.getContext("2d", { willReadFrequently: true });
      this.ctx.font = this.css;
      const m = this.ctx.measureText("Mg");
      this.ascent = Math.ceil(m.fontBoundingBoxAscent ?? size * 0.8);
      this.descent = Math.ceil(m.fontBoundingBoxDescent ?? size * 0.2);
      this.cache = new Map();
    }
    glyph(cp) {
      let g = this.cache.get(cp);
      if (g) return g;
      const ch = String.fromCodePoint(cp);
      const adv = Math.round(this.ctx.measureText(ch).width);
      const w = Math.max(1, adv + 4), h = this.ascent + this.descent;
      this.canvas.width = w;
      this.canvas.height = h;
      this.ctx.font = this.css;
      this.ctx.fillStyle = "#fff";
      this.ctx.textBaseline = "alphabetic";
      this.ctx.fillText(ch, 2, this.ascent);
      const data = this.ctx.getImageData(0, 0, w, h).data;
      const alpha = new Uint8Array(w * h);
      for (let i = 0; i < w * h; i++) alpha[i] = data[i * 4 + 3];
      g = { adv, lb: -2, asc: this.ascent, w, h, alpha };
      this.cache.set(cp, g);
      return g;
    }
  }

  // The fonts by id, for the wasm.
  const fonts = [];
  const font_ids = new Map();
  // The font of `px` pixels: fontconfig gives the nearest size of a bitmap
  // font.
  function font_open(px, bold, family) {
    const key = `${family}|${px}|${bold}`;
    if (font_ids.has(key)) return font_ids.get(key);
    const sizes = [...new Set(Object.keys(assets.fonts).map((k) => parseInt(k)))];
    let f;
    if (family.toLowerCase() === "terminus" && sizes.length > 0) {
      const size = sizes.reduce((a, b) => (Math.abs(b - px) < Math.abs(a - px) ? b : a));
      f = new BitmapFont(assets.fonts[`${size}${bold ? "b" : "n"}`] ?? assets.fonts[`${size}n`]);
    } else {
      f = new CssFont(family.toLowerCase() === "terminus" ? "monospace" : family, px, bold);
    }
    fonts.push(f);
    font_ids.set(key, fonts.length - 1);
    return fonts.length - 1;
  }

  // ---------------------------------------------------------------------
  // The wasm.

  const text_decoder = new TextDecoder();
  const text_encoder = new TextEncoder();
  let memory = null;
  const str = (ptr, len) => text_decoder.decode(new Uint8Array(memory.buffer, ptr, len));

  const env = {
    js_log(ptr, len) {
      console.log(str(ptr, len));
    },
    js_font_open(px, bold, family_ptr, family_len) {
      return font_open(px, !!bold, str(family_ptr, family_len));
    },
    js_font_metrics(id) {
      const f = fonts[id];
      return ((f.ascent & 0xffff) << 16) | (f.descent & 0xffff);
    },
    js_glyph(id, cp, out, cap) {
      const g = fonts[id].glyph(cp);
      if (!g) return 0;
      const n = 20 + g.w * g.h;
      if (n > cap) return 0;
      const view = new DataView(memory.buffer);
      view.setInt32(out, g.adv, true);
      view.setInt32(out + 4, g.lb, true);
      view.setInt32(out + 8, g.asc, true);
      view.setInt32(out + 12, g.w, true);
      view.setInt32(out + 16, g.h, true);
      new Uint8Array(memory.buffer, out + 20, g.w * g.h).set(g.alpha);
      return n;
    },
  };

  // The module, compiled before the load event when the browser allows it
  // (Firefox: a headless screenshot then has the screen); else after.
  const bytes = Uint8Array.from(atob(window.KWM_WASM), (c) => c.charCodeAt(0));
  try {
    run(new WebAssembly.Instance(new WebAssembly.Module(bytes), { env }));
  } catch {
    WebAssembly.instantiate(bytes, { env }).then(({ instance }) => run(instance));
  }

  function run(instance) {
  const W = instance.exports;
  memory = W.memory;

  // A text into the memory of the wasm: `fn(...ptr, len pairs)`.
  function call(fn, ...texts) {
    const args = [];
    const allocated = [];
    for (const t of texts) {
      const b = text_encoder.encode(t);
      const ptr = W.alloc(b.length);
      if (b.length > 0) new Uint8Array(memory.buffer, ptr, b.length).set(b);
      allocated.push([ptr, b.length]);
      args.push(ptr, b.length);
    }
    try {
      return fn(...args);
    } finally {
      for (const [ptr, len] of allocated) W.free(ptr, len);
    }
  }
  // The text that the last call gave.
  const result = (len) => (len ? str(W.result_ptr(), len) : "");

  // ---------------------------------------------------------------------
  // The themes: the text of xfwm4/themerc of each theme (assets.js), with
  // the lines of the theme editor after it.

  const theme_texts = {};
  for (const [name, value] of Object.entries(assets.themes)) {
    theme_texts[name] = typeof value === "string" ? value : Object.entries(value).map(([k, v]) => `${k}=${v}`).join("\n");
  }

  W.init();
  for (const [name, text] of Object.entries(theme_texts)) call(W.theme_set, name, text);
  if (W.start() !== 0) {
    $("#status").textContent = "the wasm did not start";
    return;
  }
  const controls = JSON.parse(result(W.controls_json()));
  const theme_names = (controls.groups.flatMap((g) => g.fields).find((f) => f.type === "theme")?.options ?? []).map(([v]) => v);
  const presets = controls.presets.map((p) => p.name);

  // ---------------------------------------------------------------------
  // The state: the values of the controls, the theme overrides, the scene
  // and the reference image, kept in localStorage.

  const storage_key = "kwm-playground-wasm";
  const fields = controls.groups.flatMap((g) => g.fields);
  const defaults = () => {
    const s = { themeOverrides: {}, scene: null, reference: { opacity: 50, blend: "normal", x: 0, y: 0 } };
    for (const f of fields) s[f.key] = f.def;
    return s;
  };

  let state = defaults();
  try {
    const saved = JSON.parse(localStorage.getItem(storage_key) ?? "null");
    if (saved) state = { ...state, ...saved };
  } catch {
    // A bad saved state: the defaults.
  }
  // A saved value that is not an option any more (a theme that is gone, a
  // renamed option): the default.
  for (const f of fields) {
    if (f.type === "theme" && !theme_names.includes(state[f.key])) state[f.key] = f.def;
    if (f.type === "select" && !(f.options ?? []).some(([v]) => String(v) === String(state[f.key]))) state[f.key] = f.def;
  }

  // Values in the URL win over the saved values for this load:
  // index.html#zoom=4&scale=240. They are not saved.
  const url_values = {};
  const params = new URLSearchParams(location.hash.slice(1));
  for (const [k, v] of params) {
    const f = fields.find((field) => field.key === k);
    if (!f) continue;
    url_values[k] = f.type === "bool" ? v === "1" || v === "true" : typeof f.def === "number" ? Number(v) : v;
  }
  Object.assign(state, url_values);
  const url_preset = params.get("preset");
  if (url_preset && presets.includes(url_preset)) {
    state.scene = result(call(W.preset, url_preset));
    url_values.scene = state.scene;
  }
  if (state.scene === null) state.scene = result(call(W.preset, "default"));

  const save = () => {
    const saved = { ...state };
    for (const k of Object.keys(url_values)) delete saved[k];
    localStorage.setItem(storage_key, JSON.stringify(saved));
  };

  // The values of the controls, to the wasm.
  function push_state() {
    const values = {};
    for (const f of fields) values[f.key] = state[f.key];
    if (call(W.state_set, JSON.stringify(values)) !== 0) console.error("state_set failed", values);
  }

  // The scene, to the wasm. Returns the error, or null.
  function push_scene() {
    const code = call(W.scene_set, state.scene);
    const error = code === 1 ? result(W.result_len()) || "bad scene" : code !== 0 ? "out of memory" : null;
    $("#scene-error").textContent = error ?? "";
    return error;
  }

  // The scene changed in the wasm (the pointer): the text box follows.
  function pull_scene() {
    state.scene = result(W.scene_json());
    $("#scene").value = state.scene;
    save();
  }

  // The text of a theme with the overrides of the editor, to the wasm.
  function push_theme(name) {
    const over = state.themeOverrides[name] ?? {};
    const lines = Object.entries(over).map(([k, v]) => `${k}=${v}`);
    call(W.theme_set, name, [theme_texts[name] ?? "", ...lines].join("\n"));
  }

  // ---------------------------------------------------------------------
  // The screen.

  const canvas = $("#screen");
  const g2d = canvas.getContext("2d");
  let screen = null;
  let clock = 0;

  function paint() {
    const ptr = W.render(clock);
    if (!ptr) {
      $("#status").textContent = "render failed (the console has the message)";
      return;
    }
    const w = W.screen_width(), h = W.screen_height();
    screen = { w, h };
    const pixels = new Uint8ClampedArray(memory.buffer, ptr, w * h * 4);
    canvas.width = w;
    canvas.height = h;
    g2d.putImageData(new ImageData(pixels, w, h), 0, 0);
    const css_scale = Number(state.zoom) / devicePixelRatio;
    canvas.style.width = `${w * css_scale}px`;
    canvas.style.height = `${h * css_scale}px`;
    update_reference();
  }

  let pending = false;
  function request_paint() {
    if (pending) return;
    pending = true;
    requestAnimationFrame(() => {
      pending = false;
      paint();
    });
  }

  // What the wasm asks after an event of the pointer.
  function after(flags) {
    if (flags & 2) pull_scene();
    if (flags & 1) request_paint();
    // The order of pointer.Cursor of src/playground/pointer.zig.
    const cursors = ["", "col-resize", "row-resize", "ew-resize", "ns-resize", "nwse-resize", "nesw-resize"];
    canvas.style.cursor = cursors[W.cursor()] ?? "";
  }

  // ---------------------------------------------------------------------
  // The controls: the form from the description of the wasm.

  function build_controls() {
    const root = $("#controls");
    root.innerHTML = "";
    for (const g of controls.groups) {
      const box = document.createElement("details");
      box.open = true;
      const sum = document.createElement("summary");
      sum.textContent = g.title;
      box.append(sum);
      for (const f of g.fields) {
        const row = document.createElement("label");
        row.className = "field";
        const name = document.createElement("span");
        name.textContent = f.label || f.key;
        row.append(name);
        const input = make_input(f, state[f.key], (v) => {
          state[f.key] = v;
          save();
          row.classList.toggle("changed", String(v) !== String(f.def));
          push_state();
          request_paint();
        });
        row.classList.toggle("changed", String(state[f.key]) !== String(f.def));
        row.title = `default: ${f.def}`;
        row.append(input);
        box.append(row);
      }
      root.append(box);
    }
  }

  function make_input(f, value, on_change) {
    let el;
    switch (f.type) {
      case "bool":
        el = document.createElement("input");
        el.type = "checkbox";
        el.checked = !!value;
        el.addEventListener("change", () => on_change(el.checked));
        return el;
      case "select":
      case "theme": {
        el = document.createElement("select");
        for (const [v, text] of f.options ?? []) {
          const o = document.createElement("option");
          o.value = v;
          o.textContent = text;
          el.append(o);
        }
        el.value = value;
        el.addEventListener("change", () => {
          on_change(typeof f.def === "number" ? Number(el.value) : el.value);
          if (f.type === "theme") build_theme_editor();
        });
        return el;
      }
      case "color": {
        el = document.createElement("span");
        el.className = "color";
        const picker = document.createElement("input");
        picker.type = "color";
        picker.value = value;
        const text = document.createElement("input");
        text.type = "text";
        text.value = value;
        text.size = 8;
        picker.addEventListener("input", () => {
          text.value = picker.value;
          on_change(picker.value);
        });
        text.addEventListener("change", () => {
          if (!/^#[0-9a-fA-F]{6}$/.test(text.value)) return;
          picker.value = text.value;
          on_change(text.value);
        });
        el.append(picker, text);
        return el;
      }
      case "number":
        el = document.createElement("input");
        el.type = "number";
        el.value = value;
        if (f.min != null) el.min = f.min;
        el.addEventListener("input", () => {
          if (el.value !== "" && !Number.isNaN(Number(el.value))) on_change(Number(el.value));
        });
        return el;
      default:
        el = document.createElement("input");
        el.type = "text";
        el.value = value;
        el.addEventListener("input", () => on_change(el.value));
        return el;
    }
  }

  // The themes in use: the host theme and the sandbox theme of the current
  // color scheme.
  const themes_in_use = () => {
    const dark = !!state.prefer_dark;
    return [...new Set([dark ? state.host_dark_theme : state.host_theme, dark ? state.sandbox_dark_theme : state.sandbox_theme])];
  };

  // The colors of a theme in use: change a key of its themerc. The wasm
  // gives the colors that it read (themerc.zig).
  function build_theme_editor() {
    const root = $("#theme-editor");
    const select = $("#theme-edit-name");
    const names = themes_in_use();
    const current = names.includes(select.value) ? select.value : names[0];
    select.innerHTML = "";
    for (const n of names) {
      const o = document.createElement("option");
      o.value = n;
      o.textContent = n;
      select.append(o);
    }
    select.value = current;
    root.innerHTML = "";
    const over = (state.themeOverrides[current] ??= {});
    const entries = JSON.parse(result(call(W.theme_entries, current)) || "{}");
    for (const [key, value] of Object.entries(entries)) {
      const row = document.createElement("label");
      row.className = "field";
      const name = document.createElement("span");
      name.textContent = key;
      row.append(name);
      row.classList.toggle("changed", key in over);
      row.append(make_input({ type: "color" }, value, (v) => {
        over[key] = v;
        row.classList.add("changed");
        save();
        push_theme(current);
        request_paint();
      }));
      root.append(row);
    }
  }

  // The changed values, as lines for themerc and for the configuration.
  function export_text() {
    const out = [];
    const changed = fields.filter((f) => String(state[f.key]) !== String(f.def));
    if (changed.length > 0) {
      out.push("// playground values (the controls that are not the defaults)");
      for (const f of changed) out.push(`// ${f.key} = ${state[f.key]} (was ${f.def})`);
      out.push("");
    }
    for (const [name, over] of Object.entries(state.themeOverrides)) {
      const keys = Object.keys(over);
      if (keys.length === 0) continue;
      out.push(`# ${name}/xfwm4/themerc`);
      for (const k of keys) out.push(`${k}=${over[k]}`);
      out.push("");
    }
    return out.length > 0 ? out.join("\n") : "Nothing changed.";
  }

  // The reference image (a screenshot of kwm) above the screen.
  function update_reference() {
    const img = $("#reference");
    const r = state.reference;
    const css_scale = Number(state.zoom) / devicePixelRatio;
    img.style.opacity = r.opacity / 100;
    img.style.mixBlendMode = r.blend;
    img.style.left = `${r.x * css_scale}px`;
    img.style.top = `${r.y * css_scale}px`;
    if (img.naturalWidth) img.style.width = `${img.naturalWidth * css_scale}px`;
  }

  // ---------------------------------------------------------------------
  // The pointer and the inspector: the wasm decides, this file forwards.

  function pointer_of(ev) {
    const rect = canvas.getBoundingClientRect();
    return {
      x: Math.floor(((ev.clientX - rect.left) / rect.width) * screen.w),
      y: Math.floor(((ev.clientY - rect.top) / rect.height) * screen.h),
    };
  }

  function inspect(p) {
    const info = JSON.parse(result(W.inspect(p.x, p.y)) || "{}");
    if (info.hex === undefined) return;
    const rel = info.in ? ` (${info.in[0]}, ${info.in[1]} in it)` : "";
    $("#swatch").style.background = info.hex;
    $("#status").textContent = `${info.x}, ${info.y} px · logical ${info.lx}, ${info.ly} · ${info.hex}${rel}${info.drop ? ` · drop: ${info.drop}` : ""}`;
    $("#parts").textContent = info.parts.join("\n");
  }

  canvas.addEventListener("mousedown", (ev) => {
    if (!screen) return;
    ev.preventDefault();
    const p = pointer_of(ev);
    after(W.pointer_down(p.x, p.y, ev.button));
  });
  canvas.addEventListener("mousemove", (ev) => {
    if (!screen) return;
    const p = pointer_of(ev);
    after(W.pointer_move(p.x, p.y));
    inspect(p);
  });
  canvas.addEventListener("mouseleave", () => after(W.pointer_leave()));
  canvas.addEventListener("dblclick", (ev) => {
    if (!screen) return;
    const p = pointer_of(ev);
    after(W.pointer_dblclick(p.x, p.y));
  });
  window.addEventListener("mouseup", () => after(W.pointer_up()));

  // The keyboard hints (FEATURES.md KH): a tap of Ctrl and Super (both
  // down, both up within 500 ms, no other key) shows them; then the keys
  // of a label act on its element, BackSpace takes the last key back, and
  // Escape removes them. Ctrl+Space also shows them, for a desktop that
  // keeps the tap of Super.
  let tap = null;
  window.addEventListener("keydown", (ev) => {
    if (!screen || ev.target.closest?.("input, textarea, select")) return;
    if (ev.key === "Control" || ev.key === "Meta" || ev.key === "OS") {
      if (!tap) tap = { start: performance.now(), clean: true };
      return;
    }
    if (tap) tap.clean = false;
    if (ev.ctrlKey && ev.code === "Space") {
      ev.preventDefault();
      after(W.hints_toggle());
      return;
    }
    if (!W.hints_shown() || ev.ctrlKey || ev.metaKey || ev.altKey) return;
    const code = ev.key === "Escape" ? 27 : ev.key === "Backspace" ? 8 : ev.key.length === 1 ? ev.key.charCodeAt(0) : 0;
    if (!code) return;
    ev.preventDefault();
    after(W.hints_key(code));
  });
  window.addEventListener("keyup", (ev) => {
    if (!tap || !(ev.key === "Control" || ev.key === "Meta" || ev.key === "OS")) return;
    if (ev.ctrlKey || ev.metaKey) return; // the other one is still down
    const t = tap;
    tap = null;
    if (t.clean && t.both && performance.now() - t.start < 500) after(W.hints_toggle());
  });
  window.addEventListener("keydown", (ev) => {
    if (tap && ev.ctrlKey && ev.metaKey && (ev.key === "Control" || ev.key === "Meta" || ev.key === "OS")) tap.both = true;
  });

  // ---------------------------------------------------------------------
  // The page.

  let last_frame = null;
  function tick(t) {
    if (state.animate) {
      if (last_frame !== null) clock += t - last_frame;
      last_frame = t;
      paint();
    } else {
      last_frame = null;
    }
    requestAnimationFrame(tick);
  }

  // A state from the URL, for a screenshot: `#focus=1` (the window 1 of
  // the scene has the focus: the scene changes, and the text box follows),
  // then the states of the pointer: `#hover=tag:0`, `#hover=tab:0:1` (the
  // window 0, its tab 1), `#drag=0:1@640,300` (the tab 1 of the window 0
  // dragged to the logical place 640, 300), `#move=0@640,300` (the window
  // 0 held by its tag there); a pane: `0.2` (the window 0, its pane 2).
  // playground.zig (demo) and pointer.zig read them.
  function demo_pointer() {
    for (const key of ["focus", "hover", "drag", "move", "hints"]) {
      const spec = params.get(key);
      if (!spec || !call(W.demo, key, spec)) continue;
      if (key === "focus") pull_scene();
      paint();
    }
  }

  function init() {
    push_state();
    for (const name of theme_names) if (state.themeOverrides[name]) push_theme(name);
    build_controls();
    build_theme_editor();
    $("#theme-edit-name").addEventListener("change", build_theme_editor);
    $("#theme-reset").addEventListener("click", () => {
      const name = $("#theme-edit-name").value;
      delete state.themeOverrides[name];
      save();
      push_theme(name);
      build_theme_editor();
      request_paint();
    });

    const scene_box = $("#scene");
    scene_box.value = state.scene;
    scene_box.addEventListener("input", () => {
      state.scene = scene_box.value;
      save();
      if (push_scene() === null) request_paint();
    });
    const preset_box = $("#scene-preset");
    for (const p of controls.presets) {
      const o = document.createElement("option");
      o.value = p.name;
      o.textContent = p.text;
      preset_box.append(o);
    }
    const load_preset = (name) => {
      state.scene = result(call(W.preset, name));
      scene_box.value = state.scene;
      save();
      push_scene();
      request_paint();
    };
    $("#scene-reset").addEventListener("click", () => load_preset("default"));
    preset_box.addEventListener("change", () => {
      if (presets.includes(preset_box.value)) load_preset(preset_box.value);
      preset_box.value = "";
    });
    push_scene();

    $("#reset").addEventListener("click", () => {
      if (!confirm("Reset all values to the values of kwm?")) return;
      localStorage.removeItem(storage_key);
      location.reload();
    });
    $("#export").addEventListener("click", () => {
      $("#export-text").value = export_text();
      $("#export-dialog").showModal();
    });
    $("#export-copy").addEventListener("click", () => navigator.clipboard.writeText($("#export-text").value));
    $("#png").addEventListener("click", () => {
      canvas.toBlob((blob) => {
        const a = document.createElement("a");
        a.href = URL.createObjectURL(blob);
        a.download = "kwm-playground.png";
        a.click();
      });
    });

    const ref = state.reference;
    $("#ref-file").addEventListener("change", (ev) => {
      const file = ev.target.files[0];
      if (!file) return;
      const img = $("#reference");
      img.onload = update_reference;
      img.src = URL.createObjectURL(file);
      img.hidden = false;
    });
    for (const [id, key, num] of [["#ref-opacity", "opacity", true], ["#ref-blend", "blend", false], ["#ref-x", "x", true], ["#ref-y", "y", true]]) {
      const el = $(id);
      el.value = ref[key];
      el.addEventListener("input", () => {
        ref[key] = num ? Number(el.value) : el.value;
        save();
        update_reference();
      });
    }
    $("#ref-clear").addEventListener("click", () => {
      $("#reference").hidden = true;
      $("#reference").removeAttribute("src");
      $("#ref-file").value = "";
    });

    matchMedia(`(resolution: ${devicePixelRatio}dppx)`).addEventListener("change", request_paint);
    paint();
    demo_pointer();
    requestAnimationFrame(tick);
  }

  init();
  }
})();
