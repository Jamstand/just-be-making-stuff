#!/usr/bin/env node
// Addon Car Library: a small local "browser" for GTA VI addon cars.
// Opens http://localhost:5747 and lets you:
//   - see every car pack in your library folder, with its files and size
//   - add a pack from a .zip, a folder, or a download link (.zip)
//   - install / uninstall a pack into VISE's stream folder (where Addon Car Garage loads them)
// Only GTA VI streaming files are copied (.zft .ztd .zdr .zcd .zdd .ztyp .zmt .zbn).
// GTA V files (.yft .ytd) are listed as "won't load" and never installed.
// No dependencies: Node 18+ on Windows. Zips are unpacked with Windows' built-in tar.

import http from "node:http";
import fs from "node:fs";
import fsp from "node:fs/promises";
import path from "node:path";
import os from "node:os";
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";

const run = promisify(execFile);
const PORT = 5747;
const HOME = path.join(os.homedir(), "VansCarLibrary");
const CONFIG = path.join(HOME, "config.json");
const LIB = path.join(HOME, "library");
const STREAM_SUB = path.join("vicemods", "plugins", "vicemods", "vise-menu", "vise", "mods", "stream", "vans-lib");
const GOOD = new Set([".zft", ".ztd", ".zdr", ".zcd", ".zdd", ".ztyp", ".zmt", ".zbn"]);
const IMG = new Set([".png", ".jpg", ".jpeg", ".webp"]);
const IMG_SUB = path.join("vicemods", "plugins", "vicemods", "vise-menu", "vise", "scripts", "vans-cars");
const BRANDS = ["bmw","toyota","nissan","honda","mazda","subaru","mercedes","audi","porsche","ford","chevrolet","lamborghini","ferrari","mitsubishi"];
const brandOf = (s) => BRANDS.find((b) => s.toLowerCase().includes(b)) || "other";
const GTA5 = new Set([".yft", ".ytd", ".ydr", ".ytyp", ".oiv", ".rpf"]);

fs.mkdirSync(LIB, { recursive: true });
const loadCfg = () => { try { return JSON.parse(fs.readFileSync(CONFIG, "utf8")); } catch { return { gameDir: "" }; } };
const saveCfg = (c) => fs.writeFileSync(CONFIG, JSON.stringify(c, null, 2));
const streamDir = () => { const g = loadCfg().gameDir; return g ? path.join(g, STREAM_SUB) : ""; };
const safeName = (s) => String(s).replace(/[^a-zA-Z0-9_-]+/g, "_").slice(0, 40) || "pack";

async function walk(dir) {
  const out = [];
  for (const e of await fsp.readdir(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) out.push(...await walk(p)); else out.push(p);
  }
  return out;
}

async function packs() {
  const sd = streamDir();
  const list = [];
  for (const e of await fsp.readdir(LIB, { withFileTypes: true })) {
    if (!e.isDirectory()) continue;
    const files = await walk(path.join(LIB, e.name));
    const good = files.filter((f) => GOOD.has(path.extname(f).toLowerCase()));
    const bad = files.filter((f) => GTA5.has(path.extname(f).toLowerCase()));
    const models = [...new Set(good.filter((f) => f.toLowerCase().endsWith(".zft"))
      .map((f) => path.basename(f, ".zft").replace(/_hi$/i, "")))];
    let size = 0; for (const f of files) size += (await fsp.stat(f)).size;
    const img = files.find((f) => IMG.has(path.extname(f).toLowerCase()));
    list.push({ name: e.name, models, good: good.length, gta5: bad.length, size,
      image: img ? "/img/" + encodeURIComponent(e.name) + "?f=" + encodeURIComponent(path.relative(path.join(LIB, e.name), img)) : null,
      brand: brandOf(e.name + " " + models.join(" ")),
      installed: !!sd && fs.existsSync(path.join(sd, e.name)) });
  }
  return list;
}

async function importFolder(src, name) {
  const dest = path.join(LIB, safeName(name));
  await fsp.mkdir(dest, { recursive: true });
  await fsp.cp(src, dest, { recursive: true });
  return dest;
}

async function importZip(zip, name) {
  const tmp = await fsp.mkdtemp(path.join(os.tmpdir(), "carlib-"));
  try {
    if (process.platform === "win32") await run("tar", ["-xf", zip, "-C", tmp]);
    else await run("unzip", ["-q", zip, "-d", tmp]);
    return await importFolder(tmp, name);
  } finally { await fsp.rm(tmp, { recursive: true, force: true }); }
}

async function importUrl(url) {
  const u = new URL(url);
  if (u.protocol !== "https:") throw new Error("Only https links");
  const res = await fetch(u, { redirect: "follow" });
  if (!res.ok) throw new Error("Download failed: HTTP " + res.status);
  const type = res.headers.get("content-type") || "";
  if (type.includes("text/html")) throw new Error("That link is a web page, not a file. Use the direct .zip download link.");
  const tmp = path.join(os.tmpdir(), "carlib-" + Date.now() + ".zip");
  await pipeline(Readable.fromWeb(res.body), fs.createWriteStream(tmp));
  try { return await importZip(tmp, path.basename(u.pathname).replace(/\.\w+$/, "")); }
  finally { await fsp.rm(tmp, { force: true }); }
}

async function install(name) {
  const sd = streamDir(); if (!sd) throw new Error("Set your game folder first");
  const src = path.join(LIB, safeName(name)), dest = path.join(sd, safeName(name));
  await fsp.mkdir(dest, { recursive: true });
  let n = 0;
  for (const f of await walk(src)) {
    if (!GOOD.has(path.extname(f).toLowerCase())) continue;
    await fsp.copyFile(f, path.join(dest, path.basename(f))); n++;
  }
  const imgs = (await walk(src)).filter((f) => [".png", ".jpg", ".jpeg"].includes(path.extname(f).toLowerCase()));
  if (imgs.length) {
    const idir = path.join(loadCfg().gameDir, IMG_SUB);
    await fsp.mkdir(idir, { recursive: true });
    const models = (await walk(src)).filter((f) => f.toLowerCase().endsWith(".zft")).map((f) => path.basename(f, ".zft").replace(/_hi$/i, ""));
    for (const m of new Set(models)) {
      const own = imgs.find((f) => path.basename(f).toLowerCase().startsWith(m.toLowerCase())) || imgs[0];
      const ext = path.extname(own).toLowerCase() === ".png" ? ".png" : ".jpg";
      await fsp.copyFile(own, path.join(idir, m + ext));
    }
  }
  if (!n) { await fsp.rm(dest, { recursive: true, force: true }); throw new Error("No GTA VI files (.zft/.ztd) in this pack"); }
  return n;
}

async function uninstall(name) {
  const sd = streamDir(); if (!sd) throw new Error("Set your game folder first");
  await fsp.rm(path.join(sd, safeName(name)), { recursive: true, force: true });
}

async function remove(name) {
  await uninstall(name).catch(() => {});
  await fsp.rm(path.join(LIB, safeName(name)), { recursive: true, force: true });
}

const body = (req) => new Promise((ok) => { let s = ""; req.on("data", (d) => (s += d)); req.on("end", () => ok(s ? JSON.parse(s) : {})); });

http.createServer(async (req, res) => {
  const send = (code, obj) => { res.writeHead(code, { "content-type": "application/json" }); res.end(JSON.stringify(obj)); };
  try {
    if (req.url === "/") { res.writeHead(200, { "content-type": "text/html" }); return res.end(PAGE); }
    if (req.url.startsWith("/img/")) {
      const u = new URL(req.url, "http://x");
      const dir = path.join(LIB, safeName(decodeURIComponent(u.pathname.slice(5))));
      const f = path.resolve(dir, u.searchParams.get("f") || "");
      if (!f.startsWith(dir + path.sep) || !IMG.has(path.extname(f).toLowerCase()) || !fs.existsSync(f)) return send(404, { error: "no image" });
      const t = { ".png": "image/png", ".webp": "image/webp" }[path.extname(f).toLowerCase()] || "image/jpeg";
      res.writeHead(200, { "content-type": t }); return fs.createReadStream(f).pipe(res);
    }
    if (req.url === "/api/state") return send(200, { cfg: loadCfg(), stream: streamDir(), lib: LIB, packs: await packs() });
    if (req.method !== "POST") return send(404, { error: "not found" });
    const b = await body(req);
    switch (req.url) {
      case "/api/game": {
        if (!fs.existsSync(path.join(b.dir, "vicemods"))) throw new Error("No vicemods folder there. Pick the game folder Vice Mods installs into.");
        saveCfg({ ...loadCfg(), gameDir: b.dir }); return send(200, { ok: true });
      }
      case "/api/import": {
        const p = String(b.path || "").trim().replace(/^"|"$/g, "");
        if (/^https:\/\//i.test(p)) await importUrl(p);
        else if (p.toLowerCase().endsWith(".zip")) await importZip(p, path.basename(p, ".zip"));
        else if (fs.existsSync(p) && fs.statSync(p).isDirectory()) await importFolder(p, path.basename(p));
        else throw new Error("Give a .zip file, a folder, or an https link to a .zip");
        return send(200, { ok: true });
      }
      case "/api/image": {
        const dir = path.join(LIB, safeName(b.name));
        if (!fs.existsSync(dir)) throw new Error("No such pack");
        const src = String(b.path || "").trim().replace(/^"|"$/g, "");
        let ext = path.extname(src.split("?")[0]).toLowerCase();
        if (!IMG.has(ext)) throw new Error("Use a .png, .jpg or .webp image");
        if (ext === ".jpeg") ext = ".jpg";
        for (const f of await fsp.readdir(dir)) if (f.startsWith("cover.")) await fsp.rm(path.join(dir, f));
        const dest = path.join(dir, "cover" + ext);
        if (/^https:\/\//i.test(src)) {
          const r = await fetch(src); if (!r.ok) throw new Error("Image download failed: HTTP " + r.status);
          await pipeline(Readable.fromWeb(r.body), fs.createWriteStream(dest));
        } else await fsp.copyFile(src, dest);
        return send(200, { ok: true });
      }
      case "/api/install": return send(200, { ok: true, files: await install(b.name) });
      case "/api/uninstall": await uninstall(b.name); return send(200, { ok: true });
      case "/api/remove": await remove(b.name); return send(200, { ok: true });
    }
    send(404, { error: "not found" });
  } catch (e) { send(400, { error: e.message }); }
}).listen(PORT, "127.0.0.1", () => {
  const url = `http://localhost:${PORT}`;
  console.log("Addon Car Library running at " + url + "  (Ctrl+C to stop)");
  if (process.platform === "win32" && !process.argv.includes("--no-open")) execFile("cmd", ["/c", "start", "", url]);
});

const PAGE = `<!doctype html><html><head><meta charset="utf-8"><title>Car Library</title>
<meta name="viewport" content="width=device-width,initial-scale=1">
<style>
:root{--bg:#0b0c0e;--panel:#131418;--raise:#1a1c21;--line:#24262d;--text:#ecedf0;--dim:#8a8d96;--accent:#4d8dff;--ok:#3ecf8e;--warn:#e8a33d}
*{box-sizing:border-box}html,body{margin:0}body{font:14px/1.5 system-ui,"Segoe UI",sans-serif;background:var(--bg);color:var(--text)}
button,input{font:inherit;color:inherit}
.top{position:sticky;top:0;z-index:2;background:rgba(11,12,14,.92);backdrop-filter:blur(8px);border-bottom:1px solid var(--line)}
.bar{max-width:1240px;margin:auto;padding:14px 28px;display:flex;gap:14px;align-items:center}
.logo{font-weight:600;letter-spacing:.14em;font-size:13px;white-space:nowrap}.logo span{color:var(--accent)}
.search{flex:1;position:relative}.search input{width:100%;background:var(--panel);border:1px solid var(--line);border-radius:10px;padding:10px 14px 10px 36px;outline:none}
.search input:focus,.field input:focus{border-color:var(--accent)}.search svg{position:absolute;left:12px;top:50%;transform:translateY(-50%);opacity:.5}
.btn{background:var(--raise);border:1px solid var(--line);border-radius:9px;padding:8px 14px;cursor:pointer;white-space:nowrap}
.btn:hover{border-color:#3a3d46}.btn.primary{background:var(--accent);border-color:var(--accent);color:#fff}.btn.primary:hover{filter:brightness(1.1)}
.btn.ghost{background:transparent}.btn.sm{padding:5px 10px;font-size:12px}
.tabs{max-width:1240px;margin:auto;padding:0 28px 12px;display:flex;gap:6px;overflow-x:auto}
.tab{background:transparent;border:1px solid transparent;border-radius:99px;padding:5px 14px;color:var(--dim);cursor:pointer;white-space:nowrap}
.tab:hover{color:var(--text)}.tab.on{background:var(--raise);border-color:var(--line);color:var(--text)}.tab b{font-weight:500;color:var(--dim);margin-left:6px;font-size:12px}
main{max-width:1240px;margin:auto;padding:22px 28px 60px}
.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(260px,1fr));gap:16px}
.card{background:var(--panel);border:1px solid var(--line);border-radius:14px;overflow:hidden;display:flex;flex-direction:column}
.card:hover{border-color:#30333b}
.pic{aspect-ratio:16/9;background:var(--raise);display:grid;place-items:center;color:#3a3d46;position:relative}
.pic img{width:100%;height:100%;object-fit:cover;display:block}
.pic .set{position:absolute;right:8px;bottom:8px;opacity:0;transition:opacity .15s}.card:hover .pic .set{opacity:1}
.badge{position:absolute;left:10px;top:10px;font-size:11px;padding:2px 8px;border-radius:99px;background:rgba(11,12,14,.75);color:var(--ok)}
.info{padding:14px 16px 16px;display:flex;flex-direction:column;gap:6px;flex:1}
.brand{font-size:11px;letter-spacing:.12em;color:var(--dim);text-transform:uppercase}
.name{font-weight:600;font-size:15px;margin:0}
.meta{font-size:12px;color:var(--dim)}.warn{font-size:12px;color:var(--warn)}
.chips{display:flex;flex-wrap:wrap;gap:5px}.chip{font-size:11px;padding:1px 8px;border-radius:6px;background:var(--raise);color:var(--dim);font-family:ui-monospace,Consolas,monospace}
.actions{display:flex;gap:8px;margin-top:auto;padding-top:8px}
.empty{grid-column:1/-1;text-align:center;color:var(--dim);padding:80px 0}
dialog{background:var(--panel);color:var(--text);border:1px solid var(--line);border-radius:14px;padding:22px;width:min(560px,92vw)}
dialog::backdrop{background:rgba(0,0,0,.6)}dialog h2{margin:0 0 4px;font-size:16px}
.field{display:flex;flex-direction:column;gap:6px;margin:14px 0}.field label{font-size:12px;color:var(--dim)}
.field input{background:var(--bg);border:1px solid var(--line);border-radius:9px;padding:10px 12px;outline:none}
.hint{font-size:12px;color:var(--dim)}.row{display:flex;gap:8px;justify-content:flex-end;margin-top:16px}
#toast{position:fixed;bottom:22px;left:50%;transform:translateX(-50%) translateY(20px);opacity:0;background:var(--raise);border:1px solid var(--line);padding:10px 16px;border-radius:10px;transition:.2s;pointer-events:none}
@media(max-width:640px){.bar{flex-wrap:wrap;padding:12px 16px}.search{order:3;flex-basis:100%}.logo{margin-right:auto}.tabs,main{padding-left:16px;padding-right:16px}}
#toast.show{opacity:1;transform:translateX(-50%)}
</style></head><body>
<div class="top"><div class="bar">
<div class="logo">CAR <span>LIBRARY</span></div>
<div class="search"><svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5"><circle cx="11" cy="11" r="7"/><path d="m20 20-3.5-3.5"/></svg><input id="q" placeholder="Search cars and models"></div>
<button class="btn ghost" onclick="openSettings()">Game folder</button>
<button class="btn primary" onclick="$('add').showModal()">Add car</button>
</div><div class="tabs" id="tabs"></div></div>
<main><div class="grid" id="grid"></div></main>

<dialog id="add"><h2>Add a car</h2><div class="hint">A .zip, a folder, or a direct https link to a .zip. Only GTA VI files (.zft, .ztd) get installed. GTA V cars (.yft, .ytd) won't load.</div>
<div class="field"><label>Path or link</label><input id="src" placeholder="C:\\Downloads\\bmw_m3.zip"></div>
<div class="row"><button class="btn ghost" onclick="$('add').close()">Cancel</button><button class="btn primary" onclick="add()">Add</button></div></dialog>

<dialog id="img"><h2>Car picture</h2><div class="hint">A .png or .jpg file path, or an https link to one. It's shown here and on the in-game F9 overlay.</div>
<div class="field"><label>Image</label><input id="imgsrc" placeholder="C:\\Pictures\\m3.jpg"></div>
<div class="row"><button class="btn ghost" onclick="$('img').close()">Cancel</button><button class="btn primary" onclick="setImg()">Save</button></div></dialog>

<dialog id="settings"><h2>Game folder</h2><div class="hint">The folder Vice Mods installs into: it contains a <b>vicemods</b> folder.</div>
<div class="field"><label>Folder</label><input id="game" placeholder="D:\\Games\\GTA VI"></div>
<div class="hint" id="where"></div>
<div class="row"><button class="btn ghost" onclick="$('settings').close()">Cancel</button><button class="btn primary" onclick="setGame()">Save</button></div></dialog>
<div id="toast"></div>
<script>
let state={packs:[]},tab="all",imgFor="";
const $=id=>document.getElementById(id);
const toast=t=>{const e=$("toast");e.textContent=t;e.classList.add("show");clearTimeout(toast.t);toast.t=setTimeout(()=>e.classList.remove("show"),3200)};
async function api(u,b){const r=await fetch(u,{method:b?"POST":"GET",headers:{"content-type":"application/json"},body:b&&JSON.stringify(b)});const j=await r.json();if(j.error)throw new Error(j.error);return j}
const esc=s=>String(s).replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
const mb=n=>n<1048576?(n/1024).toFixed(0)+" KB":(n/1048576).toFixed(1)+" MB";
const cap=s=>s[0].toUpperCase()+s.slice(1);
const CAR='<svg width="54" height="54" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.2"><path d="M3 13l2-5a2 2 0 0 1 2-1h10a2 2 0 0 1 2 1l2 5v4h-2"/><path d="M3 17v-4h18"/><circle cx="7" cy="17" r="2"/><circle cx="17" cy="17" r="2"/><path d="M9 17h6"/></svg>';
function drawTabs(){const n={all:state.packs.length};state.packs.forEach(p=>n[p.brand]=(n[p.brand]||0)+1);
const keys=["all",...Object.keys(n).filter(k=>k!=="all").sort((a,b)=>a==="other"?1:b==="other"?-1:a.localeCompare(b))];
if(!n[tab])tab="all";
$("tabs").innerHTML=keys.map(k=>'<button class="tab'+(k===tab?' on':'')+'" data-k="'+k+'">'+(k==="all"?"All":k==="bmw"?"BMW":cap(k))+'<b>'+n[k]+'</b></button>').join("");
$("tabs").querySelectorAll(".tab").forEach(b=>b.onclick=()=>{tab=b.dataset.k;drawTabs();draw()})}
function draw(){const q=$("q").value.trim().toLowerCase();
const list=state.packs.filter(p=>(tab==="all"||p.brand===tab)&&(!q||(p.name+" "+p.models.join(" ")).toLowerCase().includes(q)));
$("grid").innerHTML=list.map(p=>{const n=esc(p.name);return '<div class="card"><div class="pic">'+(p.image?'<img src="'+esc(p.image)+'" alt="">':CAR)
+(p.installed?'<span class="badge">Installed</span>':'')+'<button class="btn sm set" data-a="img" data-n="'+n+'">'+(p.image?"Change picture":"Add picture")+'</button></div>'
+'<div class="info"><div class="brand">'+(p.brand==="other"?"&nbsp;":esc(p.brand))+'</div><h3 class="name">'+n+'</h3>'
+'<div class="chips">'+(p.models.map(m=>'<span class="chip">'+esc(m)+'</span>').join("")||'<span class="meta">No GTA VI models found</span>')+'</div>'
+'<div class="meta">'+mb(p.size)+' · '+p.good+' GTA VI files</div>'+(p.gta5?'<div class="warn">'+p.gta5+' GTA V file(s) won\\'t load</div>':'')
+'<div class="actions">'+(p.installed?'<button class="btn" data-a="uninstall" data-n="'+n+'">Uninstall</button>':'<button class="btn primary" data-a="install" data-n="'+n+'">Install</button>')
+'<button class="btn ghost" data-a="remove" data-n="'+n+'">Delete</button></div></div></div>'}).join("")
||'<div class="empty">'+(state.packs.length?"No cars match.":"Your library is empty.<br><br><button class=\\"btn primary\\" onclick=\\"$(\\'add\\').showModal()\\">Add your first car</button>")+'</div>';}
$("grid").onclick=e=>{const b=e.target.closest("[data-a]");if(!b)return;const a=b.dataset.a,n=b.dataset.n;
if(a==="img"){imgFor=n;$("imgsrc").value="";$("img").showModal();return}
if(a==="remove"&&!confirm("Delete "+n+" from your library?"))return;act(a,n)};
async function load(){state=await api("/api/state");$("game").value=state.cfg.gameDir||"";$("where").textContent=state.stream?"Cars install to: "+state.stream:"";drawTabs();draw();if(!state.cfg.gameDir)openSettings()}
function openSettings(){$("settings").showModal()}
async function setGame(){try{await api("/api/game",{dir:$("game").value.trim()});$("settings").close();toast("Game folder saved");load()}catch(e){toast(e.message)}}
async function add(){toast("Adding...");try{await api("/api/import",{path:$("src").value});$("src").value="";$("add").close();toast("Added");load()}catch(e){toast(e.message)}}
async function setImg(){try{await api("/api/image",{name:imgFor,path:$("imgsrc").value});$("img").close();toast("Picture saved. Install again to update the game.");load()}catch(e){toast(e.message)}}
async function act(a,name){try{const r=await api("/api/"+a,{name});toast({install:"Installed",uninstall:"Uninstalled",remove:"Deleted"}[a]+(a!=="remove"?". Restart the game to apply.":""));load()}catch(e){toast(e.message)}}
$("q").oninput=draw;load();
</script></body></html>`;
