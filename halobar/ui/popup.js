import { tauri, invoke, listen, applyTheme, h, icons } from "./common.js";

const card = document.getElementById("card");
const hide = () => invoke("hide_popup");

tauri.window.getCurrentWindow().onFocusChanged(({ payload: focused }) => { if (!focused) hide(); });
document.addEventListener("keydown", (e) => e.key === "Escape" && hide());
document.addEventListener("contextmenu", (e) => e.preventDefault());

function calendar() {
  let view = new Date();
  view.setDate(1);
  const draw = () => {
    const today = new Date();
    const y = view.getFullYear(), m = view.getMonth();
    // Monday-first grid starting on the week that contains the 1st.
    const start = new Date(y, m, 1 - ((new Date(y, m, 1).getDay() + 6) % 7));
    const dows = [...Array(7)].map((_, i) =>
      h("div", { class: "dow" }, new Date(2024, 0, 1 + i).toLocaleDateString([], { weekday: "narrow" })));
    const days = [...Array(42)].map((_, i) => {
      const d = new Date(start.getFullYear(), start.getMonth(), start.getDate() + i);
      const cls = ["day", d.getMonth() !== m && "other", d.toDateString() === today.toDateString() && "today"];
      return h("div", { class: cls.filter(Boolean).join(" ") }, h("span", {}, String(d.getDate())));
    });
    const nav = (delta) => () => { view = new Date(y, m + delta, 1); draw(); };
    card.replaceChildren(
      h("div", { class: "cal-head" },
        h("button", { class: "item icon", title: "Previous month", html: icons.chevL, onclick: nav(-1) }),
        h("strong", {}, view.toLocaleDateString([], { month: "long", year: "numeric" })),
        h("button", { class: "item icon", title: "Next month", html: icons.chevR, onclick: nav(1) })),
      h("div", { class: "cal-grid" }, dows, days),
    );
  };
  draw();
}

async function volume() {
  const v = (await invoke("volume")) || { level: 0, muted: false };
  const pct = h("span", { class: "pct" }, `${Math.round(v.level * 100)}%`);
  const mute = h("button", { class: "item icon", title: "Mute", "aria-label": "Mute", html: v.muted ? icons.mute : icons.vol });
  const slider = h("input", { type: "range", min: 0, max: 100, value: Math.round(v.level * 100), "aria-label": "Volume" });
  const fill = () => slider.style.setProperty("--fill", `${slider.value}%`);
  fill();
  slider.addEventListener("input", () => {
    fill();
    pct.textContent = `${slider.value}%`;
    invoke("set_volume", { level: slider.value / 100 });
  });
  mute.addEventListener("click", () => {
    v.muted = !v.muted;
    mute.innerHTML = v.muted ? icons.mute : icons.vol;
    invoke("set_volume", { muted: v.muted });
  });
  card.replaceChildren(h("div", { class: "vol" }, mute, slider, pct));
  slider.focus();
}

listen("popup", async (e) => {
  await applyTheme(await invoke("get_config"));
  if (e.payload === "calendar") calendar();
  else if (e.payload === "volume") volume();
});
