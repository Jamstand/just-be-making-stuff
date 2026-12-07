import { invoke, listen, applyTheme, h } from "./common.js";

const WIDGETS = {
  start: "Start button", workspaces: "Virtual desktops", apps: "Open apps",
  media: "Now playing", clock: "Clock & calendar", cpu: "CPU",
  memory: "Memory", network: "Network", volume: "Volume", battery: "Battery",
};
const DEFAULTS = {
  position: "bottom", floating: true, height: 36, margin: 8, hide_windows_taskbar: true,
  reserve_space: true, theme: "glass",
  left: ["start", "workspaces", "apps"], center: ["clock"],
  right: ["media", "cpu", "memory", "network", "volume", "battery"],
  clock: { hour24: false, show_seconds: false, show_date: true }, apps_icons_only: false,
};

let cfg = await invoke("get_config");
const $ = (id) => document.getElementById(id);
const status = $("status");

const get = (path) => path.split(".").reduce((o, k) => o[k], cfg);
const set = (path, v) => {
  const keys = path.split(".");
  const last = keys.pop();
  keys.reduce((o, k) => o[k], cfg)[last] = v;
};

let saveTimer;
function save() {
  clearTimeout(saveTimer);
  status.textContent = "Saving…";
  saveTimer = setTimeout(async () => {
    try {
      await invoke("save_config", { config: cfg });
      await applyTheme(cfg);
      status.textContent = "Saved";
    } catch (e) {
      status.textContent = `Couldn't save: ${e}`;
    }
  }, 250);
}

// Plain inputs bound to config paths.
const fields = ["position", "floating", "height", "margin", "reserve_space", "hide_windows_taskbar",
  "clock.hour24", "clock.show_seconds", "clock.show_date", "apps_icons_only"];
function fillFields() {
  for (const path of fields) {
    const el = $(path);
    if (el.type === "checkbox") el.checked = !!get(path);
    else el.value = get(path);
    const out = document.querySelector(`output[for="${path}"]`);
    if (out) out.textContent = `${get(path)}px`;
  }
}
for (const path of fields) {
  const el = $(path);
  el.addEventListener(el.type === "range" ? "input" : "change", () => {
    const v = el.type === "checkbox" ? el.checked : el.type === "range" ? Number(el.value) : el.value;
    set(path, v);
    const out = document.querySelector(`output[for="${path}"]`);
    if (out) out.textContent = `${v}px`;
    save();
  });
}

// Themes.
async function fillThemes() {
  const names = await invoke("list_themes");
  $("theme-select").replaceChildren(...names.map((n) => h("option", { value: n, selected: n === cfg.theme }, n)));
}
$("theme-select").addEventListener("change", (e) => { cfg.theme = e.target.value; save(); });
$("open-folder").addEventListener("click", async () => { await invoke("open_data_folder"); fillThemes(); });

// Widget zones with drag and drop.
let dragged = null;
function fillZones() {
  const used = new Set([...cfg.left, ...cfg.center, ...cfg.right]);
  const lists = { left: cfg.left, center: cfg.center, right: cfg.right,
    available: Object.keys(WIDGETS).filter((w) => !used.has(w)) };
  for (const ul of document.querySelectorAll(".dropzone")) {
    ul.replaceChildren(...lists[ul.dataset.zone].filter((id) => WIDGETS[id]).map((id) =>
      h("li", { draggable: "true", "data-id": id,
        ondragstart: (e) => { dragged = e.target; e.target.classList.add("dragging"); },
        ondragend: (e) => e.target.classList.remove("dragging") }, WIDGETS[id])));
  }
}
function afterElement(ul, y) {
  return [...ul.querySelectorAll("li:not(.dragging)")].find((li) => {
    const r = li.getBoundingClientRect();
    return y < r.top + r.height / 2;
  });
}
for (const ul of document.querySelectorAll(".dropzone")) {
  ul.addEventListener("dragover", (e) => {
    e.preventDefault();
    ul.classList.add("over");
    if (dragged) ul.insertBefore(dragged, afterElement(ul, e.clientY) || null);
  });
  ul.addEventListener("dragleave", () => ul.classList.remove("over"));
  ul.addEventListener("drop", (e) => {
    e.preventDefault();
    ul.classList.remove("over");
    for (const zone of ["left", "center", "right"]) {
      cfg[zone] = [...document.querySelectorAll(`.dropzone[data-zone="${zone}"] li`)].map((li) => li.dataset.id);
    }
    save();
  });
}

$("reset").addEventListener("click", () => {
  cfg = structuredClone(DEFAULTS);
  fillAll();
  save();
});
$("quit").addEventListener("click", () => invoke("quit"));

function fillAll() { fillFields(); fillThemes(); fillZones(); }
listen("config", async (e) => { cfg = e.payload; fillAll(); await applyTheme(cfg); });
fillAll();
applyTheme(cfg);

// Updates.
const upText = $("update-text"), upBtn = $("update-btn"), upNotes = $("update-notes");
function showUpdate(s) {
  $("version").textContent = s.current;
  upBtn.disabled = s.state === "checking" || s.state === "downloading";
  upBtn.classList.toggle("primary", s.state === "available");
  upNotes.hidden = !(s.state === "available" && s.notes);
  upNotes.textContent = s.notes || "";
  const text = {
    idle: ["Checks every 6 hours", "Check now"],
    checking: ["Checking", "Check now"],
    current: [`Up to date`, "Check now"],
    available: [`Version ${s.available} is ready`, "Install and restart"],
    downloading: [`Downloading ${Math.round((s.progress || 0) * 100)}%`, "Installing"],
    error: [/release JSON/.test(s.error || "") ? "No release published yet" : `Couldn't check: ${s.error}`, "Check now"],
  }[s.state] || ["", "Check now"];
  [upText.textContent, upBtn.textContent] = text;
}
upBtn.addEventListener("click", async () => {
  const s = await invoke("update_status");
  if (s.state === "available") invoke("install_update").catch((e) => (upText.textContent = String(e)));
  else showUpdate(await invoke("check_update"));
});
listen("update-status", (e) => showUpdate(e.payload));
showUpdate(await invoke("update_status"));
