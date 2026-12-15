// Keepsake backend: email/password accounts + per-user encrypted blob storage on R2.
// The server never sees your password or your files' contents: the app derives an
// "authKey" from your password for login, and encrypts every file before upload.

const enc = new TextEncoder();
const hex = (buf) => [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, "0")).join("");
const sha256 = async (s) => hex(await crypto.subtle.digest("SHA-256", typeof s === "string" ? enc.encode(s) : s));
const NAME_RE = /^[A-Za-z0-9._-]{1,128}$/;
const TOKEN_TTL = 365 * 24 * 3600;

class HttpError extends Error {
  constructor(status, message) { super(message); this.status = status; }
}

const json = (obj, status = 200) =>
  new Response(JSON.stringify(obj), { status, headers: { "content-type": "application/json" } });

function safeEqual(a, b) {
  if (a.length !== b.length) return false;
  let r = 0;
  for (let i = 0; i < a.length; i++) r |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return r === 0;
}

async function hmac(secret, msg) {
  const key = await crypto.subtle.importKey("raw", enc.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return hex(await crypto.subtle.sign("HMAC", key, enc.encode(msg)));
}

async function makeToken(env, uid) {
  const exp = Math.floor(Date.now() / 1000) + TOKEN_TTL;
  return `${uid}.${exp}.${await hmac(env.TOKEN_SECRET, `${uid}.${exp}`)}`;
}

async function checkToken(env, req) {
  const m = /^Bearer (.+)$/.exec(req.headers.get("authorization") || "");
  if (!m) throw new HttpError(401, "Not signed in");
  const [uid, exp, sig] = m[1].split(".");
  if (!uid || !exp || !sig) throw new HttpError(401, "Bad token");
  if (!safeEqual(sig, await hmac(env.TOKEN_SECRET, `${uid}.${exp}`))) throw new HttpError(401, "Bad token");
  if (Number(exp) < Date.now() / 1000) throw new HttpError(401, "Session expired, sign in again");
  return uid;
}

async function readBody(req) {
  try { return await req.json(); } catch { throw new HttpError(400, "Invalid JSON"); }
}

function requireFields(b, ...names) {
  for (const n of names) if (typeof b[n] !== "string" || !b[n]) throw new HttpError(400, `Missing ${n}`);
}


// ---- App updates: public downloads + uploads from this repo's GitHub Actions (OIDC, no secrets) ----
const APP_FILE_RE = /^[A-Za-z0-9._-]{1,64}$/;
const UPLOAD_REPO = "Jamstand/just-be-making-stuff";
const OIDC_ISSUER = "https://token.actions.githubusercontent.com";

function b64urlToBytes(s) {
  s = s.replace(/-/g, "+").replace(/_/g, "/");
  while (s.length % 4) s += "=";
  return Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
}

async function verifyGithubOIDC(req) {
  const m = /^Bearer (.+)$/.exec(req.headers.get("authorization") || "");
  if (!m) throw new HttpError(401, "Missing token");
  const [h, p, sig] = m[1].split(".");
  if (!h || !p || !sig) throw new HttpError(401, "Bad token");
  let header, claims;
  try {
    header = JSON.parse(new TextDecoder().decode(b64urlToBytes(h)));
    claims = JSON.parse(new TextDecoder().decode(b64urlToBytes(p)));
  } catch { throw new HttpError(401, "Bad token"); }
  if (header.alg !== "RS256") throw new HttpError(401, "Bad token");
  const jwks = await (await fetch(`${OIDC_ISSUER}/.well-known/jwks`)).json();
  const jwk = jwks.keys.find((k) => k.kid === header.kid);
  if (!jwk) throw new HttpError(401, "Unknown key");
  const key = await crypto.subtle.importKey("jwk", jwk, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["verify"]);
  const ok = await crypto.subtle.verify("RSASSA-PKCS1-v1_5", key, b64urlToBytes(sig), enc.encode(`${h}.${p}`));
  const now = Date.now() / 1000;
  if (!ok || claims.iss !== OIDC_ISSUER || claims.aud !== "keepsake" || claims.repository !== UPLOAD_REPO || !(claims.exp > now)) {
    throw new HttpError(403, "Upload not allowed");
  }
}

const APP_TYPES = { ipa: "application/octet-stream", json: "application/json", png: "image/png" };

async function handle(req, env) {
  if (!env.TOKEN_SECRET || !env.INVITE_CODE) throw new HttpError(500, "Server not configured: set TOKEN_SECRET and INVITE_CODE");
  const url = new URL(req.url);
  const path = url.pathname;

  if (path === "/" && req.method === "GET") return json({ ok: true, app: "keepsake" });

  if (path === "/signup" && req.method === "POST") {
    const b = await readBody(req);
    requireFields(b, "email", "authKey", "invite", "wrappedKey");
    if (!safeEqual(b.invite, env.INVITE_CODE)) throw new HttpError(403, "Wrong invite code");
    const uid = await sha256("uid:" + b.email.trim().toLowerCase());
    const userKey = `users/${uid}.json`;
    if (await env.BUCKET.head(userKey)) throw new HttpError(409, "An account with this email already exists");
    const salt = hex(crypto.getRandomValues(new Uint8Array(16)));
    const record = { salt, hash: await sha256(salt + b.authKey), wrappedKey: b.wrappedKey, created: Date.now() };
    await env.BUCKET.put(userKey, JSON.stringify(record));
    return json({ token: await makeToken(env, uid), wrappedKey: b.wrappedKey });
  }

  if (path === "/login" && req.method === "POST") {
    const b = await readBody(req);
    requireFields(b, "email", "authKey");
    const uid = await sha256("uid:" + b.email.trim().toLowerCase());
    const obj = await env.BUCKET.get(`users/${uid}.json`);
    const record = obj ? await obj.json() : null;
    const ok = record && safeEqual(await sha256(record.salt + b.authKey), record.hash);
    if (!ok) throw new HttpError(401, "Wrong email or password");
    return json({ token: await makeToken(env, uid), wrappedKey: record.wrappedKey });
  }


  const am = /^\/app\/(.+)$/.exec(path);
  if (am) {
    const file = decodeURIComponent(am[1]);
    if (!APP_FILE_RE.test(file)) throw new HttpError(400, "Bad file name");
    if (req.method === "GET" || req.method === "HEAD") {
      const obj = await env.BUCKET.get(`app/${file}`);
      if (!obj) throw new HttpError(404, "Not found");
      const ext = file.split(".").pop();
      return new Response(req.method === "HEAD" ? null : obj.body, { headers: {
        "content-type": APP_TYPES[ext] || "application/octet-stream",
        "content-length": String(obj.size),
        "cache-control": "no-cache",
        ...(ext === "ipa" ? { "content-disposition": `attachment; filename="${file}"` } : {}),
      } });
    }
    if (req.method === "PUT") {
      await verifyGithubOIDC(req);
      await env.BUCKET.put(`app/${file}`, req.body);
      return json({ ok: true });
    }
  }

  const om = /^\/o\/(.+)$/.exec(path);
  if (om) {
    const uid = await checkToken(env, req);
    const name = decodeURIComponent(om[1]);
    if (!NAME_RE.test(name)) throw new HttpError(400, "Bad object name");
    const key = `u/${uid}/${name}`;
    if (req.method === "PUT") {
      if (!req.body) throw new HttpError(400, "Empty body");
      await env.BUCKET.put(key, req.body);
      return json({ ok: true });
    }
    if (req.method === "GET") {
      const obj = await env.BUCKET.get(key);
      if (!obj) throw new HttpError(404, "Not found");
      return new Response(obj.body, { headers: { "content-type": "application/octet-stream" } });
    }
    if (req.method === "DELETE") {
      await env.BUCKET.delete(key);
      return json({ ok: true });
    }
  }

  throw new HttpError(404, "Not found");
}

export default {
  async fetch(req, env) {
    try {
      return await handle(req, env);
    } catch (e) {
      return json({ error: e.message || "Server error" }, e.status || 500);
    }
  },
};
