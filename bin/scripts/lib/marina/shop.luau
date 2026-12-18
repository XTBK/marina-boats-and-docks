--!strict
-- Boats & Planes: the docks' map icons, and the sign at a dock that is for sale.
-- Boats are bought in the MARINA app on the phone, not here.

local core = require("marina/core")
local config = require("marina/config")
local catalog = require("marina/catalog")
local places = require("marina/places")
local store = require("marina/store")
local orders = require("marina/orders")
local garage = require("marina/garage")
local GameUI = require("game_ui")
local Prompt = require("prompt_helpers")

local M = {}

local SHOW = 12 -- metres from the spot where the sign is
local DIR = "boats_and_planes/icons/"
local LOOKS = {
    sale = { image = "dock_sale.png", shape = "bubble_mask.png", rim = 0xF2D2CE, size = 1.0 },
    owned = { image = "dock_owned.png", shape = "disc_mask.png", rim = 0xFFFFFF, size = 1.0 },
    boat = { image = "boat.png", shape = "boat_mask.png", rim = 0x141416, size = 1.15 },
    jetski = { image = "jetski.png", shape = "jetski_mask.png", rim = 0x141416, size = 1.15 },
} :: { [string]: any }

-- The game's own icon of an owned car: a style per owner, which brings the colour, the J or L and
-- when it shows. Its scripts put these pictures on it for a boat, and for the Seashark.
local OWNED = { j = 0x243F1DF5, l = 0x456F5453 } :: { [string]: number } -- blip_style_personal_vehicle_jason, _lucia
local BOAT, JETSKI = 0x525CC367, 0x4F3BE0BA -- blip_boat, blip_ambient_rental_jetski

type Blip = { id: number, look: string, x: number, y: number, at: number }
local styles: { [string]: number } = {} -- 0: not made, the game's plain icon is used
local blips: { [string]: Blip } = {}
local prompts: { [string]: number } = {}
local open_at: places.Dock? = nil

local function style(look: string): number?
    local s = styles[look]
    if s == nil then
        s = 0
        local l = LOOKS[look]
        local ok, sprite, why = pcall(GameUI.map.sprite, "marina_" .. look, { image = DIR .. l.image, shape = DIR .. l.shape,
            fit = "cover", rim = 0, rim_color = l.rim })
        if ok and type(sprite) == "number" then
            local ok2, st, why2 = pcall(GameUI.map.style, "marina_" .. look, { sprite = sprite, size = l.size })
            if ok2 and type(st) == "number" then s = st else why = if ok2 then why2 else st end
        elseif not ok then
            why = sprite
        end
        if s == 0 then core.log("map icon " .. look .. " not made, a plain one is used: " .. tostring(why)) end
        styles[look] = s
    end
    return if s ~= 0 then s else nil
end

local function unblip(key: string)
    local b = blips[key]
    if b ~= nil and b.id ~= 0 then GameUI.remove_blip(b.id) end
    blips[key] = nil
end

-- The blue of the cars Jason and Lucia own, by the game's own name for it.
local BLUE = 0x5C0394D0
local function blip(key: string, look: string, text: string, x: number, y: number, z: number, own: { style: number, sprite: number }?)
    local b = blips[key]
    if b ~= nil and b.look == look .. text and core.flat(b.x, b.y, x, y) < 5 then
        -- still on the map? (looked at now and then: the game may drop one by itself)
        if core.now() < b.at then return end
        b.at = core.now() + (if b.id ~= 0 then 5 else 30)
        if b.id ~= 0 then
            local ok, bx, by = core.try("MAP::GET_BLIP_COORDS", "i32->v3", b.id)
            if not ok or bx ~= 0 or by ~= 0 then return end
            local ok2, there = core.try("MAP::DOES_BLIP_EXIST", "i32->b", b.id)
            if not ok2 or there ~= false then return end
            core.log("map icon of " .. text .. " was gone: made again")
        end
    end
    unblip(key)
    local id, why = GameUI.blip({ coords = { x = x, y = y, z = z }, text = text,
        style = if own ~= nil then own.style else style(look), sprite = if own ~= nil then own.sprite else nil,
        color = if own == nil and string.sub(key, 1, 4) == "boat" then BLUE else nil })
    blips[key] = { id = id or 0, look = look .. text, x = x, y = y, at = core.now() + (if id ~= nil then 5 else 30) } -- (id 0: not made, tried again later)
    if id == nil then core.log_once("blip " .. key, "map icon not made: " .. tostring(why)) end
end

local function close()
    if open_at ~= nil then
        open_at = nil
        GameUI.close_menu()
    end
end

local function offer(d: places.Dock)
    open_at = d
    local ok, why = GameUI.menu({ "Buy " .. d.name .. " for " .. core.money(d.price), "Not now" }, {
        on_select = function(i: number)
            open_at = nil
            if i ~= 1 then return end
            local done, words = orders.buy_dock(d)
            core.notice(if done then d.name .. " is yours" else d.name,
                if done then "One boat or two jet skis fit here. Buy them in the MARINA app on your phone." else words, 8)
        end,
        on_cancel = function() open_at = nil end,
    })
    if not ok then
        open_at = nil
        core.log("menu: " .. tostring(why))
    end
end

local function drop(id: string)
    local p = prompts[id]
    if p ~= nil then
        Prompt.remove(p)
        prompts[id] = nil
    end
end

-- The player's own destination, put on the icon as the map's SET DESTINATION does. The calls say
-- nothing back, so the game is asked a moment later, and a plain point is tried when it did not take.
type Way = { name: string, x: number, y: number, z: number, at: number, point: boolean }
local way: Way? = nil
function M.route(name: string, key: string, x: number, y: number, z: number): boolean
    local b = blips[key]
    local ok = b ~= nil and b.id ~= 0 and GameUI.map.destination.set_blip(b.id) == true
    local point = not ok
    if point then ok = GameUI.map.destination.set_coords({ x = x, y = y, z = z }) == true end
    way = if ok then { name = name, x = x, y = y, z = z, at = core.now() + 0.8, point = point } else nil
    return ok
end

local function check_way(px: number, py: number)
    local w = way
    if w == nil or core.now() < w.at then return end
    way = nil
    local at = GameUI.map.destination.get()
    if at ~= nil and core.flat(at.x, at.y, w.x, w.y) < 40 then
        core.log("waypoint set to " .. w.name .. (if w.point then " (a point)" else " (its icon)"))
    elseif not w.point then
        core.log("waypoint to the icon of " .. w.name .. " did not take: a point is tried")
        if GameUI.map.destination.set_coords({ x = w.x, y = w.y, z = w.z }) == true then
            w.point, w.at = true, core.now() + 0.8
            way = w
        end
    else
        core.log("waypoint to " .. w.name .. " did not take")
        if core.flat(px, py, w.x, w.y) > 100 then core.notice("Waypoint", "The map did not take it. Pick " .. w.name .. " on the map instead.", 6) end
    end
end

local next_blips = 0
local function map_icons(ped: string)
    local seen: { [string]: boolean } = {}
    for _, d in ipairs(places.DOCKS) do
        local mine = orders.mine(d)
        blip(d.id, if mine then "owned" else "sale", if mine then d.name else d.name .. ", for sale " .. core.money(d.price), d.x, d.y, d.z)
        seen[d.id] = true
    end
    local me = if config.MAP_ICONS == "game" then core.who() or "j" else "j"
    for _, o in ipairs(if config.MAP_ICONS == "off" then {} else store.all()) do
        local item = catalog.get(o.item)
        local x, y, z = garage.icon_at(o, ped)
        if item ~= nil and x ~= nil and y ~= nil and z ~= nil then
            local key, ski = "boat" .. o.n, item.kind == "Jet ski"
            if config.MAP_ICONS == "game" then
                local who = o.who or me -- (bought before the owner was kept: whoever is played now)
                blip(key, who .. (if ski then "jetski" else "boat"), "Your " .. item.name, x, y, z,
                    { style = OWNED[who], sprite = if ski then JETSKI else BOAT })
            else
                blip(key, if ski then "jetski" else "boat", "Your " .. item.name, x, y, z)
            end
            seen[key] = true
        end
    end
    for key in pairs(table.clone(blips)) do
        if not seen[key] then unblip(key) end
    end
end

function M.tick(ped: string)
    local x, y, z = core.coords(ped)
    if x == nil or y == nil or z == nil then return end
    if core.now() >= next_blips then
        next_blips = core.now() + 1
        map_icons(ped)
    end
    check_way(x, y)
    local aboard = core.using(ped) ~= nil
    for _, d in ipairs(places.DOCKS) do
        local near = not orders.mine(d) and core.flat(x, y, d.x, d.y) < SHOW and math.abs(z - d.z) < 5 and not aboard
        if open_at == d and not near then close() end
        if near and open_at == nil then
            local p = prompts[d.id]
            if p ~= nil and not Prompt.exists(p) then
                drop(d.id)
                p = nil
            end
            if p == nil then
                local id, why = Prompt.at(d.x, d.y, d.z + 1, "BUY THIS DOCK " .. core.money(d.price))
                if id ~= nil then prompts[d.id] = id else core.log_once("prompt", "button not made: " .. tostring(why)) end
            elseif Prompt.pressed(p) then
                drop(d.id)
                offer(d)
            end
        else
            drop(d.id)
        end
    end
end

-- Another save was loaded.
function M.reset()
    close()
    for id in pairs(table.clone(prompts)) do drop(id) end
    for key in pairs(table.clone(blips)) do unblip(key) end
    next_blips = 0
    way = nil
end

return M
