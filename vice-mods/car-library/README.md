# Addon Car Library

A local, browser-style manager for GTA VI addon cars, made to go with **Addon Car Garage** (`../addon-cars`).

## Start
Double-click `start.bat` (needs Node 18+). It opens http://localhost:5747 in your browser.

## Use
1. Paste your game folder (the one that contains `vicemods`) and press **Save**.
2. **Add to library:** paste a path to a `.zip` or folder, or a direct `https://` link to a `.zip`. Packs are kept in `%USERPROFILE%\VansCarLibrary\library`.
3. **Brand tabs** and **search** at the top filter your cars. Hover a card and click **Add picture** to give it an image (a file or https link); a picture inside the pack is used automatically.
4. Each pack shows its car models (from `.zft` file names), size and whether it's installed. Search by name.
5. **Install** copies only the GTA VI files into `vicemods\plugins\vicemods\vise-menu\vise\mods\stream\vans-lib\<pack>`. **Uninstall** removes them. Pictures go to `vise\\scripts\\vans-cars\\<model>.png` so the in-game F9 overlay can show them. Restart the game afterwards.
6. In game, spawn with VISE Menu by the model name shown on the card, then save it in Addon Car Garage.

## Limits
- GTA V cars (`.yft`, `.ytd`, `.oiv`) from gta5-mods.com are flagged and never installed: they don't load in GTA VI.
- `.rar` and `.7z` aren't unpacked; extract them first and add the folder.
- Download links must point at the file itself, not at a web page.
- Only add cars you're allowed to use. VISE's file layer is experimental.
