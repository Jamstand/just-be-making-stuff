# Google TV Debloater

Turns off preinstalled apps and background extras on a Chromecast with Google TV
or Google TV Streamer, and optionally swaps the ad-filled home screen for a clean
one. Runs from a Windows PC on the same Wi-Fi as the TV.

Nothing is permanently deleted. Apps are disabled for your user only, the tool
has an undo option, and a factory reset restores the TV completely.

## Before you start (on the TV)

1. **Settings > System > About**, scroll to **Android TV OS build** and press OK
   on it 7 times until it says you are a developer.
2. **Settings > System > Developer options**, turn on **USB debugging**.
3. **Settings > Network & Internet >** your Wi-Fi network, and note the
   **IP address** (looks like `192.168.1.50`).

## Run it (on the PC)

1. Put `Debloat-GoogleTV.ps1`, `Run-Debloat.bat` and `GlassHome.apk` in the same folder.
2. Double-click **Run-Debloat.bat**.
3. If ADB is not installed, the tool offers to download it from Google.
4. Type the TV's IP address.
5. The TV shows **Allow USB debugging?** Tick *Always allow from this computer*
   and choose **Allow**.

## Menu

| Option | What it does |
| --- | --- |
| 1. Debloat | Asks about each preinstalled streaming app, turns off a batch of safe Google extras, then asks about a few optional ones that cost a feature (screensaver, voice search). The stock home screen stays. |
| 2. Replace the home screen | Installs Projectivy Launcher from the Play Store, then turns off the Google TV home screen, which is where the ads and recommendation rows live. It checks the new home screen works and rolls back by itself if it does not. |
| 3. Undo | Turns everything back on, home screen first. |
| 4. Save package list | Writes `tv-packages.txt` listing every package on the TV. |
| 5. Install Glass Home | Installs or updates `GlassHome.apk` (the custom home screen in this folder), lets it read your apps' continue-watching lists, shows it to you, then offers to turn off the Google TV home screen so the Home button opens Glass Home. Rolls back by itself if it does not come up. |
| 6. Install SmartTube | Downloads SmartTube, a third-party open-source YouTube app without ads, from its developer's GitHub page and installs it. Using it goes against YouTube's terms of service. The normal YouTube app stays installed. |
| 7. Set YouTube API key | Sends a YouTube Data API key to Glass Home so its video rows work, so you do not have to type it with the remote. |
| 8. Install Disney+, Hulu and HBO Max | Opens the Play Store page for each official app on the TV. Glass Home adds them to Favorites the first time it sees them. |
| 9. Snappier | Halves (or turns off, or restores) Android's system animations so apps and menus open faster. |
| 10. Block ads and trackers | Points the TV's Private DNS at AdGuard DNS, which blocks many ads and trackers in every app. Does not remove ads that are part of the video stream. Checks the TV is still online and switches itself back off if not. Choice 2 turns it off. |
| 11. Screensaver | Makes the Glass Home screensaver (drifting gradient and a clock that moves each minute) the TV's screensaver, previews it, or puts the previous one back. |
| 12. Your own media | Opens the Play Store page for VLC, Jellyfin or Plex and prints the setup steps for the one you pick. |
| 13. Ad muter | Experimental. Turns on a helper in Glass Home that mutes the sound while Disney+, Hulu or HBO Max shows an ad and unmutes afterwards; the ad still plays. It reads the on-screen labels of those three apps only. Choice 3 saves its log (`ad-muter-log.txt`) for tuning. |

To preview without changing anything:

```
Run-Debloat.bat -DryRun
```

## Glass Home (custom home screen)

`GlassHome.apk` is a small home-screen app built for this TV. `glass-home/mockup.png`
is a design mockup of it, not a photo of the real app.

- **Look:** lit glass in a dark room. Every tile and button is a slab of glass lit
  from one lamp above and to the left. The focused tile lifts toward you with a
  deep shadow, tilts away from the arrow you pressed and settles flat, and one
  sweep of light crosses it. The row you are on sits forward; the others are set
  back, smaller and dimmer. Panels are frosted glass over a blurred, paused home
  screen on Android 12 and newer, and solid on older versions.
- **Background:** a dark room lit by a window and a lamp. Lighting moods
  (Lamplight, Moonlight, Fireplace, Streetlight, Candle) come first in the theme
  picker, then the earlier colour and monotone themes.
- **Clock:** tall, thin, condensed numerals (Big Shoulders Display) in the colour
  of the theme's lamp, with the date small above. When the minute changes, only
  the digits that changed roll up, one after another. When Home brings the screen
  back, the digits rise in while their stroke thickens from a hairline. The colon
  holds still. On the screensaver the clock fills about half the
  screen's height.
- **Row titles:** Red Hat Display SemiBold. The row you move onto spells its name
  in, letter by letter, in the theme's accent.
- **Screen edge:** a soft, still band of light around the whole screen in the
  theme's accent. It brightens for a moment at every remote press, then settles.
  The room light behind it is pushed toward black, so the edge leads.
- **Favorites:** a fanned 3D row. The focused app sits large and flat in the
  middle; the apps beside it turn to face it, shrink and dim with distance.
- **Accent:** each theme's brightest light pushed to full colour (amber for
  Lamplight, ice blue for Moonlight) on the edge glow, focus ring and active title.
- **Fonts:** Red Hat Display and Red Hat Text for the interface, Big Shoulders
  Display for the clock, all bundled (licence in `glass-home/FONT-LICENSE.txt`).
- **Top bar:** clock and date, plus buttons for All Apps, TV Settings, Wi-Fi and
  Customize. An **Update** button appears when a newer build is available.
- **Customize:** Glass Home's own settings screen.
  - *Theme* opens a grid with a preview of all 13 themes. Moving onto one shows it
    full-screen behind the grid; OK keeps it, Back cancels.
  - *Row layout* switches between five ways of showing the rows:
    *Classic rows* (across, the row you are on under the clock, Favorites fanned),
    *Rows that snap to the middle* (the row you are on slides to the middle, the
    others fade far back), *Side list* (one list down the left, artwork and names
    side by side), *Vertical fan* (Favorites as a 3D fan up and down the left side,
    the other rows beside it) and *Columns* (every row is a column; left and right
    move between them, up and down within one).
  - *Background motion* turns the slow drift of the room light on (it is off by
    default, and the screensaver follows the same setting).
  - *Rows*: show, hide or reorder each home-screen row (Favorites always shows).
  - *Hidden apps*: brings back apps hidden from All Apps.
  - *Sound*: a *Sound profile* (Movie night: surround decided by the TV and frame
    rate matching; Late night: plain stereo for clear speech at low volume; Music:
    plain stereo and no screensaver), *Surround sound* (Auto, Off for stereo, or
    Always for Dolby soundbars), and shortcuts to the TV's speaker and soundbar
    settings and to Bluetooth headphones. These change the Chromecast's own
    settings, so they apply to every app.
  - *Picture*: *Match frame rate* (Off, Seamless only, Always; Android 12 and
    newer). Off stops the short black flash when videos start or stop.
  - *Weather by the clock*: a city or ZIP code; the temperature and conditions
    appear beside the date, from Open-Meteo (free, no key), refreshed every half hour.
  - *Mute Disney+, Hulu and HBO Max ads* and *Glass Home screensaver*: on/off switches.
  - *Check for updates*: see below.
- **Favorites row:** your main apps. The focused one grows and shows its name.
- **Recent row:** apps you opened from Glass Home, newest first. Hidden until you
  have opened something.
- **Recommended on YouTube:** the recommendations that a YouTube app on the TV
  (SmartTube or the official one) publishes for whoever is signed in to it. If no
  app publishes any, this row shows *Trending on YouTube* instead, which needs
  the YouTube API key (option 7).
- **From channels you watch:** new uploads from channels whose videos you opened
  from Glass Home. Needs the YouTube API key; shows popular music until there is
  some history.
- **Continue watching:** what Disney+, Hulu, HBO Max and your other apps report you are
  part-way through, newest first, with a progress bar. Pressing OK resumes that
  exact title in its app. Apps decide what they report, so some may list nothing.
- **Moving around:** Down moves through the rows; Back returns to the top. A row
  with nothing to show yet has a message card you can move onto, which says what
  it needs.
- **All Apps:** every app on the TV in a grid. Back closes it.
- **Hold OK on any app** for: add to or remove from favorites, move left or
  right, hide from All Apps, app info, uninstall.

### Getting a YouTube API key (free)

1. Go to <https://console.cloud.google.com> and sign in with a Google account.
2. Create a project (any name).
3. **APIs & Services > Library**, search **YouTube Data API v3**, press **Enable**.
4. **APIs & Services > Credentials > Create credentials > API key**.
5. Copy the key (it starts with `AIza`), run the tool and choose **7**.

Treat the key like a password: do not post it anywhere public.

### Permission for the two "from your apps" rows

*Recommended on YouTube* and *Continue watching* read lists that other apps
publish to Android TV, the same lists the Google home screen shows. Option 5
grants Glass Home the permission for that (`READ_TV_LISTINGS`). If it could not,
the Continue watching row shows a card: press OK on it to allow it on the TV.

### Control from your phone (iPhone or Android)

Glass Home can show a control page that any phone on the same Wi-Fi opens in
Safari or Chrome. Nothing to install on the phone.

1. On the TV: **Customize > Phone control**, turn it **On**. The screen shows an
   address (like `http://192.168.1.77:8765`) and a 6-digit PIN.
2. On the phone: type that address into the browser and enter the PIN.

From the page you can change the theme and motion, turn ad blocking, the
screensaver and the ad muter on or off, set animation speed, paste the YouTube
API key, open the Play Store page for Disney+, Hulu, HBO Max, VLC, Jellyfin or
Plex on the TV, and check for updates.

It still needs the PC for turning preinstalled apps off (option 1), installing
SmartTube (option 6), and the first install of Glass Home, which grants the
permission these switches use.

Safety: it is off until you turn it on, only answers devices on your home
network, needs the PIN (five wrong tries lock it for a minute), and refuses
requests from other web pages. *OK on the PIN line* makes a new PIN and signs
out every phone.

### Self-updating

Glass Home checks `version.json` in this repository (on GitHub) about twice a day
and when you press *Check for updates*. If it names a newer build, it offers to
download and install it; Android asks you to confirm, and only accepts a build
signed with the same key as the one installed. Favorites and settings are kept.

This needs the repository to be **public**, and option 5 of the PC tool to have
been run once (it allows Glass Home to install its own updates).

The source is in `glass-home/`. To rebuild it you need a JDK and the Android SDK:
`ANDROID_HOME=/path/to/sdk glass-home/build.sh`.

## What it never touches

Casting (`mediashell`), the phone remote service, Play Store, Play services and
YouTube.

## If something goes wrong

- **"Folder in use" when moving or deleting this folder:** the ADB helper
  (`adb.exe`) is still running. Quit the tool with `q` next time, which stops it.
  To stop it now, run `taskkill /IM adb.exe /F` in PowerShell.

- Run the tool again and choose **3. Undo**.
- If the PC cannot connect any more, a factory reset from
  **Settings > System > About > Factory reset** restores everything. On a
  Chromecast you can also hold the button on the back of the device.
- Keep USB debugging turned on while the home screen is replaced, so undo
  always works.
