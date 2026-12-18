--!strict
-- Boats & Planes: the MARINA tile on the phone's home screen.

local UI = require("ui_kit")
local core = require("marina/core")
local Phone = require("marina/phone")

local M = {}
M.phone = Phone

local ICON = "boats_and_planes/app_icon.png"
local tile = { id = nil :: number?, key = nil :: any, off = false, wait = 90 }

local function open()
    if Phone.is_open() then return end
    local ok, done = pcall(Phone.open)
    if not ok then core.log_once("phone open", "phone: could not open: " .. tostring(done)) end
    if not (ok and done) then core.log("phone: its screen could not be used: not opened") end
end

local function tile_tick()
    if tile.off then return end
    local g = (vise :: any).gameui
    if type(g) ~= "table" or type(g.phone) ~= "table" or type(g.phone.app_add) ~= "function" then
        tile.off = true
        core.log("phone: this VISE puts no tiles on the phone; use the docks' buttons")
        return
    end
    if tile.id == nil then
        tile.wait -= 1
        if tile.wait > 0 then return end
        tile.wait = 600
        local ok, here = pcall(g.available)
        if not (ok and here) then return end
        if tile.key == nil then
            local done, k, why = pcall(g.picture_load, ICON, "boats_and_planes_app_icon")
            if not done or (type(k) ~= "string" and type(k) ~= "number") then
                core.log_once("icon", "phone: the icon did not load: " .. tostring(if done then why else k))
                return
            end
            tile.key = k
        end
        Phone.load_pictures() -- now, so the first opening does not stutter
        local done, n, why = pcall(g.phone.app_add, "boats_and_planes", "MARINA", tile.key)
        if done and type(n) == "number" then
            tile.id = n
            core.log("phone: the MARINA app is on the phone (app " .. n .. ")")
        else
            core.log_once("tile " .. tostring(if done then why else n), "phone: no tile yet: " .. tostring(if done then why else n))
        end
        return
    end
    local done, opened, why = pcall(g.phone.app_poll, tile.id)
    if done and opened == tile.id then
        open()
    elseif done and why == "not_found" then
        tile.id, tile.wait = nil, 60
    end
end

-- Every tick, from a handler that never waits.
function M.tick(dt: number)
    local ok, err = pcall(tile_tick)
    if not ok then core.log_once("tile", "phone: tile failed: " .. tostring(err)) end
    UI.tick(dt)
    Phone.tick(dt)
end

function M.unload()
    if tile.id ~= nil then
        pcall((vise :: any).gameui.phone.app_remove, tile.id)
        tile.id = nil
    end
    pcall(Phone.close)
end

-- For the other app (one surface for both), and for the tests: the tile's own open, and what the page shows.
if vise.exports ~= nil and vise.exports.provide ~= nil then
    pcall(vise.exports.provide, "marina.screen", function(what: string) return Phone.screen(what) end)
    pcall(vise.exports.provide, "marina.open", function()
        open()
        return Phone.is_open()
    end)
    pcall(vise.exports.provide, "marina.state", function() return Phone.state() end)
end

return M
