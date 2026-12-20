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
    list.push({ name: e.name, models, good: good.length, gta5: bad.length, size,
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

const PAGE = `<!doctype html><html><head><meta charset="utf-8"><title>Addon Car Library</title>
<style>
:root{--bg:#0e0f13;--card:#171920;--line:#262934;--text:#e8e9ee;--dim:#8b8fa0;--accent:#ff4f8b;--ok:#3ecf8e;--warn:#f5a524}
*{box-sizing:border-box}body{margin:0;font:14px/1.45 system-ui,Segoe UI,sans-serif;background:var(--bg);color:var(--text)}
header{display:flex;gap:16px;align-items:center;padding:18px 28px;border-bottom:1px solid var(--line);position:sticky;top:0;background:var(--bg)}
h1{font-size:18px;margin:0;letter-spacing:.02em}h1 b{color:var(--accent)}
input{background:var(--card);border:1px solid var(--line);color:var(--text);padding:9px 12px;border-radius:8px;flex:1;font:inherit}
button{background:var(--card);border:1px solid var(--line);color:var(--text);padding:8px 14px;border-radius:8px;cursor:pointer;font:inherit}
button:hover{border-color:var(--dim)}button.primary{background:var(--accent);border-color:var(--accent);color:#fff}
main{padding:24px 28px;max-width:1200px;margin:auto}.row{display:flex;gap:10px;margin-bottom:14px}
.muted{color:var(--dim);font-size:12px}.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(270px,1fr));gap:14px;margin-top:18px}
.card{background:var(--card);border:1px solid var(--line);border-radius:12px;padding:16px;display:flex;flex-direction:column;gap:8px}
.card h3{margin:0;font-size:15px}.tags{display:flex;flex-wrap:wrap;gap:6px}.tag{font-size:11px;padding:2px 8px;border-radius:99px;background:#22252f;color:var(--dim)}
.on{color:var(--ok)}.warn{color:var(--warn)}.actions{display:flex;gap:8px;margin-top:auto}
#toast{position:fixed;bottom:20px;right:20px;background:var(--card);border:1px solid var(--line);padding:10px 14px;border-radius:8px;display:none}
</style></head><body>
<header><h1>Addon Car <b>Library</b></h1><input id="q" placeholder="Search packs or models (bmw, supra, gtr...)"></header>
<main>
<div class="row"><input id="game" placeholder="Game folder (the one with the vicemods folder), e.g. D:\\Games\\GTA VI"><button onclick="setGame()">Save</button></div>
<div class="muted" id="where"></div>
<div class="row" style="margin-top:14px"><input id="src" placeholder="Add a car: path to a .zip or folder, or a direct https link to a .zip"><button class="primary" onclick="add()">Add to library</button></div>
<div class="muted">Only GTA VI files (.zft, .ztd...) are installed. GTA V cars from gta5-mods.com (.yft, .ytd) are flagged and won't load.</div>
<div class="grid" id="grid"></div>
</main><div id="toast"></div>
<script>
let state={packs:[]};
const $=id=>document.getElementById(id);
const toast=(t)=>{$("toast").textContent=t;$("toast").style.display="block";clearTimeout(toast.t);toast.t=setTimeout(()=>$("toast").style.display="none",3500)};
async function api(u,b){const r=await fetch(u,{method:b?"POST":"GET",headers:{"content-type":"application/json"},body:b&&JSON.stringify(b)});const j=await r.json();if(j.error)throw new Error(j.error);return j}
const esc=s=>String(s).replace(/[&<>"]/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;"}[c]));
const mb=n=>(n/1048576).toFixed(1)+" MB";
function draw(){const q=$("q").value.toLowerCase();
$("grid").innerHTML=state.packs.filter(p=>!q||(p.name+" "+p.models.join(" ")).toLowerCase().includes(q)).map(p=>\`
<div class="card"><h3>\${esc(p.name)}</h3>
<div class="muted">\${mb(p.size)} · \${p.good} GTA VI files \${p.installed?'· <span class="on">installed</span>':''}</div>
<div class="tags">\${p.models.map(m=>'<span class="tag">'+esc(m)+'</span>').join("")||'<span class="muted">no models found</span>'}</div>
\${p.gta5?'<div class="warn">'+p.gta5+' GTA V file(s): these will not load</div>':''}
<div class="actions">\${p.installed?'<button onclick="act(\\'uninstall\\',\\''+esc(p.name)+'\\')">Uninstall</button>':'<button class="primary" onclick="act(\\'install\\',\\''+esc(p.name)+'\\')">Install</button>'}
<button onclick="if(confirm('Delete from library?'))act('remove','\${esc(p.name)}')">Delete</button></div></div>\`).join("")||'<div class="muted">Library is empty. Add a pack above.</div>'}
async function load(){state=await api("/api/state");$("game").value=state.cfg.gameDir||"";$("where").textContent="Library: "+state.lib+(state.stream?"  ·  Installs to: "+state.stream:"");draw()}
async function setGame(){try{await api("/api/game",{dir:$("game").value.trim()});toast("Game folder saved");load()}catch(e){toast(e.message)}}
async function add(){toast("Adding...");try{await api("/api/import",{path:$("src").value});$("src").value="";toast("Added");load()}catch(e){toast(e.message)}}
async function act(a,name){try{const r=await api("/api/"+a,{name});toast(a+(r.files?" ("+r.files+" files)":"")+" done. Restart the game to load changes.");load()}catch(e){toast(e.message)}}
$("q").oninput=draw;load();
</script></body></html>`;
