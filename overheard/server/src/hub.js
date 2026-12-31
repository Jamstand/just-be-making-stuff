const SECOND = 1000;
const MINUTE = 60 * SECOND;
const HOUR = 60 * MINUTE;

export const POLL_WATCHED = 10 * SECOND; // someone has the app open
export const POLL_IDLE = MINUTE;
const WATCH_WINDOW = 2 * MINUTE;
export const KEEP_SONG = 24 * HOUR; // Spotify content may not be stored indefinitely
// A reading older than this is no longer proof that the song is still playing.
const FRESH = { spotify: POLL_IDLE + 30 * SECOND, apple: 45 * SECOND };
const MAX_GROUP = 12;
const CODE_ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

class HttpError extends Error {
  constructor(status, code, message) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

const json = (body, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json', 'cache-control': 'no-store' },
  });

function randomString(length, alphabet) {
  // Rejection sampling keeps every character equally likely.
  const limit = 256 - (256 % alphabet.length);
  let out = '';
  while (out.length < length) {
    for (const byte of crypto.getRandomValues(new Uint8Array(length * 2))) {
      if (byte < limit && out.length < length) out += alphabet[byte % alphabet.length];
    }
  }
  return out;
}

const secret = () =>
  randomString(43, 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789');

async function sha256(text) {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

function text(value, max) {
  return typeof value === 'string' ? value.trim().slice(0, max) : '';
}

function webURL(value) {
  try {
    const url = new URL(value);
    return url.protocol === 'https:' && value.length <= 600 ? url.href : null;
  } catch {
    return null;
  }
}

function millis(value) {
  return Number.isFinite(value) && value >= 0 ? Math.min(Math.round(value), 24 * HOUR) : 0;
}

export class Hub {
  constructor({ sql, setAlarm, fetch, env, now = Date.now }) {
    this.sql = sql;
    this.setAlarm = setAlarm;
    this.fetch = fetch;
    this.env = env;
    this.now = now;
    this.accounts = env.SPOTIFY_ACCOUNTS_URL || 'https://accounts.spotify.com';
    this.api = env.SPOTIFY_API_URL || 'https://api.spotify.com';
    this.watchedAt = 0;
    this.backoffUntil = 0;
    this.polling = null;
    this.attempts = new Map();
    this.migrate();
  }

  migrate() {
    this.sql(`CREATE TABLE IF NOT EXISTS groups (id TEXT PRIMARY KEY, code TEXT NOT NULL UNIQUE)`);
    this.sql(`CREATE TABLE IF NOT EXISTS users (
      id TEXT PRIMARY KEY, token_hash TEXT NOT NULL UNIQUE, name TEXT NOT NULL,
      group_id TEXT NOT NULL, source TEXT, paused INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL)`);
    this.sql(`CREATE TABLE IF NOT EXISTS spotify (
      user_id TEXT PRIMARY KEY, access TEXT NOT NULL, refresh TEXT NOT NULL,
      expires_at INTEGER NOT NULL, problem TEXT, polled_at INTEGER NOT NULL DEFAULT 0)`);
    this.sql(`CREATE TABLE IF NOT EXISTS songs (
      user_id TEXT PRIMARY KEY, title TEXT NOT NULL, artist TEXT NOT NULL, artwork TEXT, url TEXT,
      duration INTEGER NOT NULL, position INTEGER NOT NULL, playing INTEGER NOT NULL,
      observed_at INTEGER NOT NULL, heard_at INTEGER NOT NULL)`);
    this.sql(`CREATE TABLE IF NOT EXISTS logins (
      state TEXT PRIMARY KEY, user_id TEXT NOT NULL, redirect_uri TEXT NOT NULL, expires_at INTEGER NOT NULL)`);
  }

  async handle(request) {
    try {
      return await this.route(request);
    } catch (error) {
      if (error instanceof HttpError) {
        return json({ error: error.code, message: error.message }, error.status);
      }
      console.error('Unexpected error', error?.stack || error);
      return json({ error: 'server', message: 'Something went wrong on the server.' }, 500);
    }
  }

  async route(request) {
    const url = new URL(request.url);
    const key = `${request.method} ${url.pathname}`;
    const ip = request.headers.get('cf-connecting-ip') || 'local';

    if (key === 'GET /') return json({ ok: true, app: 'overheard' });
    if (key === 'GET /spotify/callback') return this.spotifyCallback(url);
    if (key === 'POST /v1/join') return this.join(await this.body(request), ip);

    const user = await this.authenticate(request);
    switch (key) {
      case 'GET /v1/feed': return this.feed(user, url.searchParams.get('watch') === '1');
      case 'POST /v1/pause': return this.pause(user, await this.body(request));
      case 'POST /v1/spotify/start': return this.spotifyStart(user, url.origin);
      case 'POST /v1/spotify/finish': return this.spotifyFinish(user, await this.body(request));
      case 'POST /v1/apple': return this.useApple(user);
      case 'POST /v1/apple/song': return this.appleSong(user, await this.body(request));
      case 'DELETE /v1/source': return this.disconnect(user);
      case 'DELETE /v1/me': return this.deleteUser(user);
      default: throw new HttpError(404, 'not_found', 'There is nothing at this address.');
    }
  }

  async body(request) {
    const raw = await request.text();
    if (raw.length > 8192) throw new HttpError(413, 'too_large', 'That request is too large.');
    try {
      const parsed = JSON.parse(raw || '{}');
      if (parsed && typeof parsed === 'object') return parsed;
    } catch { /* reported below */ }
    throw new HttpError(400, 'bad_json', 'That request could not be read.');
  }

  async authenticate(request) {
    const token = (request.headers.get('authorization') || '').replace(/^Bearer /, '');
    const [user] = token
      ? this.sql('SELECT * FROM users WHERE token_hash = ?', await sha256(token))
      : [];
    if (!user) throw new HttpError(401, 'signed_out', 'You are no longer in this group.');
    return user;
  }

  // --- Groups -------------------------------------------------------------

  limit(ip, max) {
    const now = this.now();
    if (this.attempts.size > 5000) this.attempts.clear();
    const recent = (this.attempts.get(ip) || []).filter((at) => at > now - 10 * MINUTE);
    if (recent.length >= max) {
      throw new HttpError(429, 'slow_down', 'Too many tries. Wait a few minutes and try again.');
    }
    this.attempts.set(ip, [...recent, now]);
  }

  async join(body, ip) {
    this.limit(ip, 20);
    const name = text(body.name, 24);
    if (!name) throw new HttpError(400, 'name', 'Enter your name.');

    const token = secret();
    const hash = await sha256(token);
    const id = secret();
    // No awaits from here on, so the size check and the insert can't interleave.
    let group;
    if (body.code !== undefined) {
      const code = text(body.code, 32).toUpperCase().replace(/[^A-Z0-9]/g, '');
      [group] = this.sql('SELECT * FROM groups WHERE code = ?', code);
      if (!group) throw new HttpError(404, 'code', 'No group has that code. Check it and try again.');
      const [{ n }] = this.sql('SELECT COUNT(*) AS n FROM users WHERE group_id = ?', group.id);
      if (n >= MAX_GROUP) throw new HttpError(409, 'full', `This group is full (${MAX_GROUP} people).`);
    } else {
      group = { id: secret(), code: randomString(8, CODE_ALPHABET) };
      this.sql('INSERT INTO groups (id, code) VALUES (?, ?)', group.id, group.code);
    }
    this.sql('INSERT INTO users (id, token_hash, name, group_id, created_at) VALUES (?, ?, ?, ?, ?)',
      id, hash, name, group.id, this.now());
    return json({ token, id }, 201);
  }

  deleteUser(user) {
    for (const table of ['songs', 'spotify', 'logins']) {
      this.sql(`DELETE FROM ${table} WHERE user_id = ?`, user.id);
    }
    this.sql('DELETE FROM users WHERE id = ?', user.id);
    this.sql('DELETE FROM groups WHERE id = ? AND NOT EXISTS (SELECT 1 FROM users WHERE group_id = ?)',
      user.group_id, user.group_id);
    return json({ ok: true });
  }

  async feed(user, watching) {
    const now = this.now();
    if (watching) this.watchedAt = now;
    await this.poll(POLL_WATCHED);
    this.schedule();

    const at = this.now();
    this.sql('DELETE FROM songs WHERE heard_at < ?', at - KEEP_SONG);
    const [group] = this.sql('SELECT code FROM groups WHERE id = ?', user.group_id);
    if (!group) throw new HttpError(401, 'signed_out', 'You are no longer in this group.');
    const rows = this.sql(`SELECT u.id, u.name, u.source, u.paused, p.problem,
        s.title, s.artist, s.artwork, s.url, s.duration, s.position, s.playing, s.observed_at, s.heard_at
      FROM users u LEFT JOIN songs s ON s.user_id = u.id LEFT JOIN spotify p ON p.user_id = u.id
      WHERE u.group_id = ? ORDER BY u.created_at, u.id`, user.group_id);
    return json({ code: group.code, people: rows.map((row) => this.person(row, user.id, at)) });
  }

  person(row, viewer, now) {
    const person = {
      id: row.id,
      name: row.name,
      me: row.id === viewer,
      source: row.source,
      paused: !!row.paused,
      problem: row.id === viewer ? row.problem : null,
      song: null,
    };
    if (row.title === null || row.paused) return person;
    // Ages instead of clock times: the phone's clock may not match ours.
    const age = now - row.observed_at;
    const position = row.position + age;
    // Allow a little slack past the end; the next song is probably starting.
    const running = !row.duration || position < row.duration + 15 * SECOND;
    const live = !!row.playing && age < FRESH[row.source] && running;
    person.song = {
      title: row.title,
      artist: row.artist,
      artwork: row.artwork,
      url: row.url,
      duration: row.duration,
      position: row.duration ? Math.min(position, row.duration) : position,
      live,
      heardAgo: now - row.heard_at,
    };
    return person;
  }

  pause(user, body) {
    if (typeof body.paused !== 'boolean') throw new HttpError(400, 'paused', 'Choose on or off.');
    this.sql('UPDATE users SET paused = ? WHERE id = ?', body.paused ? 1 : 0, user.id);
    if (body.paused) this.sql('DELETE FROM songs WHERE user_id = ?', user.id);
    else this.schedule();
    return json({ ok: true });
  }

  disconnect(user) {
    this.sql('DELETE FROM songs WHERE user_id = ?', user.id);
    this.sql('DELETE FROM spotify WHERE user_id = ?', user.id);
    this.sql('DELETE FROM logins WHERE user_id = ?', user.id);
    this.sql('UPDATE users SET source = NULL WHERE id = ?', user.id);
    return json({ ok: true });
  }

  /** Saves a reading, unless the person paused or switched service meanwhile. */
  saveSong(userId, source, song) {
    const now = this.now();
    this.sql(`INSERT INTO songs (user_id, title, artist, artwork, url, duration, position, playing, observed_at, heard_at)
      SELECT id, ?, ?, ?, ?, ?, ?, ?, ?, ? FROM users WHERE id = ? AND source = ? AND paused = 0
      ON CONFLICT (user_id) DO UPDATE SET title = excluded.title, artist = excluded.artist,
        artwork = excluded.artwork, url = excluded.url, duration = excluded.duration,
        position = excluded.position, playing = excluded.playing, observed_at = excluded.observed_at,
        heard_at = CASE WHEN excluded.playing = 1 OR songs.title <> excluded.title OR songs.artist <> excluded.artist
          THEN excluded.heard_at ELSE songs.heard_at END`,
    song.title, song.artist, song.artwork, song.url, song.duration, song.position,
    song.playing ? 1 : 0, now, now, userId, source);
  }

  stopSong(userId) {
    this.sql('UPDATE songs SET playing = 0, observed_at = ? WHERE user_id = ?', this.now(), userId);
  }

  // --- Apple Music (reported by the phone while the app is open) ------------

  useApple(user) {
    this.disconnect(user);
    this.sql(`UPDATE users SET source = 'apple' WHERE id = ?`, user.id);
    return json({ ok: true });
  }

  appleSong(user, body) {
    if (user.source !== 'apple') throw new HttpError(409, 'source', 'Apple Music is not connected.');
    const title = text(body.title, 200);
    if (!title) {
      this.stopSong(user.id);
    } else {
      this.saveSong(user.id, 'apple', {
        title,
        artist: text(body.artist, 200),
        artwork: webURL(body.artwork),
        url: webURL(body.url),
        duration: millis(body.duration),
        position: millis(body.position),
        playing: body.playing === true,
      });
    }
    return json({ ok: true });
  }

  // --- Spotify --------------------------------------------------------------

  spotifyStart(user, origin) {
    if (!this.env.SPOTIFY_CLIENT_ID || !this.env.SPOTIFY_CLIENT_SECRET) {
      throw new HttpError(503, 'spotify_setup', 'Spotify is not set up on the server yet.');
    }
    const now = this.now();
    const state = secret();
    const redirect = `${origin}/spotify/callback`;
    this.sql('DELETE FROM logins WHERE expires_at < ? OR user_id = ?', now, user.id);
    this.sql('INSERT INTO logins (state, user_id, redirect_uri, expires_at) VALUES (?, ?, ?, ?)',
      state, user.id, redirect, now + 10 * MINUTE);
    const query = new URLSearchParams({
      client_id: this.env.SPOTIFY_CLIENT_ID,
      response_type: 'code',
      redirect_uri: redirect,
      scope: 'user-read-currently-playing',
      state,
    });
    return json({ url: `${this.accounts}/authorize?${query}` });
  }

  // Only hands the code to the app. The signed-in app then calls /finish, so a
  // login link someone else made can't attach your Spotify to their account.
  spotifyCallback(url) {
    const query = new URLSearchParams();
    for (const key of ['code', 'state', 'error']) {
      if (url.searchParams.has(key)) query.set(key, url.searchParams.get(key));
    }
    return new Response(null, {
      status: 302,
      headers: { location: `overheard://spotify?${query}`, 'cache-control': 'no-store' },
    });
  }

  async spotifyFinish(user, body) {
    const [login] = this.sql('SELECT * FROM logins WHERE state = ? AND user_id = ? AND expires_at > ?',
      text(body.state, 100), user.id, this.now());
    if (!login) throw new HttpError(400, 'login', 'That sign-in expired. Try again.');
    this.sql('DELETE FROM logins WHERE state = ?', login.state);
    const { status, data } = await this.spotifyToken({
      grant_type: 'authorization_code',
      code: text(body.code, 2000),
      redirect_uri: login.redirect_uri,
    });
    if (status !== 200 || !data.refresh_token) {
      throw new HttpError(502, 'login', 'Spotify did not accept the sign-in. Try again.');
    }
    if (!this.sql('SELECT 1 FROM users WHERE id = ?', user.id).length) {
      throw new HttpError(401, 'signed_out', 'You are no longer in this group.');
    }
    this.disconnect(user);
    this.sql(`UPDATE users SET source = 'spotify' WHERE id = ?`, user.id);
    this.sql('INSERT INTO spotify (user_id, access, refresh, expires_at) VALUES (?, ?, ?, ?)',
      user.id, data.access_token, data.refresh_token, this.now() + data.expires_in * SECOND);
    await this.poll(0);
    this.schedule();
    return json({ ok: true });
  }

  async spotifyToken(params) {
    const response = await this.fetch(`${this.accounts}/api/token`, {
      method: 'POST',
      headers: {
        'content-type': 'application/x-www-form-urlencoded',
        authorization: `Basic ${btoa(`${this.env.SPOTIFY_CLIENT_ID}:${this.env.SPOTIFY_CLIENT_SECRET}`)}`,
      },
      body: new URLSearchParams(params).toString(),
      signal: AbortSignal.timeout(8 * SECOND),
    });
    return { status: response.status, data: await response.json().catch(() => ({})) };
  }

  async alarm() {
    // An alarm that throws is retried by Cloudflare a few times and then dropped,
    // which would stop all updates, so always book the next one.
    try {
      await this.poll(0);
    } finally {
      this.schedule();
    }
  }

  schedule() {
    const [{ n }] = this.sql(`SELECT COUNT(*) AS n FROM spotify p JOIN users u ON u.id = p.user_id
      WHERE u.paused = 0 AND p.problem IS NULL`);
    if (!n) return;
    const now = this.now();
    const wait = now - this.watchedAt < WATCH_WINDOW ? POLL_WATCHED : POLL_IDLE;
    this.setAlarm(Math.max(now + wait, this.backoffUntil));
  }

  /** Reads everyone whose last reading is older than `minAge`, sharing a run already under way. */
  poll(minAge) {
    this.polling ??= this.pollAll(minAge).finally(() => { this.polling = null; });
    return this.polling;
  }

  async pollAll(minAge) {
    const now = this.now();
    if (now < this.backoffUntil) return;
    const due = this.sql(`SELECT p.* FROM spotify p JOIN users u ON u.id = p.user_id
      WHERE u.paused = 0 AND p.problem IS NULL AND p.polled_at <= ?`, now - minAge);
    await Promise.all(due.map((account) => this.pollOne(account).catch((error) => {
      console.error('Spotify check failed', error?.message || error);
    })));
  }

  async pollOne(account) {
    this.sql('UPDATE spotify SET polled_at = ? WHERE user_id = ?', this.now(), account.user_id);
    let access = account.access;
    if (account.expires_at < this.now() + MINUTE) access = await this.refresh(account);
    if (!access) return;
    let response = await this.currentlyPlaying(access);
    if (response.status === 401) {
      access = await this.refresh(account);
      if (!access) return;
      response = await this.currentlyPlaying(access);
    }
    // The account may have been disconnected or replaced while we waited.
    if (!this.sql('SELECT 1 FROM spotify WHERE user_id = ? AND access = ?', account.user_id, access).length) return;

    if (response.status === 429) {
      const wait = Number(response.headers.get('retry-after')) || 30;
      this.backoffUntil = this.now() + wait * SECOND;
    } else if (response.status === 403) {
      this.problem(account.user_id, 'not_allowed');
    } else if (response.status === 204) {
      this.stopSong(account.user_id);
    } else if (response.status === 200) {
      const data = await response.json();
      const item = data.item;
      if (!item) return this.stopSong(account.user_id); // an ad, for example
      const images = item.album?.images || item.images || [];
      this.saveSong(account.user_id, 'spotify', {
        title: item.name,
        artist: item.artists?.map((artist) => artist.name).join(', ') || item.show?.name || '',
        artwork: (images.find((image) => image.width && image.width <= 400) || images[0])?.url || null,
        url: item.external_urls?.spotify || null,
        duration: item.duration_ms || 0,
        position: data.progress_ms || 0,
        playing: !!data.is_playing,
      });
    }
  }

  currentlyPlaying(access) {
    return this.fetch(`${this.api}/v1/me/player/currently-playing?additional_types=track,episode`, {
      headers: { authorization: `Bearer ${access}` },
      signal: AbortSignal.timeout(8 * SECOND),
    });
  }

  async refresh(account) {
    const { status, data } = await this.spotifyToken({
      grant_type: 'refresh_token',
      refresh_token: account.refresh,
    });
    if (status === 400 && data.error === 'invalid_grant') {
      this.problem(account.user_id, 'reconnect', account.refresh);
      return null;
    }
    if (status !== 200) throw new Error(`Spotify refresh returned ${status}`);
    this.sql('UPDATE spotify SET access = ?, refresh = ?, expires_at = ? WHERE user_id = ? AND refresh = ?',
      data.access_token, data.refresh_token || account.refresh, this.now() + data.expires_in * SECOND,
      account.user_id, account.refresh);
    account.refresh = data.refresh_token || account.refresh;
    return data.access_token;
  }

  problem(userId, problem, refresh) {
    if (refresh) this.sql('UPDATE spotify SET problem = ? WHERE user_id = ? AND refresh = ?', problem, userId, refresh);
    else this.sql('UPDATE spotify SET problem = ? WHERE user_id = ?', problem, userId);
    this.stopSong(userId);
  }
}
