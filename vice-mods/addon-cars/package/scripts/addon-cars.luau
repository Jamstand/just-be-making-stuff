--!strict
-- Addon Car Garage (vans/addon-cars)
-- A companion to VISE Menu's vehicle spawner. Spawn a car with VISE Menu (F4 > Vehicles), then:
--   * favourites grouped by brand, with an "installed?" check per model
--   * save the car you're in (model + handling preset)
--   * a handling preset per model (top-speed boost), applied when you get in
--   * one key, rebindable from the window (default F9), toggles a small HUD list
--
-- Model hashing (MurmurHash3_x64_128 low 64 bits) is copied from VISE's
-- scripts/lib/vise_helpers.luau (MIT License, VISE authors).

local DEFAULT_KEY = "F9"
local BIND_CANDIDATES = {
    "F1","F2","F3","F7","F9","F10","F11","F12",
    "A","B","C","D","E","F","G","H","I","J","K","L","M","N","O","P","Q","R","S","T","U","V","W","X","Y","Z",
    "0","1","2","3","4","5","6","7","8","9",
}
local function u64_add(ah: number, al: number, bh: number, bl: number): (number, number)
    local lo = al + bl
    local carry = if lo >= 4294967296 then 1 else 0
    return bit32.band(ah + bh + carry, 0xFFFFFFFF), bit32.band(lo, 0xFFFFFFFF)
end

local function u64_xor(ah: number, al: number, bh: number, bl: number): (number, number)
    return bit32.bxor(ah, bh), bit32.bxor(al, bl)
end

local function u64_rotl(h: number, l: number, r: number): (number, number)
    if r >= 32 then
        local s = r - 32
        if s == 0 then
            return l, h
        end
        return bit32.bor(bit32.lshift(l, s), bit32.rshift(h, 32 - s)),
            bit32.bor(bit32.lshift(h, s), bit32.rshift(l, 32 - s))
    end
    return bit32.bor(bit32.lshift(h, r), bit32.rshift(l, 32 - r)),
        bit32.bor(bit32.lshift(l, r), bit32.rshift(h, 32 - r))
end

local function u64_mul(ah: number, al: number, bh: number, bl: number): (number, number)
    local a0 = bit32.band(al, 0xFFFF)
    local a1 = bit32.rshift(al, 16)
    local a2 = bit32.band(ah, 0xFFFF)
    local a3 = bit32.rshift(ah, 16)

    local b0 = bit32.band(bl, 0xFFFF)
    local b1 = bit32.rshift(bl, 16)
    local b2 = bit32.band(bh, 0xFFFF)
    local b3 = bit32.rshift(bh, 16)

    local p0 = a0 * b0
    local r0 = p0 % 65536
    local c0 = math.floor(p0 / 65536)

    local p1 = a0 * b1 + a1 * b0 + c0
    local r1 = p1 % 65536
    local c1 = math.floor(p1 / 65536)

    local p2 = a0 * b2 + a1 * b1 + a2 * b0 + c1
    local r2 = p2 % 65536
    local c2 = math.floor(p2 / 65536)

    local p3 = a0 * b3 + a1 * b2 + a2 * b1 + a3 * b0 + c2
    local r3 = p3 % 65536

    return r3 * 65536 + r2, r1 * 65536 + r0
end

local function u64_fmix64(h: number, l: number): (number, number)
    h, l = u64_xor(h, l, 0, bit32.rshift(h, 1))
    h, l = u64_mul(h, l, 0xFF51AFD7, 0xED558CCD)
    h, l = u64_xor(h, l, 0, bit32.rshift(h, 1))
    h, l = u64_mul(h, l, 0xC4CEB9FE, 0x1A85EC53)
    h, l = u64_xor(h, l, 0, bit32.rshift(h, 1))
    return h, l
end

-- Computes GTA VI's 64-bit model hash (case-insensitive ASCII MurmurHash3_x64_128,

local function model_hash64(name: string): string
    local C1H, C1L = 0x87C37B91, 0x114253D5
    local C2H, C2L = 0x4CF5AD43, 0x2745937F

    local lower = string.lower(name)
    local len = #lower
    local nblocks = math.floor(len / 16)
    local h1h, h1l = 0, 0
    local h2h, h2l = 0, 0

    for i = 0, nblocks - 1 do
        local base = i * 16 + 1
        local b0, b1, b2, b3, b4, b5, b6, b7 = string.byte(lower, base, base + 7)
        local b8, b9, b10, b11, b12, b13, b14, b15 = string.byte(lower, base + 8, base + 15)

        local k1l = b0 + b1 * 256 + b2 * 65536 + b3 * 16777216
        local k1h = b4 + b5 * 256 + b6 * 65536 + b7 * 16777216
        local k2l = b8 + b9 * 256 + b10 * 65536 + b11 * 16777216
        local k2h = b12 + b13 * 256 + b14 * 65536 + b15 * 16777216

        k1h, k1l = u64_mul(k1h, k1l, C1H, C1L)
        k1h, k1l = u64_rotl(k1h, k1l, 31)
        k1h, k1l = u64_mul(k1h, k1l, C2H, C2L)
        h1h, h1l = u64_xor(h1h, h1l, k1h, k1l)
        h1h, h1l = u64_rotl(h1h, h1l, 27)
        h1h, h1l = u64_add(h1h, h1l, h2h, h2l)
        h1h, h1l = u64_mul(h1h, h1l, 0, 5)
        h1h, h1l = u64_add(h1h, h1l, 0, 0x52DCE729)

        k2h, k2l = u64_mul(k2h, k2l, C2H, C2L)
        k2h, k2l = u64_rotl(k2h, k2l, 33)
        k2h, k2l = u64_mul(k2h, k2l, C1H, C1L)
        h2h, h2l = u64_xor(h2h, h2l, k2h, k2l)
        h2h, h2l = u64_rotl(h2h, h2l, 31)
        h2h, h2l = u64_add(h2h, h2l, h1h, h1l)
        h2h, h2l = u64_mul(h2h, h2l, 0, 5)
        h2h, h2l = u64_add(h2h, h2l, 0, 0x38495AB5)
    end

    local tail_start = nblocks * 16 + 1
    local rem = len % 16
    local k1h, k1l = 0, 0
    local k2h, k2l = 0, 0

    for j = 0, rem - 1 do
        local byte_val = string.byte(lower, tail_start + j)
        if j < 4 then
            k1l = bit32.bxor(k1l, bit32.lshift(byte_val, j * 8))
        elseif j < 8 then
            k1h = bit32.bxor(k1h, bit32.lshift(byte_val, (j - 4) * 8))
        elseif j < 12 then
            k2l = bit32.bxor(k2l, bit32.lshift(byte_val, (j - 8) * 8))
        else
            k2h = bit32.bxor(k2h, bit32.lshift(byte_val, (j - 12) * 8))
        end
    end

    if rem > 8 then
        k2h, k2l = u64_mul(k2h, k2l, C2H, C2L)
        k2h, k2l = u64_rotl(k2h, k2l, 33)
        k2h, k2l = u64_mul(k2h, k2l, C1H, C1L)
        h2h, h2l = u64_xor(h2h, h2l, k2h, k2l)
    end
    if rem > 0 then
        k1h, k1l = u64_mul(k1h, k1l, C1H, C1L)
        k1h, k1l = u64_rotl(k1h, k1l, 31)
        k1h, k1l = u64_mul(k1h, k1l, C2H, C2L)
        h1h, h1l = u64_xor(h1h, h1l, k1h, k1l)
    end

    h1h, h1l = u64_xor(h1h, h1l, 0, len)
    h2h, h2l = u64_xor(h2h, h2l, 0, len)
    h1h, h1l = u64_add(h1h, h1l, h2h, h2l)
    h2h, h2l = u64_add(h2h, h2l, h1h, h1l)
    h1h, h1l = u64_fmix64(h1h, h1l)
    h2h, h2l = u64_fmix64(h2h, h2l)
    h1h, h1l = u64_add(h1h, h1l, h2h, h2l)

    return string.format("0x%08X%08X", h1h, h1l)
end

-- ============================================================================
-- Safe GTA VI 1.0.2.1 Native Wrappers (call only inside vise.on_tick)

-- Saved state (vise.storage keeps it in VISE's scripts/.data folder, not in the package).
type Fav = { model: string, brand: string, boost: number }
local key: string = (vise.storage.get("key") :: string?) or DEFAULT_KEY
local favs: { Fav } = (vise.storage.get("favs") :: { Fav }?) or {}
local binding = false
local show_hud = false
local message, message_timer = "", 0

-- Brand guess from the model name; you can change it per car in the window.
local BRANDS = { "bmw", "toyota", "nissan", "honda", "mazda", "subaru", "mercedes", "audi", "porsche", "ford", "chevrolet", "lamborghini", "ferrari", "mitsubishi" }
local function guess_brand(model: string): string
    local m = string.lower(model)
    for _, b in BRANDS do
        if string.find(m, b, 1, true) then return b end
    end
    return "other"
end

local function save()
    vise.storage.set("favs", favs)
    vise.storage.set("key", key)
end

local function say(text: string)
    message = text
    vise.log(text)
    vise.timer.cancel(message_timer)
    message_timer = vise.timer.after(3000, function() message = "" end)
end

local function find_fav(model: string): Fav?
    for _, f in favs do
        if f.model == model then return f end
    end
    return nil
end

-- Work queued by the window (drawing thread) and done in on_tick (natives are only allowed there).
local pending_save = false
local pending_check = false
local installed: { [string]: boolean } = {}

-- Model names come from the hash in the game, so we keep a name lookup for saved favourites.
local hash_to_name: { [string]: string } = {}
for _, f in favs do hash_to_name[model_hash64(f.model)] = f.model end

local cur_name: string? = nil
local current_veh: any = nil
local current_hash: string? = nil
local typed_name = "" -- set from the HUD rename flow; see README for adding names

local function player_vehicle(): any
    local ok_p, ped = pcall(vise.native.call, "PLAYER::PLAYER_PED_ID", "->h")
    if not ok_p or not vise.native.handle_valid(ped) then return nil end
    local ok_v, veh = pcall(vise.native.call, "PED::GET_VEHICLE_PED_IS_USING", "h,b->h", ped, false)
    if not ok_v or not vise.native.handle_valid(veh) then return nil end
    local ok_e, exists = pcall(vise.native.call, "ENTITY::DOES_ENTITY_EXIST", "h->b", veh)
    if not ok_e or not exists then return nil end
    return veh
end

local function apply_preset(veh: any, fav: Fav)
    if fav.boost ~= 0 then
        local ok = pcall(vise.native.call, "VEHICLE::MODIFY_VEHICLE_TOP_SPEED", "h,f32->", veh, fav.boost)
        if ok then say(string.format("%s: +%d%% top speed", fav.model, fav.boost)) end
    end
end

local function check_installed()
    for _, f in favs do
        local ok, yes = pcall(vise.native.call, "STREAMING::IS_MODEL_IN_CDIMAGE", "u64->b", model_hash64(f.model))
        installed[f.model] = ok and yes == true
    end
end

local function key_down_any(): string?
    for _, k in BIND_CANDIDATES do
        if vise.input.just_pressed(k :: any) then return k end
    end
    return nil
end

vise.on_tick(function(_dt)
    if binding then
        local k = key_down_any()
        if k then
            key = k
            binding = false
            save()
            say("Garage key is now " .. k)
        end
        return
    end
    if vise.input.just_pressed(key :: any) then
        show_hud = not show_hud
    end
    if not vise.native.available() then return end

    if pending_check then
        pending_check = false
        check_installed()
    end

    local veh = player_vehicle()
    if veh == nil then
        current_veh, current_hash = nil, nil
        cur_name = nil
        return
    end
    if veh ~= current_veh then
        current_veh = veh
        local ok, h = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", veh)
        current_hash = if ok then string.format("%s", tostring(h)) else nil
        local name = current_hash and hash_to_name[current_hash]
        local fav = name and find_fav(name)
        cur_name = name
        if fav then apply_preset(veh, fav) end
    end

    if pending_save then
        pending_save = false
        local name = string.lower(typed_name)
        if name == "" then
            say("Type the model name first (the name you spawned it with)")
        elseif current_hash and model_hash64(name) ~= string.upper(current_hash) and model_hash64(name) ~= current_hash then
            say("That name doesn't match the car you're in")
        elseif find_fav(name) then
            say(name .. " is already a favourite")
        else
            table.insert(favs, { model = name, brand = guess_brand(name), boost = 0 })
            hash_to_name[model_hash64(name)] = name
            if current_hash then cur_name = name end
            save()
            say("Saved " .. name)
        end
    end
end)

-- ---------------------------------------------------------------- UI ----
-- Clean dark look: near-black panels, white text, one blue accent.
local ACCENT = { 0.30, 0.55, 1.0 }
local tab = "all"              -- selected brand tab
local search = ""              -- search text
local field: "search" | "name" = "search" -- which box the letter keys type into

local function brands_present(): { string }
    local seen, list = {}, { "all" }
    for _, f in favs do
        if not seen[f.brand] then seen[f.brand] = true; table.insert(list, f.brand) end
    end
    return list
end

local function visible(): { Fav }
    local out = {}
    for _, f in favs do
        if (tab == "all" or f.brand == tab) and (search == "" or string.find(f.model, search, 1, true)) then
            table.insert(out, f)
        end
    end
    return out
end

local function cap(s: string): string return string.upper(string.sub(s, 1, 1)) .. string.sub(s, 2) end

local function push_theme()
    vise.ui.push_color("window_bg", 0.07, 0.075, 0.09, 0.97)
    vise.ui.push_color("title_bg", 0.07, 0.075, 0.09, 1)
    vise.ui.push_color("border", 0.16, 0.17, 0.2, 1)
    vise.ui.push_color("text", 0.92, 0.93, 0.95, 1)
    vise.ui.push_color("button", 0.13, 0.14, 0.17, 1)
    vise.ui.push_color("button_hover", ACCENT[1], ACCENT[2], ACCENT[3], 0.85)
end

local function accent_button(label: string): boolean
    vise.ui.push_color("button", ACCENT[1], ACCENT[2], ACCENT[3], 1)
    local hit = vise.ui.button(label)
    vise.ui.pop_color(1)
    return hit
end

local NAME_LETTERS = "abcdefghijklmnopqrstuvwxyz0123456789_"
local function keyboard()
    for i = 1, #NAME_LETTERS do
        local c = string.sub(NAME_LETTERS, i, i)
        if vise.ui.button(" " .. c .. " ##k" .. c) then
            if field == "search" then search ..= c else typed_name ..= c end
        end
        if i % 13 ~= 0 then vise.ui.same_line() end
    end
    if vise.ui.button("Delete ##kb") then
        if field == "search" then search = string.sub(search, 1, -2) else typed_name = string.sub(typed_name, 1, -2) end
    end
    vise.ui.same_line()
    if vise.ui.button("Clear ##kc") then
        if field == "search" then search = "" else typed_name = "" end
    end
end

vise.ui.on_menu(function()
    push_theme()
    vise.ui.window("Garage", function()
        -- Header
        vise.ui.text(string.format("GARAGE   %d cars   key %s", #favs, key))
        vise.ui.same_line()
        if vise.ui.button(if binding then "Press a key..." else "Change key") then binding = true end
        vise.ui.separator()

        -- Brand tabs
        for i, b in brands_present() do
            local label = (if b == "all" then "All" else cap(b)) .. "##tab" .. b
            if b == tab then accent_button(label) elseif vise.ui.button(label) then tab = b end
            if i % 7 ~= 0 then vise.ui.same_line() end
        end
        vise.ui.text("")

        -- Typing: search or name to save
        if field == "search" then accent_button("Search##f1") elseif vise.ui.button("Search##f1") then field = "search" end
        vise.ui.same_line()
        if field == "name" then accent_button("Save as##f2") elseif vise.ui.button("Save as##f2") then field = "name" end
        vise.ui.text(if field == "search"
            then "  Search: " .. (if search == "" then "(type below)" else search)
            else "  Model name: " .. (if typed_name == "" then "(type the spawn name)" else typed_name))
        keyboard()
        if field == "name" then
            if accent_button("Save the car I'm in") then pending_save = true end
        end
        vise.ui.separator()

        -- List
        local list = visible()
        if #list == 0 then
            vise.ui.text(if #favs == 0 then "No cars yet. Spawn one with VISE Menu > Vehicles, then Save as." else "Nothing matches.")
        end
        local remove_at: number? = nil
        for _, f in list do
            local st = installed[f.model]
            local mark = if st == nil then "" elseif st then "   installed" else "   MISSING"
            vise.ui.text(string.format("%s   %s%s", string.upper(f.brand), f.model, mark))
            local b, changed = vise.ui.slider_int("Top speed +%##" .. f.model, f.boost, 0, 100)
            if changed then f.boost = b; save() end
            vise.ui.same_line()
            if vise.ui.button("Remove##" .. f.model) then
                for i, g in favs do if g == f then remove_at = i end end
            end
        end
        if remove_at then table.remove(favs, remove_at); save() end
        vise.ui.separator()
        if vise.ui.button("Check installed") then pending_check = true end
    end, { w = 540, h = 640 })
    vise.ui.pop_color(6)
end)

-- F9 overlay: current car with its picture, then the list for the selected tab.
local IMG_DIR = "vans-cars/"
local function draw_overlay()
    local x, y, w = 24, 80, 320
    local list = visible()
    local rows = math.min(#list, 12)
    local h = 56 + 24 * math.max(rows, 1) + (if cur_name then 190 else 0)
    vise.ui.draw_rect(x, y, w, h, 0.07, 0.075, 0.09, 0.92, 10)
    vise.ui.draw_rect(x, y, 3, h, ACCENT[1], ACCENT[2], ACCENT[3], 1, 0)
    local title = "GARAGE" .. (if tab ~= "all" then "  ·  " .. string.upper(tab) else "")
    vise.ui.draw_text(x + 18, y + 14, title, 1, 1, 1, 1)
    vise.ui.draw_text(x + w - 70, y + 14, key .. " hide", 0.55, 0.57, 0.62, 1)
    local cy = y + 44
    if cur_name then
        local drawn = false
        for _, ext in { ".png", ".jpg" } do
            if not drawn then drawn = vise.ui.draw_image(IMG_DIR .. cur_name .. ext, x + 16, cy, w - 32, 160, 1, 1, 1, 1) end
        end
        if not drawn then
            vise.ui.draw_rect(x + 16, cy, w - 32, 160, 0.12, 0.13, 0.16, 1, 6)
            vise.ui.draw_text(x + 30, cy + 70, "no picture", 0.55, 0.57, 0.62, 1)
        end
        vise.ui.draw_text(x + 16, cy + 166, cur_name, ACCENT[1], ACCENT[2], ACCENT[3], 1)
        cy += 190
    end
    if #list == 0 then
        vise.ui.draw_text(x + 18, cy, if #favs == 0 then "No cars yet (F4 > Garage)" else "Nothing in this tab", 0.55, 0.57, 0.62, 1)
    end
    for i = 1, rows do
        local f = list[i]
        local on = f.model == cur_name
        if on then vise.ui.draw_rect(x + 8, cy - 3, w - 16, 22, ACCENT[1], ACCENT[2], ACCENT[3], 0.18, 4) end
        vise.ui.draw_text(x + 18, cy, f.model, 1, 1, 1, if on then 1 else 0.85)
        vise.ui.draw_text(x + w - 90, cy, string.upper(f.brand), 0.55, 0.57, 0.62, 1)
        cy += 24
    end
end

vise.ui.on_hud(function()
    if message ~= "" then
        vise.ui.draw_rect(24, 24, 420, 36, 0.07, 0.075, 0.09, 0.92, 8)
        vise.ui.draw_rect(24, 24, 3, 36, ACCENT[1], ACCENT[2], ACCENT[3], 1, 0)
        vise.ui.draw_text(38, 32, message, 1, 1, 1, 1)
    end
    if show_hud then draw_overlay() end
end)

vise.log("Addon Car Garage loaded. Press " .. key .. ".")
