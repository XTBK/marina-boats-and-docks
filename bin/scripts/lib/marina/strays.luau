--!strict
-- Boats & Planes: the game's own parked boats are kept away from the docks, so what lies
-- there is the player's. Its vehicle spots round a dock are switched off while the player is
-- in the area and on again when they leave. A boat that is there already is taken away only
-- when it is empty, still, out of sight, not part of a mission and never used by the player.

local core = require("marina/core")
local places = require("marina/places")
local garage = require("marina/garage")

local M = {}
local NEAR, FAR = 450, 600 -- metres
local ROUND = 35 -- metres round a dock
local off: { [string]: boolean } = {}
local used: { [string]: boolean } = {} -- what the player has been on: never touched
local next_look, next_sweep, turn = 0, 0, 0

local function spots(d: places.Dock, on: boolean)
    core.try("VEHICLE::SET_ALL_VEHICLE_GENERATORS_ACTIVE_IN_AREA", "v3,v3,b,b->", d.x - ROUND, d.y - ROUND, d.z - 6,
        d.x + ROUND, d.y + ROUND, d.z + 8, on, true)
    off[d.id] = if on then nil else true
    core.log_once("spots " .. d.id .. tostring(on), d.name .. ": the game's own boats " .. (if on then "allowed again" else "kept away"))
end

-- Round each of their own boats too, wherever it lies.
type Zone = { x: number, y: number, z: number, r: number }
local zones: { [number]: Zone } = {}
local function switch(z: Zone, on: boolean)
    core.try("VEHICLE::SET_ALL_VEHICLE_GENERATORS_ACTIVE_IN_AREA", "v3,v3,b,b->", z.x - z.r, z.y - z.r, z.z - 5, z.x + z.r, z.y + z.r, z.z + 5, on, true)
end

local function watch_zones(px: number, py: number, rest: { garage.Rest })
    local keep: { [number]: boolean } = {}
    local freed = false
    for _, b in ipairs(rest) do
        local far, old = core.flat(px, py, b.x, b.y), zones[b.n]
        if far < (if old ~= nil then FAR else NEAR) and (old == nil or core.flat(old.x, old.y, b.x, b.y) < 5) then
            keep[b.n] = true
            if old == nil then
                local z = { x = b.x, y = b.y, z = b.z, r = b.l / 2 + 8 }
                zones[b.n] = z
                switch(z, false)
            end
        end
    end
    for n, z in pairs(table.clone(zones)) do
        if not keep[n] then
            switch(z, true)
            zones[n] = nil
            freed = true
        end
    end
    if freed then -- what that switched on again inside another place is switched off once more
        for _, z in pairs(zones) do switch(z, false) end
        for id in pairs(table.clone(off)) do
            local d = places.get(id)
            if d ~= nil then spots(d, false) end
        end
    end
end

-- in: it sits in one of their boats, so it goes even in plain sight
local function stray(v: string, inside: boolean?): boolean
    if used[v] or garage.ours(v) then return false end
    local okm, mission = core.try("ENTITY::IS_ENTITY_A_MISSION_ENTITY", "h->b", v)
    if not okm or mission == true then return false end
    local okk, model = core.try("ENTITY::GET_ENTITY_MODEL", "h->u64", v)
    if not okk then return false end
    local okb, boat = core.try("VEHICLE::IS_THIS_MODEL_A_BOAT", "u64->b", model)
    if not okb or boat ~= true or core.speed(v) > 0.8 or core.occupied(v) then return false end
    if inside then return true end
    local oks, seen = core.try("ENTITY::IS_ENTITY_ON_SCREEN", "h->b", v)
    return oks and seen == false
end

garage.may_clear = function(v: string): boolean return stray(v) end

-- A boat of the game's own in or against one of theirs. One look a turn, from another side each time.
local side = 0
local function look_round(b: garage.Rest)
    side = (side + 1) % 8
    local a = side * math.pi / 4
    local r = b.l / 2
    local ok, v = core.try("VEHICLE::GET_CLOSEST_VEHICLE", "v3,f32,u64,i32->h", b.x + math.cos(a) * r, b.y + math.sin(a) * r, b.z,
        r + 3, "0x0000000000000000", 28678)
    if not ok or not core.exists(v) or v == b.ent or garage.ours(v) then return end
    local x, y = core.coords(v)
    if x == nil or y == nil then return end
    local dx, dy = x - b.x, y - b.y
    local across = math.abs(dx * math.cos(b.h) + dy * math.sin(b.h))
    local along = math.abs(-dx * math.sin(b.h) + dy * math.cos(b.h))
    local inside = across < b.w / 2 + 0.5 and along < b.l / 2 + 0.5
    if stray(v, inside) and garage.clear_stray(v) then
        core.log("a boat of the game's own taken away from one of theirs" .. (if inside then " (it was inside it)" else ""))
    end
end

local nth = 0
function M.tick(ped: string)
    local on = core.using(ped)
    if on ~= nil then used[on] = true end
    if core.now() < next_look or garage.busy then return end -- (a boat being made is not known as ours yet)
    next_look = core.now() + 0.5
    local px, py = core.coords(ped)
    if px == nil or py == nil then return end
    turn = (turn + 1) % 9
    local rest = garage.resting()
    watch_zones(px, py, rest)
    if #rest > 0 then
        nth = nth % #rest + 1
        local b = rest[nth]
        if b.ent ~= nil and core.flat(px, py, b.x, b.y) < 250 then look_round(b) end
    end
    if core.now() >= next_sweep then
        next_sweep = core.now() + 60
        for v in pairs(table.clone(used)) do
            if not core.exists(v) then used[v] = nil end
        end
    end
    for _, d in ipairs(places.DOCKS) do
        local far = core.flat(px, py, d.x, d.y)
        if far < NEAR and not off[d.id] then spots(d, false) elseif far > FAR and off[d.id] then spots(d, true) end
        if far < 250 then
            -- one ninth of the water round the dock at a time
            local x, y = d.x + (turn % 3 - 1) * 14, d.y + (turn // 3 - 1) * 14
            local ok, v = core.try("VEHICLE::GET_CLOSEST_VEHICLE", "v3,f32,u64,i32->h", x, y, d.z, 10, "0x0000000000000000", 28678)
            if ok and core.exists(v) and stray(v) then
                if garage.clear_stray(v) then core.log("a stray boat taken away at " .. d.name) end
                used[v] = true -- (asked once)
            end
        end
    end
end

function M.stop()
    for _, d in ipairs(places.DOCKS) do
        if off[d.id] then pcall(spots, d, true) end
    end
    for _, z in pairs(zones) do pcall(switch, z, true) end
    zones = {}
end

return M
