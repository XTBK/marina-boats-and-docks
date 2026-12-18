--!strict
-- BOATS & PLANES for GTA VI 1.0.2.1 on VISE 0.6.2 or newer.
-- Buy docks, buy boats in the MARINA app on the phone, and find them tied up in every session.
-- The parts are in scripts\lib\marina\.

local VERSION = "1.0"

local core = require("marina/core")
local store = require("marina/store")
local garage = require("marina/garage")
local shop = require("marina/shop")
local strays = require("marina/strays")
local welcome = require("marina/welcome")
local places = require("marina/places")
local paint = require("marina/paint")
local app = require("marina/app")
local GameUI = require("game_ui")

local NEEDED = {
    "VISE::_CREATE_VEHICLE", "VISE::_ADD_CASH", "VEHICLE::GET_CLOSEST_VEHICLE", "VEHICLE::SET_BOAT_ANCHOR",
    "WATER::GET_WATER_HEIGHT_NO_WAVES", "MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD",
    "PLAYER::_REGISTER_STANDALONE_INTERACTION",
}

local can_run: boolean? = nil
local ready = false
local next_look = 0

-- Boats that were out when the scripts were loaded again (VISE gives them to the new version).
local handed: any = nil
if vise.hot ~= nil then
    local ok, kept = pcall(vise.hot.take)
    if ok then handed = kept end
    pcall(vise.hot.keep, garage.hand_over)
end

local function check(): boolean
    core.log("Boats & Planes " .. VERSION)
    local ok = true
    for _, n in ipairs(NEEDED) do
        if not core.has(n) then
            ok = false
            core.log("MISSING: " .. n)
        end
    end
    if vise.gameui == nil or vise.gameui.save_get == nil then
        ok = false
        core.log("MISSING: VISE's story save data")
    end
    if not ok then
        core.log("the mod is OFF: update VISE")
        core.notice("Boats & Planes is off", "Something it needs is missing. See bin\\vise.log, lines 'marina:'.", 10)
    end
    return ok
end

local function step()
    if not vise.native.available() then return end
    local ped = core.player()
    if ped == nil then return end
    if can_run == nil then can_run = check() end
    if not can_run then return end
    GameUI.update()
    if core.now() >= next_look then
        next_look = core.now() + 0.25
        local ok, loaded = store.sync()
        if loaded or (ready and not ok) then
            garage.forget()
            shop.reset()
            welcome.stop()
        end
        if loaded then
            garage.take_over(handed)
            handed = nil
        end
        ready = ok
        if ready then
            garage.tick(ped)
            paint.tick()
            store.flush()
        end
    end
    if ready then
        paint.step(ped)
        strays.tick(ped)
        shop.tick(ped)
        welcome.tick(ped, places.DOCKS, store.has_dock, garage.ours, 80, 250)
    end
end

local function guarded(name: string, f: () -> ())
    vise.on_tick(function()
        local from = core.clock()
        local ok, err = pcall(f)
        core.took("part " .. name, (core.clock() - from) * 1000)
        if not ok then core.log_once(name .. tostring(err), name .. " error: " .. tostring(err)) end
    end)
end

app.phone.ready = function() return ready end
app.phone.route = shop.route

garage.dress = paint.laid
garage.veiled = paint.veiled

guarded("step", step)
-- How light it is, by VISE's own clock: one line in vise.log after two minutes, then every three.
local next_perf = 120
local function perf_line()
    if core.now() < next_perf then return end
    next_perf = core.now() + 180
    if (vise :: any).perf == nil then return end
    for _, s in ipairs((vise :: any).perf.stats().scripts) do
        if string.find(s.name, "boats_and_planes", 1, true) then
            core.log(string.format("cost a frame: %.3f ms on average, %.2f ms at most, memory %.0f KB", s.avg_ms, s.max_ms, s.memory_kb))
        end
    end
    core.log("over 2 ms: " .. core.slow())
end
guarded("perf", perf_line)

-- The phone app draws from a handler that never waits.
vise.on_tick(function(dt: number)
    if not can_run then return end
    local from = core.clock()
    local ok, err = pcall(app.tick, dt)
    core.took("part phone", (core.clock() - from) * 1000)
    if not ok then core.log_once("app" .. tostring(err), "app error: " .. tostring(err)) end
end)
-- What has to wait for the game runs in a handler of its own.
guarded("work", function()
    if not ready then return end
    garage.work()
end)

vise.on_unload(function(reason: string)
    pcall(paint.let_go, true)
    paint.guard_off() -- (left in order: what was put on last did no harm)
    if reason == "shutdown" then return end
    pcall(app.unload)
    pcall(strays.stop)
    pcall(welcome.stop)
    pcall(shop.reset)
    -- (on a reload the new version has the boats)
    if reason ~= "reload" or vise.hot == nil then pcall(garage.forget) end
end)
