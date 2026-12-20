# Addon Car Garage

A companion to VISE Menu's car spawner. You spawn cars with **VISE Menu (F4) › Vehicles**, typing the model name; this mod keeps your favourites and applies a handling preset to each car.

## Keys
- **F9** shows or hides your favourites on screen. To change the key, open the **Addon Car Garage** window in VISE Menu (F4), press **Rebind** and then the key you want.

## In the window (F4)
- **Save current car:** type the model name you spawned it with using the letter buttons, then press **Save current car**. The mod checks that the name matches the car you're in.
- **Favourites** are grouped by brand (guessed from the name: bmw, toyota, nissan…).
- **Top speed +%** per car is applied every time you get into that model.
- **Check which favourites are installed** marks each model `ok` or `MISSING`.

## Addon cars
Put GTA VI-format files (`.zft`, `.ztd`) in `package/stream/` before you build, or in
`<game>\vicemods\plugins\vicemods\vise-menu\vise\mods\stream\` yourself. The file name is the model name. GTA V cars (`.yft`, `.ytd`) from gta5-mods.com do **not** load. VISE's file layer is experimental.

## Not possible (yet) from a script
- Spawning by itself and deleting the previous car: on this build both need internal game addresses or pointer arguments that Luau can't pass. Use VISE Menu's spawner and its delete option.
- Saving colours: no verified colour natives for 1.0.2.1 yet.
