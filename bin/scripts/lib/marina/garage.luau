--!strict
-- Boats & Planes: the owned boats in the world. A boat is tied up alongside its dock when the
-- player comes near. Left near one of their docks it is tied up there once they
-- have gone. Left far away it stays where it is, in every session, until they fetch it or pay
-- to have it brought in.

local core
 = require("marina/core")
local catalog = require("marina/catalog")
local places = require("marina/places")
local store = require("marina/store")
local mooring = require("marina/mooring")
local config = require("marina/config")

local M = {}

local NEAR = 150 -- metres from its berth at which a boat is made
local CLOSE = 150 -- metres from a dock of theirs that still count as left at it
local LEFT = 60 -- metres from the boat at which they have gone
local ORDER = 130 -- metres from its dock at which a boat is laid there
local DELIVERY = if config.TEST then config.TEST_DELIVERY else 20 -- seconds from buying to its dock
local IN_SIGHT = 5 -- seconds more it waits for the player to look away
-- The game's search for vehicles (read in its code, 12-17) gives only the kinds asked for: 4096 helicopters,
-- 8192 boats, 16384 planes; cars and motorbikes only when none of those three is asked (without 16384 it
-- never found a plane: three were made on one place). The low bits let more through: 1 police, 2 a
-- mission's (what the mod makes counts as one), 4 the game's own, 8, 16, 32, 64 ones with people in them
-- or getting in (the player too). A search that leaves one out sees nothing there.
local ALL = 28678 + 8 + 16 + 32 + 64 -- every kind but cars, also with somebody in it
local CARS = 127 -- cars and motorbikes, whoever is in them
local FLAGS = { ALL, CARS } -- the search flags tried to find a boat (which one works is logged)

type Live = { ent: string, lx: number?, ly: number?, lz: number?, item: catalog.Item?, used: boolean?, ridden: boolean, anchored: boolean, checks: number?, at: number?, moor: boolean?, told: boolean?, noted: number?, here: boolean?, sat: number? , bring: number? }
local live: { [number]: Live } = {} -- by Owned.n
local retry_at: { [number]: number } = {}
local tries: { [number]: number } = {}
local due: { [number]: number } = {} -- when one just bought may come
local fails: { [number]: number } = {} -- made, but no good

M.NEW = 9 -- the heading of a boat never delivered yet (a real one is within -pi..pi)
M.busy = false -- a boat is being made
M.epoch = 0 -- goes up when another save is loaded; work begun before then is dropped

-- Boats that were taken out of sight and are still in the game. It may clear them away by
-- itself; should it never do so, no more than MOST are ever left: then no new boat is made until
-- some are gone or the game was restarted. (The game has room for 700 vehicles.)
local MOST = 24
local hidden: { [string]: boolean } = {}
local lost_track = 0 -- asked for, taken by the game, and never found
local LOST_MOST = 3
local wrecks: { string } = {} -- taken out once nobody looks and nobody is on them
M.made = 0 -- boats the game agreed to make

function M.leftovers(): number
    local n = lost_track + #wrecks
    for _ in pairs(hidden) do n += 1 end
    return n
end

local function full(): boolean
    return lost_track >= LOST_MOST or M.leftovers() >= MOST
end

-- Takes a boat out of the world. False when somebody is on it.
local function remove(v: string): boolean
    if not core.exists(v) then return true end
    if core.occupied(v) then return false end
    if not hidden[v] then
        -- (the game keeps its own icon on the last one they used: sold or brought back, its icon stayed
        -- on the map, 12-17. So the game forgets it first, as its own scripts do.)
        local ped = core.player()
        if ped ~= nil then
            local ok, last = core.try("PED::_GET_LAST_VEHICLE_PED_WAS_USING", "h->h", ped)
            if ok and last == v then core.try("PED::RESET_PED_LAST_VEHICLE", "h->", ped) end
        end
        -- (that alone left the icon, 12-17 evening: the game also keeps the last one driven, and an icon of
        -- its own on the vehicle. Both go; what each call said is written down once.)
        local ok1, driven = core.try("VEHICLE::GET_LAST_DRIVEN_VEHICLE", "->h")
        local cleared = if ok1 and driven == v then core.try("VEHICLE::CLEAR_LAST_DRIVEN_VEHICLE", "->") else nil
        local ok2, icon = core.try("MAP::GET_BLIP_FROM_ENTITY", "h,i32->i32", v, 0)
        local gone = nil
        if ok2 and type(icon) == "number" and icon ~= 0 then
            local ok3, done = pcall(function() return (require("game_ui") :: any).remove_blip(icon) end)
            gone = ok3 and done == true
        end
        core.log_once("icon off", string.format("put away: the last one driven %s (cleared %s), the game's icon on it %s (taken off %s)", tostring(ok1 and driven == v), tostring(cleared), tostring(icon), tostring(gone)))
        core.vanish(v)
        hidden[v] = true
    end
    return true
end

-- The same for one nobody owns any more: tried again until it works.
local function discard(v: string)
    if not remove(v) then table.insert(wrecks, v) end
end

-- One of the game's own, at a dock. False when there is no room for another leftover.
function M.clear_stray(v: string): boolean
    return not full() and remove(v)
end

local next_sweep = 0
local function clear_wrecks()
    for i = #wrecks, 1, -1 do
        local v = wrecks[i]
        local x, y = nil, nil
        if core.exists(v) then x, y = core.coords(v) end
        if x == nil or y == nil or (not core.in_view(x, y) and remove(v)) then table.remove(wrecks, i) end
    end
    if core.now() >= next_sweep then
        next_sweep = core.now() + 10
        for v in pairs(table.clone(hidden)) do
            if not core.exists(v) then
                hidden[v] = nil
                core.log_once("cleared", "the game clears away boats that were taken out of sight: good")
            end
        end
    end
end

local function is_live(v: string): boolean
    if hidden[v] then return true end
    for _, l in pairs(live) do
        if l.ent == v then return true end
    end
    return false
end

-- ---------------------------------------------------------------------------
-- Water
-- ---------------------------------------------------------------------------
local function water_z(x: number, y: number, z: number): number?
    local b = buffer.create(16)
    local ok, hit = core.try("WATER::GET_WATER_HEIGHT_NO_WAVES", "v3,buf->b", x, y, z, b)
    if not ok or hit ~= true then return nil end
    local w = buffer.readf32(b, 0)
    return if w == w and math.abs(w) < 1000 then w else nil
end

local function ground_z(x: number, y: number, z: number): number?
    local out, normal = buffer.create(16), buffer.create(16)
    local ok, hit = core.try("MISC::GET_GROUND_Z_AND_NORMAL_FOR_3D_COORD", "v3,buf,buf->b", x, y, z, out, normal)
    if not ok or hit ~= true then return nil end
    return buffer.readf32(out, 0)
end

local function closest(x: number, y: number, z: number, radius: number, model: string, flag: number): string?
    local ok, v = core.try("VEHICLE::GET_CLOSEST_VEHICLE", "v3,f32,u64,i32->h", x, y, z, radius, model, flag)
    return if ok and core.exists(v) then v else nil
end

local function find(item: catalog.Item, x: number, y: number, z: number, radius: number): string?
    for _, f in ipairs(FLAGS) do
        local v = closest(x, y, z, radius, item.key, f)
        if v ~= nil and catalog.same_model(item, core.model_of(v)) then
            core.log_once("flag", "boats are found with search flag " .. f)
            return v
        end
    end
    return nil
end

-- What a hull meets at x, y: metres of water, 0 for shore, -1 for a dock to step on.
local function probe_at(d: places.Dock): mooring.Probe
    return function(x: number, y: number): number
        local w = water_z(x, y, d.z + 3)
        if w ~= nil and math.abs(w - d.z) > 8 then w = nil end
        local g = ground_z(x, y, (w or d.z) + 4)
        if w == nil then return if g ~= nil and math.abs(g - (d.z - 1)) < 1.2 then -1 else 0 end
        if g == nil then return 30 end
        if g > w + 0.1 then return if g < w + 3.6 then -1 else 0 end
        return math.max(0, w - g)
    end
end

local shapes: { [string]: { number } } = {} -- the docks read so far
local function shape(d: places.Dock): { number }?
    local g = shapes[d.id]
    if g ~= nil then return g end
    -- the ground is there only once the game has loaded the place
    if ground_z(d.x, d.y, d.z + 1.5) == nil then return nil end
    g = mooring.read(d.x, d.y, probe_at(d), function() WAIT(0) end)
    local dock, water = 0, 0
    for _, v in ipairs(g) do
        if v == -1 then dock += 1 elseif v > 0.7 then water += 1 end
    end
    core.log(string.format("%s read: %d m2 of dock, %d m2 of water", d.name, dock, water))
    if water == 0 or dock == 0 then return nil end -- not all loaded yet: read again later
    shapes[d.id] = g
    return g
end

-- The hull from the game's own measure of the model (it must be loaded).
local sizes: { [string]: mooring.Size } = {}
local function size_of(item: catalog.Item): mooring.Size
    local s = sizes[item.id]
    if s ~= nil then return s end
    s = if item.small then { w = 1.4, l = 3.7, cx = 0, cy = 0 } else { w = 3, l = 8, cx = 0, cy = 0 }
    local lo, hi = buffer.create(16), buffer.create(16)
    if core.try("MISC::GET_MODEL_DIMENSIONS", "u64,buf,buf->", item.key, lo, hi) then
        local x1, x2, y1, y2 = buffer.readf32(lo, 0), buffer.readf32(hi, 0), buffer.readf32(lo, 4), buffer.readf32(hi, 4)
        local w, l = x2 - x1, y2 - y1
        if w == w and l == l and w > 0.3 and l > 0.5 and w < 60 and l < 90 then
            s = { w = w, l = l, cx = (x1 + x2) / 2, cy = (y1 + y2) / 2 }
            core.log(string.format("size of %s: %.1f x %.1f m", item.id, w, l))
        end
    end
    sizes[item.id] = s
    return s
end

-- From the hull's middle to the boat's own point, and back.
local function own_point(x: number, y: number, h: number, s: mooring.Size, back: boolean?): (number, number)
    local k = if back then 1 else -1
    return x + k * (math.cos(h) * s.cx - math.sin(h) * s.cy), y + k * (math.sin(h) * s.cx + math.cos(h) * s.cy)
end

-- Room at a dock: one boat, or two small ones.
function M.room(d: places.Dock, item: catalog.Item, but: store.Owned?): boolean
    if d.big and item.small then return false end
    local taken = 0
    for _, o in ipairs(store.at(d.id)) do
        local i = catalog.get(o.item)
        if o ~= but then taken += if i ~= nil and i.small then 1 else 2 end
    end
    return taken + (if item.small then 1 else 2) <= 2
end

-- Does the boat lie against that dock? nil: the dock is not read yet (the work handler does it).
local BESIDE = 2.5 -- metres between hull and dock that still count as docked
local wanted: { [string]: boolean } = {}
local reads: { [string]: number } = {}
local function alongside(d: places.Dock, item: catalog.Item, v: string, x: number, y: number): boolean?
    local g = shapes[d.id]
    if g == nil then
        if (reads[d.id] or 0) >= 3 then return true end -- it cannot be read: being there is enough
        wanted[d.id] = true
        return nil
    end
    local s, h = size_of(item), core.heading(v)
    local mx, my = own_point(x, y, h, s, true)
    return mooring.alongside(g, d.x, d.y, { x = mx, y = my, h = h, size = s }, BESIDE)
end

-- Boats a dock turned out to have no room for, known once one was tried there.
local big: { [string]: boolean } = {}
function M.too_big(d: places.Dock, item: catalog.Item): boolean
    return big[d.id .. item.id] == true
end

-- The place at the dock for this boat: its own point, the water there and its heading.
-- The second answer is true when the dock was read and has no place for it. (waits)
local function berth(o: store.Owned, item: catalog.Item, d: places.Dock): ({ number }?, boolean)
    local g = shape(d)
    if g == nil then return nil, false end
    local others: { mooring.Other } = {}
    for _, p in ipairs(store.at(d.id)) do
        local i = catalog.get(p.item)
        if p ~= o and i ~= nil and not p.lost and not p.wait then
            local s = size_of(i)
            local x, y = own_point(p.x, p.y, p.h, s, true)
            table.insert(others, { x = x, y = y, h = p.h, size = s })
        end
    end
    local s = size_of(item)
    local spot = mooring.fit(g, d.x, d.y, s, others, probe_at(d), function() WAIT(0) end, d.side)
    if spot == nil then return nil, true end
    local x, y = own_point(spot.x, spot.y, spot.h, s)
    return { x, y, water_z(spot.x, spot.y, d.z + 3) or d.z - 2, spot.h }, false
end

-- ---------------------------------------------------------------------------
-- Making one (waits: only from the work handler)
-- ---------------------------------------------------------------------------
-- As the player's own: unlocked, not stolen, no wanted level for taking it.
local function settle(v: string)
    -- (not claimed with SET_ENTITY_AS_MISSION_ENTITY: a claim cannot be given back by a script
    -- that does not own the boat. Should the game take it away far off, it is made again.)
    core.try("VEHICLE::SET_VEHICLE_DOORS_LOCKED", "h,i32->", v, 1)
    core.try("VEHICLE::SET_VEHICLE_IS_STOLEN", "h,b->", v, false)
end

local function anchor(v: string, on: boolean)
    if on then core.try("VEHICLE::_SET_ANCHOR_DRIFT_DISTANCE", "h,f32->", v, 0) end
    core.try("VEHICLE::SET_BOAT_ANCHOR", "h,b->", v, on)
end

-- Docked the way the game docks its own boats (read in its code, 12-17): no drift, marked as
-- docked, tied also with somebody at the wheel (UNDOCK lets it go), anchor down. VISE's names
-- for two of these are guesses: SET_BOAT_IGNORE_LAND_PROBES sets the docked mark, and
-- _IS_BOAT_FREE_TO_ANCHOR reads it. The game takes the mark only where it allows docking;
-- elsewhere the boat is held by its anchor alone and is free once somebody takes the wheel.
local function docked(v: string): boolean
    local ok, d = core.try("VEHICLE::_IS_BOAT_FREE_TO_ANCHOR", "h->b", v)
    return ok and d == true
end

local function dock(v: string): boolean
    core.try("VEHICLE::_SET_ANCHOR_DRIFT_DISTANCE", "h,f32->", v, 0)
    if not docked(v) then core.try("VEHICLE::SET_BOAT_IGNORE_LAND_PROBES", "h,b->", v, true) end
    local d = docked(v)
    core.try("VEHICLE::SET_BOAT_REMAINS_ANCHORED_WHILE_PLAYER_IS_DRIVER", "h,b,b->", v, d, d)
    core.try("VEHICLE::SET_BOAT_ANCHOR", "h,b->", v, true)
    return docked(v)
end

-- Docked and its anchor down. (UNDOCK lifts the anchor; the mark may stay a while)
local function held_fast(v: string): boolean
    if not docked(v) then return false end
    local ok, a = core.try("VEHICLE::IS_BOAT_ANCHORED", "h->b", v)
    return not ok or a == true
end

local function let_go(v: string)
    core.try("VEHICLE::SET_BOAT_REMAINS_ANCHORED_WHILE_PLAYER_IS_DRIVER", "h,b,b->", v, false, false)
    anchor(v, false)
end

-- Another boat or vehicle where this hull would lie. (hidden ones do not count)
local ANY = "0x0000000000000000"
local function in_way(item: catalog.Item, x: number, y: number, z: number, h: number, but: string?): string?
    local s = size_of(item)
    local mx, my = own_point(x, y, h, s, true)
    for _, k in ipairs({ 0, 0.34, -0.34 }) do
        local px, py = mx - math.sin(h) * s.l * k, my + math.cos(h) * s.l * k
        for _, f in ipairs({ ALL + 1, CARS }) do -- (a car too, and a police boat: the two searches give different kinds)
            local v = closest(px, py, z, math.max(2, s.w / 2 + 1), ANY, f)
            if v ~= nil and v ~= but and not hidden[v] then return v end
        end
    end
    return nil
end

-- May one of the game's own be taken away? (strays.luau says)
M.may_clear = function(_: string): boolean return false end

-- True once nothing lies there; one of the game's own is taken away when nobody sees it.
local function clear_way(item: catalog.Item, x: number, y: number, z: number, h: number, but: string?): boolean
    for _ = 1, 3 do
        local v = in_way(item, x, y, z, h, but)
        if v == nil then return true end
        if is_live(v) or not M.may_clear(v) or not M.clear_stray(v) then return false end
        core.log("a boat of the game's own lay in the berth of " .. item.name .. ": taken away")
        WAIT(100)
    end
    return in_way(item, x, y, z, h, but) == nil
end

-- Put exactly where it belongs and held there: created boats drop in and drift a little.
local function tie_up(v: string, x: number, y: number, h: number, z: number?)
    local cx, cy, cz = core.coords(v)
    if cx == nil or cy == nil or cz == nil then return end
    local turn = math.abs((core.heading(v) - h + math.pi) % (2 * math.pi) - math.pi)
    if z ~= nil and math.abs(cz - z) > 2 then cz = z end
    if core.flat(cx, cy, x, y) > 0.25 or turn > 0.05 or cz == z then
        core.try("ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", v, x, y, cz, false, false, false, 0)
        core.try("ENTITY::SET_ENTITY_HEADING", "h,f32->", v, h)
    end
    local d = dock(v)
    core.log_once("docked " .. tostring(d), if d then "docked the game's own way" else "the game does not allow docking at this spot: held by the anchor")
end

local function wait_for(
secs: number, epoch: number, f: () -> any): any
    local t0 = core.now()
    while core.now() - t0 < secs and epoch == M.epoch do
        local r = f()
        if r then return r end
        WAIT(50)
    end
    return nil
end

local function load(item: catalog.Item, epoch: number): boolean
    core.try("STREAMING::REQUEST_MODEL", "u64,b->", item.key, false)
    return wait_for(10, epoch, function()
        local ok, l = core.try("STREAMING::HAS_MODEL_LOADED", "u64->b", item.key)
        return ok and l == true
    end) == true
end

-- Asked for and not there in time: where. It may still come.
local missed: { { key: string, x: number, y: number } } = {}

-- It came after all.
local function came(item: catalog.Item)
    for i = #missed, 1, -1 do
        if missed[i].key == item.key then
            table.remove(missed, i)
            lost_track = math.max(0, lost_track - 1)
            return
        end
    end
end

-- Makes the boat and returns it once it floats; nil and why when it did not work out, with
-- nothing left behind.
function M.make(item: catalog.Item, x: number, y: number, z: number, h: number): (string?, string?)
    local epoch = M.epoch
    local function done(v: string?, why: string?): (string?, string?)
        core.try("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", item.key)
        if v == nil then core.log(item.name .. " not made: " .. tostring(why)) end
        return v, why
    end
    -- one that was asked for before and came late, or was there before the mod was loaded again
    local there = find(item, x, y, z, 6)
    if there == nil or is_live(there) then
        for _, m in ipairs(missed) do
            local late = if m.key == item.key then find(item, m.x, m.y, z, 8) else nil
            if late ~= nil and not is_live(late) then there = late end
        end
    end
    if there ~= nil and not is_live(there) and not core.occupied(there) and not core.dead(there) and core.in_water(there) then
        came(item)
        settle(there)
        tie_up(there, x, y, h)
        core.log(item.name .. " was there already: taken")
        return there
    end
    -- one was made and cannot be seen: never another on top of it
    for _, m in ipairs(missed) do
        if m.key == item.key and core.flat(x, y, m.x, m.y) < 300 then
            core.log_once("unseen " .. item.id, item.name .. " was made and cannot be seen: no other is made until the game was started again")
            core.notice_once("unseen " .. item.id, item.name, "It did not turn up. Save your game and start it again.")
            return nil, "unseen"
        end
    end
    if full() then
        core.log_once("full", string.format("%d boats are left over: none is made until some are gone", M.leftovers()))
        return nil, "full"
    end
    if not load(item, epoch) then return done(nil, "the model did not load") end
    if not clear_way(item, x, y, z, h) then return done(nil, "another boat is in the way") end

    local answer = wait_for(5, epoch, function()
        if epoch ~= M.epoch then return -1 end
        local ok, r = core.try("VISE::_CREATE_VEHICLE", "u64,v3,f32->i32", item.key, x, y, z + 0.5, h)
        if not ok then return -1 end
        return if r == 0 then nil else r
    end)
    if answer ~= 1 then return done(nil, "the game refused it (" .. tostring(answer) .. ")") end
    M.made += 1
    lost_track += 1
    local v = wait_for(6, epoch, function()
        local f = find(item, x, y, z, 6)
        return if f ~= nil and not is_live(f) then f else nil
    end)
    if v == nil then
        if epoch ~= M.epoch then
            lost_track = math.max(0, lost_track - 1) -- (another save was loaded: it went with the old world)
        else
            table.insert(missed, { key = item.key, x = x, y = y })
        end
        return done(nil, "it was asked for but not found")
    end
    lost_track = math.max(0, lost_track - 1)
    settle(v)
    local okm, mission = core.try("ENTITY::IS_ENTITY_A_MISSION_ENTITY", "h->b", v)
    core.log_once("claimed", "a new boat counts as a mission's: " .. tostring(okm and mission) .. " (if not, the game clears it away by itself)")
    core.try("ENTITY::SET_ENTITY_VISIBLE", "h,b->", v, false) -- seen only once it is tied up (M.adopt)
    tie_up(v, x, y, h)
    local floats = wait_for(4, epoch, function()
        return core.in_water(v)
    end)
    if not floats or core.dead(v) then
        discard(v)
        return done(nil, "it did not land in the water")
    end
    tie_up(v, x, y, h)
    return done(v, nil)
end

-- A boat is painted before it is seen (paint.luau sets this).
M.dress = function(_: store.Owned, _: catalog.Item, _: string) end
M.veiled = function(_: store.Owned): boolean return false end -- (the paint says: not shown before it is painted)
local moving = function(_: number, _: catalog.Item, _: string, _: number, _: number) end -- (set further down)

local function dressed(o: store.Owned, item: catalog.Item, v: string)
    local ok, err = pcall(M.dress, o, item, v)
    if not ok then core.log_once("dress " .. tostring(err), "not painted: " .. tostring(err)) end
end

-- The boat itself while it is out.
function M.entity(o: store.Owned): string?
    local l = live[o.n]
    return if l ~= nil then l.ent else nil
end

-- Hands a boat that was just made to an owner's entry.
function M.adopt(o: store.Owned, v: string)
    local known = live[o.n] ~= nil and live[o.n].ent == v -- (only moved: it is dressed)
    live[o.n] = { ent = v, ridden = o.out, anchored = true, told = o.out, checks = 0, at = core.now() + 2 }
    local its = catalog.get(o.item)
    if its ~= nil then moving(o.n, its, v, o.x, o.y) end
    tie_up(v, o.x, o.y, o.h)
    if o.out then
        -- at anchor in open water, not docked: free as soon as somebody takes the wheel
        core.try("VEHICLE::SET_BOAT_IGNORE_LAND_PROBES", "h,b->", v, false)
        let_go(v)
        anchor(v, true)
    end
    local item = catalog.get(o.item)
    if not known and item ~= nil then dressed(o, item, v) end
    if known or not M.veiled(o) then core.try("ENTITY::SET_ENTITY_VISIBLE", "h,b->", v, true) end
end

-- ---------------------------------------------------------------------------
-- Every quarter second
-- ---------------------------------------------------------------------------
-- ---------------------------------------------------------------------------
-- Brought to where they are
-- ---------------------------------------------------------------------------
local BRING = if config.TEST then 8 else 18 -- seconds from the order to the boat
local bringing: { [number]: { back: () -> (), name: string } } = {} -- those on their way, and what gives the money back
local HEAVY = { Yacht = true, ["Sailing yacht"] = true, Trawler = true, Tug = true }

-- It is not brought after all: the fee goes back.
local function called_off(n: number): boolean
    local sent = bringing[n]
    bringing[n] = nil
    if sent ~= nil then sent.back() end
    return sent ~= nil
end

local function tell_brought(o: store.Owned, item: catalog.Item)
    bringing[o.n] = nil
    core.log(string.format("%s brought to %.1f %.1f", item.name, o.x, o.y))
    core.notice(item.name .. " is here", "It lies at anchor in the water near you. It is marked on your map.", 8)
end

-- The nearest place off the shore with open water deep enough for it: x, y, height, heading.
-- Looked for once, when it is ordered.
function M.water_near(item: catalog.Item, px: number, py: number, pz: number): { number }?
    local s = sizes[item.id] or (if item.small then { w = 1.4, l = 3.7, cx = 0, cy = 0 } elseif HEAVY[item.kind] then { w = 9, l = 38, cx = 0, cy = 0 } else { w = 4, l = 14, cx = 0, cy = 0 })
    local deep = if item.small then 1 elseif s.l < 16 then 1.6 elseif s.l < 26 then 2.6 else 4.5
    local from = if item.small then 7 elseif s.l < 26 then 8 + s.l / 2 else 14 + s.l / 2
    local to = if item.small then 70 elseif s.l < 26 then 120 else 230
    local function depth(x: number, y: number): (number, number)
        local w = water_z(x, y, pz + 3)
        if w == nil or math.abs(w - pz) > 25 then return 0, 0 end
        local b = ground_z(x, y, w + 4)
        return if b == nil then 30 else w - b, w
    end
    local ring, looks = from, 0
    while ring <= to do
        for k = 0, 15 do
            local a = k / 16 * 2 * math.pi
            local x, y = px + math.cos(a) * ring, py + math.sin(a) * ring
            local m, w = depth(x, y)
            if m >= deep and looks < 40 then
                looks += 1 -- (all in one frame: no more than 40 places are measured out)
                local ok = true
                -- the whole hull and a little more, lying along the shore (forward = -sin h, cos h)
                local fx, fy = -math.sin(a), math.cos(a)
                for _, p in ipairs({ { 0.6, 0 }, { -0.6, 0 }, { 0.3, 0.8 }, { 0.3, -0.8 }, { -0.3, 0.8 }, { -0.3, -0.8 } }) do
                    local ax, ay = p[1] * s.l, p[2] * (s.w + 1)
                    if ok and depth(x + fx * ax + fy * ay, y + fy * ax - fx * ay) < deep then ok = false end
                end
                -- open water, not a pool or a pond
                if ok then
                    local open = 0
                    for j = 0, 7 do
                        if open >= 3 then break end
                        local b = j / 8 * 2 * math.pi
                        local r = s.l / 2 + 22
                        if depth(x + math.cos(b) * r, y + math.sin(b) * r) > 0.8 and depth(x + math.cos(b) * r * 2, y + math.sin(b) * r * 2) > 0.8 then open += 1 end
                    end
                    ok = open >= 3
                end
                if ok and in_way(item, x, y, w, a) == nil then return { x, y, w, a } end
            end
        end
        ring *= 1.35
    end
    return nil
end

function M.on_the_way(o: store.Owned): boolean
    return bringing[o.n] ~= nil
end

-- Sends it to a place in the water. back: gives the fee back, should it never get there.
function M.bring(o: store.Owned, item: catalog.Item, at: { number }, back: () -> ())
    M.fresh(o)
    o.out, o.wait, o.lost = true, false, false
    o.x, o.y, o.z, o.h = at[1], at[2], at[3], at[4]
    bringing[o.n] = { back = back, name = item.name }
    due[o.n] = core.now() + BRING
    local l = live[o.n]
    if l ~= nil then l.bring, l.moor, l.checks, l.ridden = due[o.n], nil, nil, false end
    store.write()
end

function M.is_out(o: store.Owned): boolean
    return live[o.n] ~= nil
end

function M.ridden_now(o: store.Owned, ped: string): boolean
    local l = live[o.n]
    return l ~= nil and core.using(ped) == l.ent
end

-- The game remembers the last boat they used: it unloads it when they go away and puts it back
-- when they return (seen in the game, 12-17: it stood inside the one made here). That one is
-- taken as theirs, so there is never a second.
local was: { [string]: number } = {} -- theirs that the game unloaded, and whose it was
-- Where the game unloaded one of theirs: should it put it back there while theirs is somewhere else
-- by now (brought to them, moved, sold), that one is taken away.
type Ghost = { n: number, item: catalog.Item, x: number, y: number, z: number }
local ghosts: { Ghost } = {}
local function left_behind(n: number, item: catalog.Item, x: number, y: number, z: number)
    for _, g in ipairs(ghosts) do
        if g.item == item and core.flat(g.x, g.y, x, y) < 6 then
            g.n = n
            return
        end
    end
    if #ghosts >= 24 then table.remove(ghosts, 1) end
    table.insert(ghosts, { n = n, item = item, x = x, y = y, z = z })
end

local function note_place(n: number, l: Live)
    if l.item ~= nil and l.lx ~= nil and l.ly ~= nil and l.lz ~= nil then left_behind(n, l.item, l.lx, l.ly, l.lz) end
end

-- The mod is about to move theirs while it is still loaded: the game may remember the old place.
local function note_move(n: number, item: catalog.Item, v: string)
    local x, y, z = core.coords(v)
    if x ~= nil and y ~= nil and z ~= nil then left_behind(n, item, x, y, z) end
end

moving = function(n: number, item: catalog.Item, v: string, x: number, y: number)
    local cx, cy = core.coords(v)
    if cx ~= nil and cy ~= nil and core.flat(cx, cy, x, y) > 6 then note_move(n, item, v) end
end

-- What they used that is not theirs (taken from somebody): never cleared away as an extra.
local borrowed: { [string]: boolean } = {}

local function remembered(ped: string): { string }
    local out: { string } = {}
    local ok, a = core.try("PED::_GET_LAST_VEHICLE_PED_WAS_USING", "h->h", ped)
    if ok and type(a) == "string" and core.exists(a) then table.insert(out, a) end
    local ok2, b = core.try("VEHICLE::GET_LAST_DRIVEN_VEHICLE", "->h")
    if ok2 and type(b) == "string" and b ~= a and core.exists(b) then table.insert(out, b) end
    return out
end

-- Is v the one of entry o, put back by the game? x, y: where theirs is, or is to be.
local function put_back(v: string, o: store.Owned, item: catalog.Item, x: number, y: number): boolean
    if is_live(v) or core.dead(v) or not catalog.same_model(item, core.model_of(v)) then return false end
    if was[v] ~= nil then return was[v] == o.n end
    local vx, vy = core.coords(v)
    return vx ~= nil and vy ~= nil and core.flat(vx, vy, x, y) < 6
end

-- The dock of theirs a boat lying at x, y belongs to now: its own first, then the nearest
-- with a free berth for it. nil when it is far from them all.
local function home_for(o: store.Owned, item: catalog.Item, x: number, y: number): places.Dock?
    local best, near = nil :: places.Dock?, CLOSE
    for _, d in ipairs(places.DOCKS) do
        local m = core.flat(x, y, d.x, d.y)
        if d.id == o.dock and m < 40 then return d end
        if m < near and (d.price == 0 or store.has_dock(d.id)) and M.room(d, item, o) and not M.too_big(d, item) then
            best, near = d, m
        end
    end
    return best
end

local function watch(o: store.Owned, item: catalog.Item, d: places.Dock, l: Live, ped: string, px: number, py: number)
    if not core.exists(l.ent) then
        -- taken away by the game: made again where it belongs when they come near
        was[l.ent] = o.n
        note_place(o.n, l)
        live[o.n] = nil
        return
    end
    if core.dead(l.ent) then
        o.lost, o.out = true, false
        live[o.n] = nil
        table.insert(wrecks, l.ent)
        called_off(o.n)
        store.write()
        core.notice(item.name .. " wrecked", "Bring it back at " .. d.name .. " for " .. core.money(catalog.recover(item)) .. ".")
        return
    end
    if l.bring ~= nil then
        -- on its way to them: there in one go, while nobody looks at either place
        if core.using(ped) == l.ent or core.occupied(l.ent) then
            l.bring = nil
            l.ridden = true
            if called_off(o.n) then core.notice(item.name, "Somebody is on it, so it is not brought. You have your money back.", 8) end
            return
        end
        if core.now() < l.bring or (core.in_view(o.x, o.y) and core.now() < l.bring + 8) then return end
        l.bring, l.ridden, l.told = nil, true, true
        note_move(o.n, item, l.ent)
        let_go(l.ent)
        core.try("ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", l.ent, o.x, o.y, o.z, false, false, false, 0)
        core.try("ENTITY::SET_ENTITY_HEADING", "h,f32->", l.ent, o.h)
        anchor(l.ent, true)
        l.anchored = true
        tell_brought(o, item)
        return
    end
    if core.using(ped) == l.ent then
        l.used = true
        local tied = held_fast(l.ent)
        if tied and l.anchored then
            -- still docked: the game's UNDOCK lets it go. Never stuck: let go by itself after a while
            l.sat = l.sat or core.now()
            if l.here or core.now() - l.sat < 25 then return end -- (here: they used the game's DOCK themselves)
            core.log(item.name .. " still docked after 25 s at the wheel: let go")
            tied = false
        end
        l.sat = nil
        if tied and not l.here and core.speed(l.ent) < 1 then
            -- they docked it themselves, with the game's own DOCK button
            local x, y, z = core.coords(l.ent)
            local at = if x ~= nil and y ~= nil then home_for(o, item, x, y) else nil
            if at ~= nil and x ~= nil and y ~= nil and z ~= nil and alongside(at, item, l.ent, x, y) == true then
                M.fresh(o)
                o.dock, o.wait, o.out = at.id, false, false
                o.x, o.y, o.z, o.h = x, y, z, core.heading(l.ent)
                l.ridden, l.anchored, l.moor, l.checks, l.told, l.here = false, true, false, nil, nil, true
                store.write()
                core.log(string.format("%s docked by the player at %s", item.name, at.id))
                core.notice(item.name .. " docked", "Tied up at " .. at.name .. ". Save your game to keep it there.")
                return
            end
        end
        l.ridden, l.moor, l.checks, l.told, l.here = true, false, nil, nil, nil
        -- a save made on the way: near its dock it is docked then, else it is where it was last
        if core.now() >= (l.noted or 0) then
            l.noted = core.now() + 5
            local rx, ry, rz = core.coords(l.ent)
            if rx ~= nil and ry ~= nil and rz ~= nil then
                local out = core.flat(rx, ry, d.x, d.y) > CLOSE
                if out then
                    if not o.out or core.flat(rx, ry, o.x, o.y) > 25 then
                        o.out, o.wait = true, false
                        o.x, o.y, o.z, o.h = rx, ry, rz, core.heading(l.ent)
                        store.write()
                    end
                elseif o.out then
                    o.out, o.wait = false, true
                    M.fresh(o)
                    store.write()
                end
            end
        end
        if l.anchored then
            l.anchored = false
            let_go(l.ent)
        end
        return
    end
    l.sat = nil
    local x, y, z = core.coords(l.ent)
    if x == nil or y == nil or z == nil then return end
    l.lx, l.ly, l.lz, l.item = x, y, z, item
    if l.used and core.using(ped) == nil and core.flat(px, py, x, y) > 6 then
        -- The game is to forget it as the last one they used, as its own scripts do with the cars
        -- they own: else it puts its own icon over ours, and the vehicle back where it once was.
        l.used = nil
        local ok, last = core.try("PED::_GET_LAST_VEHICLE_PED_WAS_USING", "h->h", ped)
        if ok and last == l.ent then
            local done = core.try("PED::RESET_PED_LAST_VEHICLE", "h->", ped)
            core.log_once("forget", "the game forgets it as the last one used: " .. tostring(done))
        end
    end
    if l.ridden then
        -- Off the boat. Against a dock of theirs: docked. Only near one: docked for them once
        -- they have gone. Far from them all: it stays where it is, until it is fetched.
        if core.speed(l.ent) >= 1 then return end
        local at = home_for(o, item, x, y)
        if at == nil then
            if not o.out or core.flat(x, y, o.x, o.y) > 3 then
                o.out, o.wait = true, false
                o.x, o.y, o.z, o.h = x, y, z, core.heading(l.ent)
                store.write()
            end
            if not l.told then
                l.told = true
                anchor(l.ent, true)
                core.log(string.format("%s left out at %.1f %.1f", item.name, x, y))
                core.notice(item.name .. " left here", "Far from your docks. It stays here until you fetch it, or pay to have it brought in.", 8)
            end
            return
        end
        local gone = core.flat(px, py, x, y) > LEFT
        local there = alongside(at, item, l.ent, x, y)
        if not gone and (there ~= true or not core.in_water(l.ent)) then
            if there == false and not l.told then
                l.told = true
                anchor(l.ent, true)
                core.notice(item.name, "It will be tied up at " .. at.name .. " when you leave.")
            end
            return
        end
        local same = at.id == o.dock and not o.out and not o.wait and o.h ~= M.NEW
        local held = there == true and dock(l.ent)
        if held then
            -- docked right where they laid it: it stays just there
            M.fresh(o)
            o.dock, o.wait = at.id, false
            o.x, o.y, o.z, o.h = x, y, z, core.heading(l.ent)
        elseif not same then
            M.fresh(o)
            o.dock, o.wait = at.id, true
            o.x, o.y, o.z, o.h = x, y, z, core.heading(l.ent)
        end
        o.out = false
        -- (its old berth: put there below once nobody looks; a new one is looked for in M.work)
        l.ridden, l.anchored, l.checks, l.told, l.moor = false, true, nil, nil, not same and not held
        if not held then anchor(l.ent, true) end
        store.write()
        core.log(string.format("%s docked %s at %s", item.name, if gone then "for them" else "by hand", at.id))
        if not gone then core.notice(item.name .. " docked", "Tied up at " .. at.name .. ". Save your game to keep it there.") end
    elseif not o.wait and not l.moor and l.checks == nil and core.flat(x, y, o.x, o.y) > 1.5 and not core.in_view(x, y)
        and not core.in_view(o.x, o.y) and not core.occupied(l.ent) then
        moving(o.n, item, l.ent, o.x, o.y)
        tie_up(l.ent, o.x, o.y, o.h, o.z) -- pushed off its berth: back while nobody looks
    elseif l.checks ~= nil and core.now() >= (l.at or 0) then
        -- still where it was tied up? (a few looks after it was laid there)
        local off = core.flat(x, y, o.x, o.y)
        l.checks, l.at = l.checks + 1, core.now() + 4
        if l.checks == 1 then core.log(string.format("%s lies %.2f m from its berth", item.name, off)) end
        if off > 0.6 then tie_up(l.ent, o.x, o.y, o.h) end
        if l.checks >= 4 then l.checks = nil end
    end
end

-- Is this one of the boats we put in the world?
function M.ours(v: string): boolean
    return is_live(v)
end

-- The places where their boats lie: the game is to put none of its own there.
export type Rest = { n: number, x: number, y: number, z: number, h: number, w: number, l: number, ent: string? }
function M.resting(): { Rest }
    local out: { Rest } = {}
    for _, o in ipairs(store.all()) do
        local item, l = catalog.get(o.item), live[o.n]
        if item ~= nil and not o.lost and not o.wait and o.h ~= M.NEW and not (l ~= nil and l.ridden) then
            local s = sizes[item.id] or { w = if item.small then 1.4 else 4, l = if item.small then 3.7 else 14, cx = 0, cy = 0 }
            local x, y = own_point(o.x, o.y, o.h, s, true)
            table.insert(out, { n = o.n, x = x, y = y, z = o.z, h = o.h, w = s.w, l = s.l, ent = if l ~= nil then l.ent else nil })
        end
    end
    return out
end

-- Where it is now if it was left somewhere away from its dock, for its map icon.
function M.left_at(o: store.Owned, ped: string): (number?, number?, number?)
    local l, d = live[o.n], places.get(o.dock)
    if l == nil and o.out and not o.lost then return o.x, o.y, o.z end
    if l == nil or d == nil or not core.exists(l.ent) or core.using(ped) == l.ent then return nil, nil, nil end
    local x, y, z = core.coords(l.ent)
    if x == nil or y == nil or z == nil or core.flat(x, y, d.x, d.y) < 60 then return nil, nil, nil end
    return x, y, z
end

-- Where its map icon goes, docked or left out. nil: none now (a wreck, or they are on it).
function M.icon_at(o: store.Owned, ped: string): (number?, number?, number?)
    if o.lost or M.ridden_now(o, ped) then return nil, nil, nil end
    local l = live[o.n]
    if l ~= nil and core.exists(l.ent) then
        local x, y, z = core.coords(l.ent)
        if x ~= nil then return x, y, z end
    end
    local d = places.get(o.dock)
    if o.wait and d ~= nil then return d.x, d.y, d.z end -- (its berth is not known yet)
    return o.x, o.y, o.z
end

-- Was one asked for at that place, and may it still come? (set further down)
local awaited = function(_: number, _: number): boolean return false end
local function lay_ghosts(ped: string)
    if #ghosts == 0 then return end
    local px, py = core.coords(ped)
    if px == nil or py == nil then return end
    for i = #ghosts, 1, -1 do
        local g = ghosts[i]
        local far = core.flat(px, py, g.x, g.y)
        if far < 160 then
            local o: store.Owned? = nil
            for _, p in ipairs(store.all()) do
                if p.n == g.n then o = p end
            end
            local l = live[g.n]
            -- theirs belongs on that very spot: M.work takes the game's one as theirs
            local here = false
            for _, p in ipairs(store.all()) do
                if p.item == g.item.id and not p.wait and not p.lost and core.flat(p.x, p.y, g.x, g.y) < 6 then
                    here = true
                    l = live[p.n]
                end
            end
            if not here and not awaited(g.x, g.y) then
                local v = find(g.item, g.x, g.y, g.z, 8)
                if v ~= nil and not is_live(v) and not core.dead(v) then
                    if core.using(ped) == v then
                        -- they took that one: it is theirs now, and the other one goes
                        if o ~= nil and o.item == g.item.id and (l == nil or remove(l.ent)) then
                            live[g.n] = { ent = v, ridden = true, anchored = false }
                            dressed(o, g.item, v)
                            o.wait = false
                            core.log(g.item.name .. ": they took the one the game had put back: the other one taken away")
                        end
                        table.remove(ghosts, i)
                    elseif not borrowed[v] and not core.occupied(v) and (far > 12 or not core.in_view(g.x, g.y)) then
                        discard(v)
                        core.log(g.item.name .. ": the game had put it back where it was before: taken away")
                    end
                end
            elseif l ~= nil and core.exists(l.ent) and far < 40 then
                table.remove(ghosts, i) -- theirs is there, and nothing else came
            end
        end
    end
end

local next_twin = 0
local function twins(ped: string)
    local on = core.using(ped)
    if on ~= nil and not is_live(on) and not borrowed[on] then
        -- (one of theirs that the game put back at a place it knows is not borrowed: lay_ghosts sees to it)
        local x, y = core.coords(on)
        local known = false
        for _, g in ipairs(ghosts) do
            if x ~= nil and y ~= nil and core.flat(x, y, g.x, g.y) < 8 then known = true end
        end
        if not known then borrowed[on] = true end
    end
    if core.now() < next_twin or M.busy or (next(live) == nil and next(was) == nil and #ghosts == 0) then return end
    next_twin = core.now() + 1
    for v in pairs(table.clone(borrowed)) do
        if not core.exists(v) then borrowed[v] = nil end
    end
    lay_ghosts(ped)
    for _, v in ipairs(remembered(ped)) do
        for _, o in ipairs(store.all()) do
            local item, l = catalog.get(o.item), live[o.n]
            if item ~= nil and l == nil and was[v] == o.n and not o.lost and not o.wait and put_back(v, o, item, o.x, o.y) then
                -- the very one, back before another was made: as if they had just got off it
                live[o.n] = { ent = v, ridden = true, anchored = false }
                dressed(o, item, v)
                was[v] = nil
                core.log(item.name .. ": put back by the game: taken as theirs")
                break
            end
            if item ~= nil and l ~= nil and l.bring == nil and core.exists(l.ent) then
                local x, y = core.coords(l.ent)
                if x ~= nil and y ~= nil and put_back(v, o, item, x, y) then
                    if remove(l.ent) then
                        local aboard = core.using(ped) == v or core.occupied(v)
                        if aboard then
                            live[o.n] = { ent = v, ridden = true, anchored = false }
                            dressed(o, item, v)
                        else
                            M.adopt(o, v)
                        end
                        was[v] = nil
                        core.log(item.name .. ": the game had put it back too: one of the two taken away")
                    elseif not core.occupied(v) then
                        discard(v) -- (they are on the other one)
                        core.log(item.name .. ": the game had put it back too: the empty one taken away")
                    end
                    break
                end
            end
        end
    end
end

function M.tick(ped: string)
    twins(ped)
    clear_wrecks()
    local px, py = core.coords(ped)
    if px == nil or py == nil then return end
    for _, o in ipairs(store.all()) do
        local item, d, l = catalog.get(o.item), places.get(o.dock), live[o.n]
        if item ~= nil and d ~= nil and l ~= nil then
            watch(o, item, d, l, ped, px, py)
        elseif item ~= nil and l == nil and bringing[o.n] ~= nil and core.now() >= (due[o.n] or 0) + 8 and core.flat(px, py, o.x, o.y) >= NEAR then
            -- they went on meanwhile: it lies where they asked for it, and is made when they come by
            bringing[o.n] = nil
            core.log(item.name .. " waits where it was ordered to")
            core.notice(item.name .. " has arrived", "It lies at anchor where you asked for it. It is marked on your map.", 8)
        end
    end
end

-- A boat on order: water is found for it at its dock first.
local no_water: { [number]: boolean } = {}
local asked: { [number]: { number } } = {} -- where one was asked for, should it come late
awaited = function(x: number, y: number): boolean
    for _, a in pairs(asked) do
        if core.flat(a[1], a[2], x, y) < 12 then return true end
    end
    return false
end
local spots: { [number]: { any } } = {} -- the berth found for one that waits to come
local function deliver(o: store.Owned, item: catalog.Item, d: places.Dock): (string?, boolean?)
    local epoch = M.epoch
    -- (the model is only needed to measure it, once; M.work lets go of it)
    if sizes[item.id] == nil and not load(item, epoch) then
        core.log(item.name .. " not made: the model did not load")
        return nil
    end
    local a = asked[o.n]
    if a ~= nil then
        local late = find(item, a[1], a[2], a[3], 6)
        if late ~= nil and not is_live(late) and not core.occupied(late) and not core.dead(late) and core.in_water(late) then
            came(item)
            settle(late)
            o.x, o.y, o.z, o.h, o.wait = a[1], a[2], a[3], a[4], false
            store.write()
            spots[o.n] = nil
            core.log(item.name .. " came late: taken")
            return late
        end
    end
    local b, no = nil :: { number }?, false
    local known = spots[o.n]
    if known ~= nil and known[1] == d.id then b = known[2] else
        b, no = berth(o, item, d)
        -- (sold, moved or another save loaded while the dock was looked at: nothing is made)
        if epoch ~= M.epoch or o.dock ~= d.id or not o.wait or table.find(store.all(), o) == nil then return nil, true end
        if b ~= nil then spots[o.n] = { d.id, b } end
    end
    if b == nil then
        if no and epoch == M.epoch then
            big[d.id .. item.id] = true
            core.log_once("water " .. d.id .. item.id, "no berth at " .. d.name .. " for " .. item.name)
            if not no_water[o.n] then
                no_water[o.n] = true
                core.notice(item.name, "It does not fit at " .. d.name .. ". Move it to another dock in the MARINA app, or get your money back.", 10)
            end
        end
        return nil
    end
    local x, y, z, h = b[1], b[2], b[3], b[4]
    local l = live[o.n]
    if l ~= nil then
        -- the boat itself is there: moved to its berth while nobody looks
        local cx, cy = core.coords(l.ent)
        if core.in_view(x, y) or cx == nil or cy == nil or core.in_view(cx, cy) or core.occupied(l.ent) then
            retry_at[o.n] = core.now() + 1
            return nil, true
        end
        if not clear_way(item, x, y, z, h, l.ent) then
            retry_at[o.n] = core.now() + 5
            return nil, true
        end
        spots[o.n] = nil
        o.x, o.y, o.z, o.h, o.wait = x, y, z, h, false
        store.write()
        note_move(o.n, item, l.ent)
        tie_up(l.ent, x, y, h, z)
        core.log(string.format("%s moved to its berth at %s", item.name, d.id))
        return l.ent
    end
    -- not in front of their eyes, unless they stand there and wait for it
    if core.in_view(x, y) and core.now() < (due[o.n] or 0) + IN_SIGHT then
        retry_at[o.n] = core.now() + 1
        return nil, true
    end
    asked[o.n] = { x, y, z, h }
    local v = M.make(item, x, y, z, h)
    if v == nil or epoch ~= M.epoch or table.find(store.all(), o) == nil or o.dock ~= d.id then return v end
    local new = o.h == M.NEW
    o.x, o.y, o.z, o.h, o.wait = x, y, z, h, false
    spots[o.n] = nil
    store.write()
    core.log(string.format("%s tied up at %s: %.2f %.2f %.2f facing %.3f", item.name, d.id, x, y, z, h))
    if new then core.notice(item.name .. " delivered", "It is tied up at " .. d.name .. ". Save your game to keep it.", 8) end
    return v
end

-- Brings out the owned boats near the player, one at a time (waits).
function M.work()
    if M.busy then return end
    local ped = core.player()
    if ped == nil then return end
    local px, py = core.coords(ped)
    if px == nil or py == nil then return end
    for id in pairs(wanted) do
        wanted[id] = nil
        local d = places.get(id)
        if d ~= nil then
            M.busy = true
            local ok, g = pcall(shape, d)
            M.busy = false
            if not ok or g == nil then
                reads[id] = (reads[id] or 0) + 1
                WAIT(2000)
            end
            return
        end
    end
    for _, o in ipairs(store.all()) do
        local item, d = catalog.get(o.item), places.get(o.dock)
        local l = live[o.n]
        local near = if o.out then core.flat(px, py, o.x, o.y) < NEAR elseif o.wait or l ~= nil then d ~= nil and core.flat(px, py, d.x, d.y) < ORDER
            else core.flat(px, py, o.x, o.y) < NEAR
        if item ~= nil and d ~= nil and near and not o.lost and (l == nil or l.moor == true)
            and not (o.wait and M.too_big(d, item))
            and core.now() >= math.max(retry_at[o.n] or 0, due[o.n] or 0)
            and not (bringing[o.n] ~= nil and core.in_view(o.x, o.y) and core.now() < (due[o.n] or 0) + 8) then
            M.busy = true
            local epoch, dock, made = M.epoch, o.dock, M.made
            local ok, v, later, why
            if o.wait or l ~= nil then
                ok, v, later = pcall(deliver, o, item, d)
                core.try("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", item.key)
            else
                -- still there from before the mod was loaded again: taken back, not made twice
                local there = find(item, o.x, o.y, o.z, 4)
                for _, v in ipairs(remembered(ped)) do -- (put back by the game, also a little way off)
                    if put_back(v, o, item, o.x, o.y) then there = v end
                end
                if there ~= nil and not is_live(there) and not core.occupied(there) and not core.dead(there) and core.in_water(there) then
                    settle(there)
                    ok, v = true, there
                    came(item)
                    core.log(item.name .. " was still at its berth: taken back")
                else
                    ok, v, why = pcall(M.make, item, o.x, o.y, o.z, o.h)
                end
            end
            M.busy = false
            if not ok then core.log_once("make" .. tostring(v), "error: " .. tostring(v)) end
            if ok and v ~= nil then
                -- sold, moved or another save loaded while it was made: not his any more
                if epoch == M.epoch and o.dock == dock and not o.wait and table.find(store.all(), o) ~= nil then
                    tries[o.n] = nil
                    M.adopt(o, v)
                    asked[o.n] = nil
                    if bringing[o.n] ~= nil then tell_brought(o, item) end
                elseif live[o.n] == nil or live[o.n].ent ~= v then
                    discard(v)
                end
            elseif epoch == M.epoch and later ~= true then
                -- longer between tries each time, so a blocked berth never floods the game
                local t = (tries[o.n] or 0) + 1
                tries[o.n] = t
                retry_at[o.n] = core.now() + math.min(5 * 2 ^ (t - 1), 300)
                if M.made > made then
                    -- one was made and was no good: three of those and it is left alone
                    fails[o.n] = (fails[o.n] or 0) + 1
                    if fails[o.n] >= 3 then
                        retry_at[o.n] = math.huge
                        core.log(item.name .. " given up at " .. d.id)
                        core.notice(item.name, "It cannot be tied up at " .. d.name .. ". Move it to another dock or sell it in the MARINA app.", 10)
                    end
                elseif v == nil and full() then
                    core.notice_once("full", "The docks are busy", "Your boat comes after the game was started again.")
                end
                -- the berth may be blocked for good: another one at the same dock
                local sent = bringing[o.n] ~= nil
                -- (one left out waits there: it is given up only where it was no good, or something lies there for long)
                if t >= 2 and not o.wait and (sent or not o.out or M.made > made or (t >= 5 and why == "another boat is in the way")) then
                    if o.out then
                        -- back to its dock, for nothing; a fee paid to have it brought goes back too
                        called_off(o.n)
                        M.fresh(o)
                        o.out = false
                        core.log(item.name .. ": cannot lie where it was left, back to " .. d.id)
                        core.notice(item.name, if sent then "It could not get to you. It is at its dock, and you have your money back."
                            else "It could not stay where you left it. It is back at " .. d.name .. ".", 8)
                    end
                    o.wait = true
                    store.write()
                end
            end
            return
        end
    end
end

-- Moved to another dock: the waits of the old berth do not count there.
function M.fresh(o: store.Owned)
    bringing[o.n] = nil
    retry_at[o.n], tries[o.n], no_water[o.n], asked[o.n], spots[o.n], fails[o.n], due[o.n] = nil, nil, nil, nil, nil, nil, nil
end

-- Just bought: it takes a while to get there.
function M.ordered(o: store.Owned)
    M.fresh(o)
    due[o.n] = core.now() + DELIVERY
end

-- Is somebody on it?
function M.in_use(o: store.Owned, ped: string): boolean
    local l = live[o.n]
    return l ~= nil and core.exists(l.ent) and (core.using(ped) == l.ent or core.occupied(l.ent))
end

-- Takes one out of the world (sold). False while the player is on it.
function M.put_away(o: store.Owned, ped: string): boolean
    local l = live[o.n]
    if l ~= nil and (core.using(ped) == l.ent or not remove(l.ent)) then return false end
    if l ~= nil then note_place(o.n, l) end
    live[o.n] = nil
    called_off(o.n)
    M.fresh(o)
    return true
end

-- As after the game was started again (for the tests).
function M.forget_places()
    table.clear(ghosts)
    table.clear(borrowed)
end

-- Another save was loaded, or the mod is leaving.
function M.forget()
    -- (the places are kept: the game may put one back there in the other save too)
    table.clear(was)
    table.clear(missed)
    for n, l in pairs(live) do note_place(n, l) end
    M.epoch += 1
    local old = wrecks
    wrecks = {}
    for _, v in ipairs(old) do discard(v) end
    for _, l in pairs(live) do discard(l.ent) end
    live, retry_at, tries, fails, no_water, asked, due, spots, bringing = {}, {}, {}, {}, {}, {}, {}, {}, {}
end

-- The scripts are loaded again while the game runs: the boats that are out go to the new
-- version as they are, so none is deleted, doubled or taken from under the player.
function M.hand_over(): { any }
    local out = {}
    for n, l in pairs(live) do table.insert(out, { n, l.ent, l.ridden, l.anchored, l.moor }) end
    for v in pairs(hidden) do table.insert(out, { "hidden", v }) end
    for _, v in ipairs(wrecks) do table.insert(out, { "wreck", v }) end
    for _ = 1, lost_track do table.insert(out, { "lost" }) end
    -- (and where: never another made there by the new version)
    for _, m in ipairs(missed) do table.insert(out, { "missed", m.key, m.x, m.y }) end
    return out
end

function M.take_over(list: any)
    if type(list) ~= "table" then return end
    local taken: { [string]: boolean } = {}
    for _, h in ipairs(list) do
        if h[1] == "lost" then
            lost_track += 1
        elseif h[1] == "missed" and type(h[2]) == "string" and type(h[3]) == "number" and type(h[4]) == "number" then
            table.insert(missed, { key = h[2], x = h[3], y = h[4] })
        elseif h[1] == "wreck" and core.exists(h[2]) then
            table.insert(wrecks, h[2])
        elseif type(h[1]) == "string" and core.exists(h[2]) then
            hidden[h[2]] = true
        end
    end
    for _, o in ipairs(store.all()) do
        for _, h in ipairs(list) do
            local item = catalog.get(o.item)
            if h[1] == o.n and item ~= nil and not o.lost and core.exists(h[2])
                and catalog.same_model(item, core.model_of(h[2])) then
                live[o.n] = { ent = h[2], ridden = h[3] == true, anchored = h[4] == true, moor = h[5] == true }
                taken[h[2]] = true
                core.log(item.name .. " handed over")
                if M.dress ~= nil then M.dress(o, item, h[2]) end -- (it may have been half done)
            end
        end
    end
    -- one that belongs to nobody in this save is not left lying about
    for _, h in ipairs(list) do
        if type(h[1]) == "number" and not taken[h[2]] and core.exists(h[2]) then table.insert(wrecks, h[2]) end
    end
end

return M
