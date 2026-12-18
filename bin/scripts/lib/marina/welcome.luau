--!strict
-- Boats & Planes: at a place of your own you are not a trespasser.
-- Three things, all of them the game's own and all of them given back when you leave:
--  1. the game's timed leave to be in the restricted area you stand in, asked for again and again (it runs out by itself)
--  2. being there, hanging about and making a noise are no crimes there (only for the frame they are asked in)
--  3. the people there take no notice of you, until you start a fight. Never during a mission: its enemies have to fight.
-- With a wanted level nothing is done: the police come as they always do.

local core = require("marina/core")

local M = {}

local LEAVE = 0.25 -- hours of the game's day, half a minute of play; asked for every few seconds
local CALM = 60 -- seconds without a shot or a blow before the people there forget it
local PETTY = { 0xAEDE8E35, 0x6629D2F4, 0xBA4373BD, 0x5011F613 } -- crime_trespassing, _loitering, _invasion, _disturbance
local TAKING = { 0x54B15062, 0x43A9ECA1 } -- crime_theft_plane, crime_theft_vehicle: what you ride there is yours

export type Place = { id: string, name: string, x: number, y: number, z: number }

local here: Place? = nil -- the place of your own you are at
local close = false -- at it, not only on its way in or out
local mine = false -- on something of your own
local next_look, next_leave = 0, 0
local fought = -1e9
local ignored: string? = nil -- who the people take no notice of
local told: { [string]: boolean } = {}

local function on_mission(): boolean
    local ok, v = core.try("VISE::_IS_MISSION_ACTIVE", "->b")
    return not ok or v ~= false -- (not known: nobody is told to look away)
end

local function look_away(ped: string?)
    if ignored == ped then return end
    if ignored ~= nil and core.exists(ignored) then core.try("PLAYER::SET_EVERYONE_IGNORE_PLAYER", "h,b->", ignored, false) end
    ignored = nil
    if ped ~= nil and core.try("PLAYER::SET_EVERYONE_IGNORE_PLAYER", "h,b->", ped, true) then ignored = ped end
end

-- near: metres from the place; far: the same while you are on something of your own (a runway is long)
local function look(ped: string, places: { any }, has: (string) -> boolean, ours: (string) -> boolean, near: number, far: number)
    local was = here
    here, close, mine = nil, false, false
    local x, y, z = core.coords(ped)
    if x == nil or y == nil or z == nil then return end
    for _, d in ipairs(places) do
        local m = core.flat(x, y, d.x, d.y)
        if m < far and math.abs(z - d.z) < 80 and has(d.id) then
            local v = core.using(ped)
            mine = v ~= nil and ours(v)
            if m < near or mine then here, close = d, m < near end
            break
        end
    end
    if here ~= nil then
        local ok, stars = core.try("PLAYER::GET_PLAYER_WANTED_LEVEL", "h->i32", ped)
        if not ok or stars ~= 0 then here = nil end
    end
    if here == nil or here ~= was then next_leave = 0 end
end

function M.tick(ped: string, places: { any }, has: (string) -> boolean, ours: (string) -> boolean, near: number, far: number)
    if core.now() >= next_look then
        next_look = core.now() + 1
        look(ped, places, has, ours, near, far)
        local d = here
        if d ~= nil and core.now() >= next_leave then
            next_leave = core.now() + 4
            if not told[d.id] then
                local _, out = core.try("LAW::_IS_TRESPASSING_IN_ANY_AREA", "h,i32->b", ped, 7)
                core.log(d.name .. ": you are at home here (a trespasser by the game's rules: " .. tostring(out) .. ")")
                told[d.id] = true
            end
            core.try("LAW::_SET_PED_TIMED_LAW_EXEMPTION", "h,u32,f32->", ped, 0, LEAVE)
            local ok, n = core.try("PED::COUNT_PEDS_IN_COMBAT_WITH_TARGET", "h,u32->i32", ped, 0)
            if ok and type(n) == "number" and n > 0 and core.now() - fought > CALM then
                core.log_once("fight " .. d.id, d.name .. ": " .. n .. " still fight you, though you did nothing")
            end
        end
        look_away(if d ~= nil and close and core.now() - fought > CALM and not on_mission() then ped else nil)
    end
    if here == nil then return end
    for _, c in ipairs(PETTY) do core.try("LAW::SUPPRESS_CRIME_THIS_FRAME", "h,u32,i32,i32,i32->", ped, c, 0, 0, -1) end
    if mine then
        for _, c in ipairs(TAKING) do core.try("LAW::SUPPRESS_CRIME_THIS_FRAME", "h,u32,i32,i32,i32->", ped, c, 0, 0, -1) end
    end
    if ignored ~= nil then
        local ok, shot = core.try("PED::IS_PED_SHOOTING", "h->b", ped)
        local ok2, blow = core.try("PED::IS_PED_IN_MELEE_COMBAT", "h->b", ped)
        if (ok and shot == true) or (ok2 and blow == true) then
            fought = core.now()
            look_away(nil)
        end
    end
end

function M.stop()
    look_away(nil)
    here, next_look = nil, 0
end

return M
