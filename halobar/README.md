# Halo Bar

A themeable custom taskbar for Windows 10/11, in the spirit of LumaBar and Lucent.
![Halo Bar themes](screenshot.png)

Built with Tauri 2: a Rust backend that calls Win32/WinRT directly, and a plain
HTML/CSS/JS frontend with no build step.

## Features

- **Configurable bar**: top or bottom, floating with rounded corners or full width, any height.
- **Replaces the Windows taskbar**: hides it and sets it to auto-hide while Halo Bar runs. Your original setting comes back when you quit, and also if the app crashes.
- **Reserves screen space** as a real appbar, so maximized windows stop at the bar.
- **Widgets**: Start button, virtual desktops, open apps (with icons, focus/minimize, middle-click to close), now playing with media controls, clock with a popup calendar, CPU, memory, network, volume (scroll to change, click for a slider) and battery.
- **Themes are CSS**: four built in (glass, midnight, paper, slate). Drop a `.css` file into the themes folder to add your own.
- **Settings window plus config file**: drag widgets between zones in the GUI, or edit `%APPDATA%\HaloBar\config.json` by hand. Changes to the file are picked up live.

Right-click the bar, or use the tray icon, to open settings or quit.

## Updates

Halo Bar checks GitHub Releases at startup and every 6 hours. When a new version is out, the tray menu
shows **Install update** and the Updates section in settings shows **Install and restart**. Nothing
installs without a click.

To publish a release, bump `version` in `src-tauri/tauri.conf.json` (and `Cargo.toml`), then push a
tag that matches it:

```
git tag halobar-v0.2.1
git push origin halobar-v0.2.1
```

The **Release Halo Bar** workflow builds, signs and publishes it. Signing needs the repository secret
`TAURI_SIGNING_PRIVATE_KEY` (Settings, Secrets and variables, Actions). Its public half is the `pubkey`
in `tauri.conf.json`; if you replace the key, replace both.

## Getting a build

Each push builds a Windows installer in GitHub Actions. Open the **Build Halo Bar (Windows)** run,
then download the `halobar-windows` artifact (NSIS `.exe`, `.msi` and a portable `halobar.exe`).

To build it yourself on Windows, install Rust and Node 22, then:

```
cd halobar
npm install
npm run dev      # run with hot reload
npm run build    # make the installer
```

## Making a theme

Copy `ui/themes/glass.css` to `%APPDATA%\HaloBar\themes\my-theme.css` ("Open settings folder" in
settings seeds this file for you), change the variables, and pick it in settings. Any CSS works.
For example, `.w-clock .pill { font-size: 15px }` targets one widget, and every widget has a `.w-<id>` class.

## Known limits (v0.1)

- Primary monitor only.
- The virtual desktops widget relies on Windows' undocumented virtual-desktop API (via `winvd`) and needs Windows 11 24H2 or later. On older builds it hides itself.
- Glass is a translucent tint. It does not blur the desktop behind it.
- Copies installed from version 0.1.0 have no updater. Install 0.2.0 once by hand; it updates itself after that.
- The tray/notification area icons of other apps aren't shown yet.
