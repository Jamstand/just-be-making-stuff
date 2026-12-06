import { invoke, listen, applyTheme, h, icons, fmtBytes } from "./common.js";

let cfg = null;
let timers = [];
const every = (ms, fn) => { fn(); timers.push(setInterval(fn, ms)); };

// Several widgets share one stats/volume poll.
const shared = {
  stats: { subs: [], ms: 2000, cmd: "stats" },
  volume: { subs: [], ms: 1500, cmd: "volume" },
};
function subscribe(key, fn) { shared[key].subs.push(fn); }
function startShared() {
  for (const s of Object.values(shared)) {
    if (!s.subs.length) continue;
    every(s.ms, async () => {
      const data = await invoke(s.cmd).catch(() => null);
      s.subs.forEach((f) => f(data));
    });
  }
}

function popupAt(el, kind, width, height) {
  const r = el.getBoundingClientRect();
  invoke("show_popup", { kind, x: r.left + r.width / 2, width, height });
}

// ------------------------------------------------------------ widgets

const widgets = {
  start(el) {
    el.append(h("button", { class: "pill", title: "Start", html: icons.start, onclick: () => invoke("press_start") }));
  },

  workspaces(el) {
    let sig = "";
    every(1000, async () => {
      const d = await invoke("desktops").catch(() => null);
      el.classList.toggle("hidden", !d || d.count < 1);
      if (!d) return;
      const s = JSON.stringify(d);
      if (s === sig) return;
      sig = s;
      el.replaceChildren(
        ...d.names.map((name, i) =>
          h("button", {
            class: "pill" + (i === d.current ? " active" : ""),
            title: name || `Desktop ${i + 1}`,
            onclick: () => invoke("switch_desktop", { index: i }),
          }, String(i + 1))
        )
      );
    });
  },

  apps(el) {
    el.classList.toggle("icons-only", !!cfg.apps_icons_only);
    const buttons = new Map();
    every(1000, async () => {
      const list = await invoke("windows").catch(() => []);
      const seen = new Set();
      list.forEach((w, i) => {
        seen.add(w.hwnd);
        let b = buttons.get(w.hwnd);
        if (!b) {
          b = h("button", {
            class: "pill",
            onclick: () => invoke("focus_window", { hwnd: w.hwnd }),
            onauxclick: (e) => e.button === 1 && invoke("close_window", { hwnd: w.hwnd }),
          }, w.icon ? h("img", { src: w.icon, alt: "" }) : h("i", { class: "noicon" }), h("span"));
          buttons.set(w.hwnd, b);
        }
        b.querySelector("span").textContent = w.title;
        b.title = `${w.title}\n${w.exe} · middle-click to close`;
        b.classList.toggle("active", w.active);
        b.classList.toggle("minimized", w.minimized);
        if (el.children[i] !== b) el.insertBefore(b, el.children[i] || null);
      });
      for (const [hwnd, b] of buttons) if (!seen.has(hwnd)) { b.remove(); buttons.delete(hwnd); }
    });
  },

  clock(el) {
    const btn = h("button", { class: "pill", onclick: () => popupAt(btn, "calendar", 300, 330) });
    el.append(btn);
    const c = cfg.clock;
    every(1000, () => {
      const now = new Date();
      const time = now.toLocaleTimeString([], {
        hour: c.hour24 ? "2-digit" : "numeric", minute: "2-digit",
        second: c.show_seconds ? "2-digit" : undefined, hour12: !c.hour24,
      });
      const date = now.toLocaleDateString([], { weekday: "short", month: "short", day: "numeric" });
      btn.innerHTML = c.show_date ? `<span class="muted">${date}</span> ${time}` : time;
      btn.title = now.toLocaleDateString([], { dateStyle: "full" });
    });
  },

  media(el) {
    let sig = "";
    every(1000, async () => {
      const m = await invoke("media").catch(() => null);
      el.classList.toggle("hidden", !m);
      if (!m) { sig = ""; return; }
      const s = JSON.stringify(m);
      if (s === sig) return;
      sig = s;
      const label = m.artist ? `${m.title} — ${m.artist}` : m.title;
      const act = (action) => () => invoke("media_action", { action });
      el.replaceChildren(
        h("button", { class: "pill ctrl", title: "Previous", html: icons.prev, onclick: act("prev") }),
        h("button", { class: "pill ctrl", title: m.playing ? "Pause" : "Play", html: m.playing ? icons.pause : icons.play, onclick: act("toggle") }),
        h("button", { class: "pill ctrl", title: "Next", html: icons.next, onclick: act("next") }),
        h("div", { class: "pill title", title: `${label}\n${m.source}`, html: icons.note }, h("span", {}, label)),
      );
    });
  },

  cpu(el) {
    const pill = h("div", { class: "pill", title: "CPU" });
    el.append(pill);
    subscribe("stats", (s) => {
      if (!s) return;
      const v = Math.round(s.cpu);
      pill.innerHTML = `${icons.cpu}<span class="meter${v > 85 ? " hot" : ""}"><i style="width:${v}%"></i></span>${v}%`;
    });
  },

  memory(el) {
    const pill = h("div", { class: "pill" });
    el.append(pill);
    subscribe("stats", (s) => {
      if (!s || !s.mem_total) return;
      const v = Math.round((100 * s.mem_used) / s.mem_total);
      pill.innerHTML = `${icons.memory}<span class="meter${v > 90 ? " hot" : ""}"><i style="width:${v}%"></i></span>${v}%`;
      pill.title = `Memory: ${fmtBytes(s.mem_used)} of ${fmtBytes(s.mem_total)}`;
    });
  },

  network(el) {
    const pill = h("div", { class: "pill" });
    el.append(pill);
    subscribe("stats", (s) => {
      if (!s) return;
      pill.innerHTML = s.net_connected
        ? `${icons.wifi}<span class="muted">${icons.down}</span>${fmtBytes(s.net_down)}/s`
        : `${icons.offline}<span class="muted">Offline</span>`;
      pill.title = `Down ${fmtBytes(s.net_down)}/s · Up ${fmtBytes(s.net_up)}/s`;
    });
  },

  battery(el) {
    const pill = h("div", { class: "pill" });
    el.append(pill);
    subscribe("stats", (s) => {
      const b = s && s.battery;
      el.classList.toggle("hidden", !b);
      if (!b) return;
      pill.classList.toggle("low", b.percent <= 15 && !b.charging);
      pill.innerHTML = `${icons.battery(b.percent, b.charging)}${b.percent}%`;
      pill.title = b.charging ? "Charging" : "On battery";
    });
  },

  volume(el) {
    const btn = h("button", { class: "pill", onclick: () => popupAt(btn, "volume", 280, 96) });
    el.append(btn);
    let level = 0;
    const render = (v) => {
      el.classList.toggle("hidden", !v);
      if (!v) return;
      level = v.level;
      const pct = Math.round(v.level * 100);
      btn.innerHTML = `${v.muted || pct === 0 ? icons.mute : pct < 40 ? icons.volLow : icons.vol}${pct}%`;
      btn.title = `Volume ${pct}%${v.muted ? " (muted)" : ""} · scroll to change`;
    };
    subscribe("volume", render);
    btn.addEventListener("wheel", async (e) => {
      e.preventDefault();
      level = Math.min(1, Math.max(0, level + (e.deltaY < 0 ? 0.02 : -0.02)));
      await invoke("set_volume", { level });
      render(await invoke("volume"));
    }, { passive: false });
  },
};

// ------------------------------------------------------------- render

async function render(newCfg) {
  cfg = newCfg;
  timers.forEach(clearInterval);
  timers = [];
  Object.values(shared).forEach((s) => (s.subs = []));
  document.body.className = `pos-${cfg.position}${cfg.floating ? " floating" : ""}`;
  document.body.style.setProperty("--margin", `${cfg.margin}px`);
  await applyTheme(cfg);
  for (const zone of ["left", "center", "right"]) {
    const box = document.getElementById(`zone-${zone}`);
    box.replaceChildren();
    for (const id of cfg[zone] || []) {
      const make = widgets[id];
      if (!make) continue;
      const el = h("div", { class: `widget w-${id}` });
      box.append(el);
      make(el);
    }
  }
  startShared();
}

document.addEventListener("contextmenu", (e) => {
  e.preventDefault();
  invoke("open_settings");
});

listen("config", (e) => render(e.payload));
render(await invoke("get_config"));
