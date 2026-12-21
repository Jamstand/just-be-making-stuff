# Addon Car Garage

A companion to VISE Menu's car spawner. You spawn cars with **VISE Menu (F4) › Vehicles**, typing the model name; this mod keeps your favourites and applies a handling preset to each car.

## Keys
- **F9** shows or hides your favourites on screen. To change the key, open the **Addon Car Garage** window in VISE Menu (F4), press **Rebind** and then the key you want.

## Look
Clean dark panels with one blue accent, in the F4 window and the F9 overlay.

## F9 overlay
Shows the car you're in with its picture (if the Car Library installed one), then your cars for the selected brand tab.

## In the window (F4 › Garage)
- **Brand tabs** (All, BMW, Toyota, Nissan…) filter the list and the F9 overlay.
- **Search** and **Save as** share the letter keys: pick which one you're typing into.
- **Save current car:** type the model name you spawned it with using the letter buttons, then press **Save current car**. The mod checks that the name matches the car you're in.
- **Top speed +%** per car is applied every time you get into that model.
- **Check which favourites are installed** marks each model `ok` or `MISSING`.

## Addon cars
Put GTA VI-format files (`.zft`, `.ztd`) in `package/stream/` before you build, or in
`<game>\vicemods\plugins\vicemods\vise-menu\vise\mods\stream\` yourself. The file name is the model name. GTA V cars (`.yft`, `.ytd`) from gta5-mods.com do **not** load. VISE's file layer is experimental.

## Not possible (yet) from a script
- Spawning by itself and deleting the previous car: on this build both need internal game addresses or pointer arguments that Luau can't pass. Use VISE Menu's spawner and its delete option.
- Saving colours: no verified colour natives for 1.0.2.1 yet.
