# Overheard

An iPhone app that shows what your friends are playing, whether they use Spotify or Apple Music.
It has Home Screen and Lock Screen widgets and a live card for the Lock Screen.

| Folder | What it is |
|---|---|
| `server/` | Cloudflare Worker that checks Spotify and keeps each person's latest song |
| `ios/` | SwiftUI app and widgets (iOS 17+), built from `project.yml` with XcodeGen |

## Set up the server (once, free)

1. At <https://developer.spotify.com/dashboard>, create an app. The account that owns it needs Spotify Premium.
   - Redirect URI: `https://overheard.<your-subdomain>.workers.dev/spotify/callback`
   - **User Management:** add the Spotify email of everyone who will connect. The limit is you plus five others.
2. In `overheard/server`:
   ```bash
   npm install
   npx wrangler login
   npx wrangler deploy
   npx wrangler secret put SPOTIFY_CLIENT_ID
   npx wrangler secret put SPOTIFY_CLIENT_SECRET
   ```
3. If your server's address isn't the one in `ios/project.yml` (`OVERHEARD_SERVER`), change it there and push.

## Get the app

GitHub → **Actions** → **Overheard** → newest run → download **Overheard-ipa**, unzip it, and install
`Overheard.ipa` with FlareStore. The app is not signed with an Apple account; FlareStore signs it.

Widgets need to share the app's sign-in. Whether they can depends on how the app was signed; **Settings → Widgets**
in the app says whether they'll work.

## What to expect

- **Spotify** updates about every 10 seconds while someone in the group has the app open, otherwise every minute.
- **Apple Music** updates only while the person sharing has Overheard open.
- **Widgets** refresh when iOS allows, so they show a time ("at 9:38 PM") and never say "now".
- **The live card** updates while your app is open. After that it finishes the current song, then shows the time.
  Updating it in the background needs Apple push notifications, which need a paid Apple developer account.
- "Now" only appears for a reading that's recent enough to trust. Otherwise you see how long ago it was heard.

## Privacy

Only the latest song is kept, for at most 24 hours. Pausing deletes it at once. Disconnecting also deletes the
Spotify sign-in, and leaving the group deletes everything about you. Only people in your group can see your songs.

## Tests

- `cd server && npm test`: server rules.
- On every push, GitHub runs the app on a simulated iPhone against the real server code and a fake Spotify
  (`server/test/fake-spotify.js`). Screenshots are in the run's **Overheard-screenshots** download.
