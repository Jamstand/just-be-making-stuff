// A stand-in for Spotify: used by the unit tests, and run on its own
// (`node test/fake-spotify.js`) for the full app test on the simulator.
import http from 'node:http';
import { deflateSync, crc32 } from 'node:zlib';
import { pathToFileURL } from 'node:url';

export const track = (over = {}) => ({
  is_playing: true,
  progress_ms: 60000,
  item: {
    name: 'Paper Lanterns',
    artists: [{ name: 'The Low Tides' }],
    album: { images: [{ url: 'https://img.example/640', width: 640 }, { url: 'https://img.example/300', width: 300 }] },
    external_urls: { spotify: 'https://open.spotify.com/track/1' },
    duration_ms: 200000,
  },
  ...over,
});

function cover() {
  const size = 300;
  const raw = Buffer.alloc(size * (size * 3 + 1));
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      let color = [226, 87, 47];
      if ((x - 186) ** 2 + (y - 126) ** 2 < 81 ** 2) color = [247, 201, 92];
      if (y > 205 + 22 * Math.sin(x / 45)) color = [37, 54, 74];
      raw.set(color, y * (size * 3 + 1) + 1 + x * 3);
    }
  }
  const chunk = (type, data) => {
    const body = Buffer.concat([Buffer.from(type), data]);
    const out = Buffer.alloc(body.length + 8);
    out.writeUInt32BE(data.length, 0);
    body.copy(out, 4);
    out.writeUInt32BE(crc32(body), body.length + 4);
    return out;
  };
  const header = Buffer.from([0, 0, 1, 44, 0, 0, 1, 44, 8, 2, 0, 0, 0]);
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]),
    chunk('IHDR', header), chunk('IDAT', deflateSync(raw)), chunk('IEND', Buffer.alloc(0))]);
}

if (import.meta.url === pathToFileURL(process.argv[1] || '').href) {
  const base = 'http://127.0.0.1:8788';
  const started = Date.now();
  let accounts = 0;
  http.createServer((req, res) => {
    const url = new URL(req.url, base);
    const send = (status, body) => {
      res.writeHead(status, { 'content-type': 'application/json' });
      res.end(JSON.stringify(body));
    };
    if (url.pathname === '/authorize') {
      const to = new URL(url.searchParams.get('redirect_uri'));
      to.searchParams.set('code', 'test-code');
      to.searchParams.set('state', url.searchParams.get('state'));
      res.writeHead(302, { location: to.href });
      return res.end();
    }
    if (url.pathname === '/api/token') {
      // Each account gets its own token, and every second account its own song.
      const id = ++accounts;
      return send(200, { access_token: `a${id}`, refresh_token: `r${id}`, expires_in: 3600 });
    }
    if (url.pathname === '/cover.png') {
      res.writeHead(200, { 'content-type': 'image/png' });
      return res.end(cover());
    }
    if (url.pathname === '/v1/me/player/currently-playing') {
      const song = track({ progress_ms: (60000 + Date.now() - started) % 1200000 });
      song.item.duration_ms = 1200000;
      if (Number(req.headers.authorization.replace('Bearer a', '')) % 2 === 0) {
        song.item.name = 'Corner Booth';
        song.item.artists = [{ name: 'Mina Vale' }];
      }
      song.item.album.images = [{ url: `${base}/cover.png`, width: 300 }];
      return send(200, song);
    }
    return send(404, {});
  }).listen(8788, '127.0.0.1', () => console.log(`Fake Spotify on ${base}`));
}
