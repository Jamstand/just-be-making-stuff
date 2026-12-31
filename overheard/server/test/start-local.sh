#!/bin/bash
# Runs the server on :8787 against a fake Spotify on :8788. Used by the app test on GitHub.
set -e
cd "$(dirname "$0")/.."
node test/fake-spotify.js > /tmp/fake-spotify.log 2>&1 &
npx wrangler dev --port 8787 \
  --var SPOTIFY_CLIENT_ID:test --var SPOTIFY_CLIENT_SECRET:test \
  --var SPOTIFY_ACCOUNTS_URL:http://127.0.0.1:8788 --var SPOTIFY_API_URL:http://127.0.0.1:8788 \
  > /tmp/overheard-server.log 2>&1 &
for _ in $(seq 60); do
  curl -sf --noproxy '*' http://127.0.0.1:8787/ > /dev/null && exit 0
  sleep 1
done
cat /tmp/overheard-server.log
exit 1
