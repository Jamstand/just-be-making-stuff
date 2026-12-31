import test from 'node:test';
import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
import { Hub, KEEP_SONG, POLL_IDLE, POLL_WATCHED } from '../src/hub.js';
import { track } from './fake-spotify.js';

function setup({ player, token } = {}) {
  const db = new DatabaseSync(':memory:');
  const t = { time: 1_800_000_000_000, alarm: null, calls: [], player: player || (() => Response.json(track())) };
  t.token = token || (() => Response.json({ access_token: `a${t.calls.length}`, refresh_token: 'r', expires_in: 3600 }));
  t.db = db;
  t.hub = new Hub({
    sql: (query, ...args) => db.prepare(query).all(...args),
    setAlarm: (at) => { t.alarm = at; },
    now: () => t.time,
    env: { SPOTIFY_CLIENT_ID: 'id', SPOTIFY_CLIENT_SECRET: 'shh' },
    fetch: async (url, init) => {
      t.calls.push(url);
      return url.includes('/api/token') ? t.token(init) : t.player(init);
    },
  });
  t.call = async (method, path, { as, body, ip } = {}) => {
    const headers = { 'cf-connecting-ip': ip || '1.1.1.1' };
    if (as) headers.authorization = `Bearer ${as.token}`;
    const response = await t.hub.handle(new Request(`https://hub.test${path}`, {
      method, headers, body: body ? JSON.stringify(body) : undefined,
    }));
    return { status: response.status, headers: response.headers, data: await response.json().catch(() => null) };
  };
  t.join = async (name, code) => (await t.call('POST', '/v1/join', { body: { name, code } })).data;
  t.feed = async (as) => (await t.call('GET', '/v1/feed?watch=1', { as })).data;
  t.see = async (as, name) => (await t.feed(as)).people.find((p) => p.name === name);
  t.connect = async (as) => {
    const { data } = await t.call('POST', '/v1/spotify/start', { as });
    const state = new URL(data.url).searchParams.get('state');
    return t.call('POST', '/v1/spotify/finish', { as, body: { state, code: 'c' } });
  };
  t.pair = async () => {
    const sam = await t.join('Sam');
    const { code } = await t.feed(sam);
    return [sam, await t.join('Alex', code.toLowerCase())];
  };
  return t;
}

test('a friend sees the song that is playing on Spotify', async () => {
  const t = setup();
  const [sam, alex] = await t.pair();
  assert.equal((await t.connect(sam)).status, 200);
  const person = await t.see(alex, 'Sam');
  assert.equal(person.me, false);
  assert.deepEqual(person.song, {
    title: 'Paper Lanterns', artist: 'The Low Tides', artwork: 'https://img.example/300',
    url: 'https://open.spotify.com/track/1', duration: 200000, position: 60000, live: true, heardAgo: 0,
  });
});

test('people outside the group see nothing', async () => {
  const t = setup();
  const [sam] = await t.pair();
  await t.connect(sam);
  const stranger = await t.join('Stranger');
  assert.deepEqual((await t.feed(stranger)).people.map((p) => p.name), ['Stranger']);
  assert.equal((await t.call('GET', '/v1/feed')).status, 401);
  assert.equal((await t.call('GET', '/v1/feed', { as: { token: 'nope' } })).status, 401);
});

test('a song that stopped is never shown as live, and its time stays put', async () => {
  const t = setup();
  const [sam, alex] = await t.pair();
  await t.connect(sam);
  t.player = () => new Response(null, { status: 204 });
  t.time += 5 * 60_000;
  const { song } = await t.see(alex, 'Sam');
  assert.equal(song.live, false);
  assert.equal(song.heardAgo, 5 * 60_000);
});

test('a paused song keeps the time it was last heard', async () => {
  const t = setup();
  const [sam, alex] = await t.pair();
  await t.connect(sam);
  t.player = () => Response.json(track({ is_playing: false }));
  t.time += 60_000;
  await t.feed(alex);
  t.time += 60_000;
  const { song } = await t.see(alex, 'Sam');
  assert.equal(song.live, false);
  assert.equal(song.heardAgo, 120_000);
});

test('when Spotify is unreachable the last song goes stale instead of staying live', async () => {
  const t = setup();
  const [sam, alex] = await t.pair();
  await t.connect(sam);
  t.player = () => { throw new Error('network down'); };
  t.time += 3 * 60_000;
  const { song } = await t.see(alex, 'Sam');
  assert.equal(song.title, 'Paper Lanterns');
  assert.equal(song.live, false);
});

test('checks every 10 seconds while watched and every minute otherwise', async () => {
  const t = setup();
  const [sam, alex] = await t.pair();
  await t.connect(sam);
  await t.feed(alex);
  assert.equal(t.alarm, t.time + POLL_WATCHED);
  t.time += 10 * 60_000;
  await t.hub.alarm();
  assert.equal(t.alarm, t.time + POLL_IDLE);
});

test('many phones asking at once cause one Spotify request', async () => {
  const t = setup();
  const [sam, alex] = await t.pair();
  await t.connect(sam);
  t.time += 11_000;
  t.calls.length = 0;
  await Promise.all([t.feed(alex), t.feed(sam), t.feed(alex)]);
  await t.feed(alex);
  assert.equal(t.calls.length, 1);
});

test('the next check is booked even when this one fails', async () => {
  const t = setup();
  const [sam] = await t.pair();
  await t.connect(sam);
  t.alarm = null;
  t.player = () => { throw new Error('boom'); };
  t.time += 60_000;
  await t.hub.alarm();
  assert.ok(t.alarm > t.time);
});

test('respects the wait Spotify asks for', async () => {
  const t = setup();
  const [sam, alex] = await t.pair();
  await t.connect(sam);
  t.player = () => new Response(null, { status: 429, headers: { 'retry-after': '120' } });
  t.time += 11_000;
  await t.feed(alex);
  const count = t.calls.length;
  assert.equal(t.alarm, t.time + 120_000);
  t.time += 60_000;
  await t.feed(alex);
  assert.equal(t.calls.length, count);
});

test('renews an expired Spotify login', async () => {
  const t = setup();
  const [sam, alex] = await t.pair();
  await t.connect(sam);
  t.time += 2 * 3600_000;
  assert.equal((await t.see(alex, 'Sam')).song.live, true);
});

test('a revoked login asks its owner to reconnect, and only its owner', async () => {
  const t = setup();
  const [sam, alex] = await t.pair();
  await t.connect(sam);
  t.token = () => Response.json({ error: 'invalid_grant' }, { status: 400 });
  t.time += 2 * 3600_000;
  assert.equal((await t.see(sam, 'Sam')).problem, 'reconnect');
  assert.equal((await t.see(alex, 'Sam')).problem, null);
  t.token = () => Response.json({ access_token: 'new', refresh_token: 'r2', expires_in: 3600 });
  await t.connect(sam);
  const again = await t.see(sam, 'Sam');
  assert.equal(again.problem, null);
  assert.equal(again.song.live, true);
});

test('explains when Spotify has not been told about this person', async () => {
  const t = setup({ player: () => new Response(null, { status: 403 }) });
  const [sam] = await t.pair();
  await t.connect(sam);
  assert.equal((await t.see(sam, 'Sam')).problem, 'not_allowed');
});

test('someone else cannot finish your Spotify sign-in, and it works once', async () => {
  const t = setup();
  const [sam, alex] = await t.pair();
  const { data } = await t.call('POST', '/v1/spotify/start', { as: sam });
  const body = { state: new URL(data.url).searchParams.get('state'), code: 'c' };
  assert.equal((await t.call('POST', '/v1/spotify/finish', { as: alex, body })).status, 400);
  assert.equal((await t.call('POST', '/v1/spotify/finish', { as: sam, body })).status, 200);
  assert.equal((await t.call('POST', '/v1/spotify/finish', { as: sam, body })).status, 400);
});

test('the browser hands the sign-in back to the app', async () => {
  const t = setup();
  const { status, headers } = await t.call('GET', '/spotify/callback?code=a%26b&state=s&x=1');
  assert.equal(status, 302);
  assert.equal(headers.get('location'), 'overheard://spotify?code=a%26b&state=s');
});

test('pausing hides the song at once, even from a check in progress', async () => {
  const t = setup();
  const [sam, alex] = await t.pair();
  await t.connect(sam);
  let release;
  t.player = () => new Promise((resolve) => { release = () => resolve(Response.json(track())); });
  t.time += 11_000;
  const pending = t.feed(alex);
  while (!release) await new Promise(setImmediate);
  await t.call('POST', '/v1/pause', { as: sam, body: { paused: true } });
  release();
  await pending;
  const person = await t.see(alex, 'Sam');
  assert.equal(person.paused, true);
  assert.equal(person.song, null);
  assert.equal(t.db.prepare('SELECT COUNT(*) AS n FROM songs').get().n, 0);
});

test('Apple Music shows what the phone reports, then goes stale', async () => {
  const t = setup();
  const [sam, alex] = await t.pair();
  await t.call('POST', '/v1/apple', { as: sam });
  const song = { title: 'Corner Booth', artist: 'Mina Vale', artwork: 'javascript:alert(1)', duration: 180000, position: 1000, playing: true };
  assert.equal((await t.call('POST', '/v1/apple/song', { as: sam, body: song })).status, 200);
  let person = await t.see(alex, 'Sam');
  assert.equal(person.song.live, true);
  assert.equal(person.song.artwork, null);
  t.time += 60_000;
  person = await t.see(alex, 'Sam');
  assert.equal(person.song.live, false);
  assert.equal(person.song.heardAgo, 60_000);
});

test('disconnecting and leaving delete the stored data', async () => {
  const t = setup();
  const [sam, alex] = await t.pair();
  await t.connect(sam);
  await t.call('DELETE', '/v1/source', { as: sam });
  assert.equal(t.db.prepare('SELECT (SELECT COUNT(*) FROM songs) + (SELECT COUNT(*) FROM spotify) AS n').get().n, 0);
  await t.call('DELETE', '/v1/me', { as: sam });
  assert.equal((await t.call('GET', '/v1/feed', { as: sam })).status, 401);
  assert.deepEqual((await t.feed(alex)).people.map((p) => p.name), ['Alex']);
  await t.call('DELETE', '/v1/me', { as: alex });
  assert.equal(t.db.prepare('SELECT COUNT(*) AS n FROM groups').get().n, 0);
});

test('forgets songs after a day', async () => {
  const t = setup();
  const [sam, alex] = await t.pair();
  await t.connect(sam);
  t.player = () => new Response(null, { status: 204 });
  t.time += KEEP_SONG + 1;
  assert.equal((await t.see(alex, 'Sam')).song, null);
});

test('bad input gets a clear message', async () => {
  const t = setup();
  assert.equal((await t.call('POST', '/v1/join', { body: { name: '  ' } })).data.error, 'name');
  assert.equal((await t.call('POST', '/v1/join', { body: { name: 'A', code: 'WRONG' } })).data.error, 'code');
  assert.equal((await t.call('POST', '/v1/join', { body: { name: 'A', code: null } })).data.error, 'code');
});

test('guessing codes gets blocked', async () => {
  const t = setup();
  for (let i = 0; i < 20; i++) await t.call('POST', '/v1/join', { ip: '9', body: { name: 'A', code: 'NO' } });
  assert.equal((await t.call('POST', '/v1/join', { ip: '9', body: { name: 'A', code: 'NO' } })).status, 429);
});

test('a group stops at 12 people', async () => {
  const t = setup();
  const { code } = await t.feed(await t.join('0'));
  for (let i = 1; i < 12; i++) assert.ok((await t.join(String(i), code)).token);
  assert.equal((await t.call('POST', '/v1/join', { ip: '2', body: { name: 'x', code } })).data.error, 'full');
});
