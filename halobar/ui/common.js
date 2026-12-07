// Shared helpers for every Halo Bar window.
export const tauri = window.__TAURI__;
export const invoke = (cmd, args) => tauri.core.invoke(cmd, args);
export const listen = (ev, cb) => tauri.event.listen(ev, cb);

export async function applyTheme(cfg) {
  const css = await invoke("get_theme_css", { name: cfg.theme });
  document.getElementById("theme").textContent = css;
}

export const h = (tag, attrs = {}, ...kids) => {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (k === "class") el.className = v;
    else if (k === "html") el.innerHTML = v;
    else if (k.startsWith("on")) el.addEventListener(k.slice(2), v);
    else if (v !== false && v != null) el.setAttribute(k, v === true ? "" : v);
  }
  for (const kid of kids.flat()) if (kid != null) el.append(kid);
  return el;
};

// One icon set (Lucide), drawn at 16px with a 1.5 stroke everywhere.
const svg = (d) =>
  `<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${d}</svg>`;
const speaker = '<path d="M11 4.7a.7.7 0 0 0-1.2-.5L6.4 7.6A1.4 1.4 0 0 1 5.4 8H3a1 1 0 0 0-1 1v6a1 1 0 0 0 1 1h2.4a1.4 1.4 0 0 1 1 .4l3.4 3.4a.7.7 0 0 0 1.2-.5z"/>';

export const icons = {
  start: svg('<rect x="3" y="3" width="7" height="7" rx="1.5"/><rect x="14" y="3" width="7" height="7" rx="1.5"/><rect x="3" y="14" width="7" height="7" rx="1.5"/><rect x="14" y="14" width="7" height="7" rx="1.5"/>'),
  cpu: svg('<rect x="4" y="4" width="16" height="16" rx="2"/><rect x="9" y="9" width="6" height="6" rx="1"/><path d="M15 2v2M15 20v2M2 15h2M2 9h2M20 15h2M20 9h2M9 2v2M9 20v2"/>'),
  memory: svg('<path d="M6 19v-3M10 19v-3M14 19v-3M18 19v-3M8 11V9M16 11V9M12 11V9M2 15h20"/><path d="M2 7a2 2 0 0 1 2-2h16a2 2 0 0 1 2 2v1.1a2 2 0 0 0 0 3.8V17a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2v-5.1a2 2 0 0 0 0-3.8Z"/>'),
  wifi: svg('<path d="M12 20h.01M2 8.8a15 15 0 0 1 20 0M5 12.9a10 10 0 0 1 14 0M8.5 16.4a5 5 0 0 1 7 0"/>'),
  offline: svg('<path d="M12 20h.01M8.5 16.4a5 5 0 0 1 7 0M5 12.9a10 10 0 0 1 5.2-2.7M19 12.9a10 10 0 0 0-2-1.5M2 8.8a15 15 0 0 1 4.2-2.6M22 8.8a15 15 0 0 0-11.3-3.8M2 2l20 20"/>'),
  vol: svg(speaker + '<path d="M16 9a5 5 0 0 1 0 6M19.4 18.4a9 9 0 0 0 0-12.8"/>'),
  volLow: svg(speaker + '<path d="M16 9a5 5 0 0 1 0 6"/>'),
  mute: svg(speaker + '<path d="M22 9l-6 6M16 9l6 6"/>'),
  battery: (pct, charging) =>
    svg(`<rect x="2" y="7" width="17" height="10" rx="2"/><path d="M22 11v2"/>` +
      (charging
        ? '<path d="M11 9.5 9 12h3l-2 2.5"/>'
        : `<rect x="4.5" y="9.5" width="${Math.max(1, (12 * pct) / 100).toFixed(1)}" height="5" rx="0.5" fill="currentColor" stroke="none"/>`)),
  play: svg('<path d="M6 4.5v15a.5.5 0 0 0 .8.4l11.5-7.5a.5.5 0 0 0 0-.8L6.8 4.1a.5.5 0 0 0-.8.4Z"/>'),
  pause: svg('<rect x="6" y="4" width="4" height="16" rx="1"/><rect x="14" y="4" width="4" height="16" rx="1"/>'),
  next: svg('<path d="M5 4.5v15l10-7.5Z"/><path d="M19 5v14"/>'),
  prev: svg('<path d="M19 19.5v-15L9 12Z"/><path d="M5 19V5"/>'),
  chevL: svg('<path d="m15 18-6-6 6-6"/>'),
  chevR: svg('<path d="m9 18 6-6-6-6"/>'),
};

export function fmtBytes(n) {
  if (n < 1024) return `${n} B`;
  const u = ["K", "M", "G"];
  let i = -1;
  do { n /= 1024; i++; } while (n >= 1024 && i < u.length - 1);
  return `${n < 10 ? n.toFixed(1) : Math.round(n)} ${u[i]}`;
}
