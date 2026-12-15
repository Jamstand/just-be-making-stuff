# Keepsake

An iPhone app that stores your photos and videos, encrypted, in **your own Cloudflare R2 bucket**.
Delete the app, reinstall it, sign in with the same email and password, and everything comes back.

- Import from your Photos library (multi-select) or take new photos and videos with the camera
- Albums: create, rename, delete, add or remove items
- **Vault lock:** locks the moment you leave the app; unlock with your password or Face ID. The app-switcher preview is covered.
- **Hidden albums:** set a PIN in Settings, then hide albums from their ⋯ menu. Long-press the “Albums” heading for a second and enter the PIN to show them.
- **Decoy password:** a second password opens a separate, harmless vault. Vault settings never appear inside it.
- **Intruder photos:** a wrong password on the lock screen silently takes a front-camera photo and saves it to an “Intruders” album (iOS still shows its green camera dot).
- **End-to-end encrypted.** Files are encrypted (AES-256-GCM) on the phone before upload. The server never
  sees your password or your photos. ⚠️ If you forget your password, your photos **can't be recovered**.
- Limit: 95 MB per item (Cloudflare's upload limit). Long 4K videos may be too big.

## 1. Set up the server (one time, about 10 minutes, free)

You need a computer with [Node.js](https://nodejs.org) installed.

1. Create a free Cloudflare account at <https://dash.cloudflare.com/sign-up>.
2. In the dashboard open **R2 Object Storage** and enable it. The free tier is 10 GB. Cloudflare asks for a
   card, but nothing is charged within the free limits.
3. In a terminal:
   ```bash
   git clone https://github.com/Jamstand/just-be-making-stuff.git
   cd just-be-making-stuff/keepsake/worker
   npx wrangler login                       # opens the browser to sign in to Cloudflare
   npx wrangler r2 bucket create keepsake
   npx wrangler secret put TOKEN_SECRET     # paste a long random string (e.g. from a password generator)
   npx wrangler secret put INVITE_CODE      # make up a code; you'll type it once when creating your account
   npx wrangler deploy
   ```
   `wrangler secret put` may ask to create the Worker first; answer yes.
4. `deploy` prints your server URL, for example `https://keepsake.yourname.workers.dev`. Open it in a browser:
   you should see `{"ok":true,"app":"keepsake"}`.

## 2. Get the IPA

Every push that changes `keepsake/ios` builds the app on GitHub:
GitHub repo → **Actions** → **Build Keepsake IPA** → newest run → download **Keepsake-ipa** at the bottom
(a zip containing `Keepsake.ipa`). You can also start a build with **Run workflow**.

Install `Keepsake.ipa` with FlareStore. The IPA is unsigned; FlareStore signs it when it installs.

## 3. First launch

1. Choose **Create account**. Enter your server URL, email, a strong password, and your invite code.
2. Tap **+** to add photos or videos.

**After reinstalling:** choose **Sign in** and enter the same server URL, email and password. Your library downloads again.

## Updates

Every build is published to your server automatically:

- **In the app:** when a newer build exists, a banner says "Update available". Tap **Get** to download the new .ipa and open it in FlareStore.
- **FlareStore source:** in Keepsake, go to **Settings → Copy FlareStore source URL** and add that URL as a source/repo in FlareStore so it can update the app itself. The URL is `https://keepsake.joshiott05.workers.dev/app/source.json` (AltStore source format).
- Latest .ipa: `https://keepsake.joshiott05.workers.dev/app/Keepsake.ipa`

Uploads are accepted only from this repo's GitHub Actions. The server checks GitHub's signed OIDC token, so no secret is stored.

## Duplicates

Each item's SHA-256 fingerprint is stored in the encrypted index. Adding an exact copy is skipped, or added to the album if you're inside one, and the app shows a summary.

## How it works

| Piece | What it does |
|---|---|
| `worker/` | Cloudflare Worker that handles accounts and stores encrypted blobs in R2 under `u/<user-id>/…` |
| `ios/` | SwiftUI app (iOS 16+), built from `project.yml` with XcodeGen |

Your password is stretched with PBKDF2 (200k rounds) into two keys. One is a login key that the server checks. The
other never leaves the phone and unlocks a random master key that encrypts every photo, thumbnail, and the
library index (albums and dates).
