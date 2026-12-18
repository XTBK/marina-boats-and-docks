--!strict
-- Boats & Planes: paint and upgrades.
-- Looks, wraps, names and numbers are the game's own for that very model (looks.luau); the hull
-- colours are the game's own paints. A boat is dressed once, when it is laid in the water, and
-- when something is chosen in the app: nothing here runs while one just plays.
--
-- In the app a choice is put on the boat first (the trial). The game is then asked whether it
-- is on; only a yes can be paid for. Not kept: the boat is dressed again as it was.

local core = require("marina/core")
local catalog = require("marina/catalog")
local config = require("marina/config")
local labels = require("marina/labels")
local looks = require("marina/looks")
local store = require("marina/store")
local garage = require("marina/garage")
local cash = require("marina/cash")

local M = {}

M.NEAR = 80 -- metres: how close one stands to have a boat painted
local CHECK = 5 -- seconds the game is given to put a part on

local ADD = "VEHICLE::_ADD_MOD_ITEM_TO_VEHICLE"
local REMOVE = "VEHICLE::_REMOVE_MOD_ITEM_FROM_VEHICLE"
local CURRENT = "VEHICLE::_GET_CURRENT_MOD_ITEM_IN_SLOT_ON_VEHICLE"
local IS_ON = "VEHICLE::_IS_MOD_INSTALLED_ON_VEHICLE"

-- Engine stages: { name, power, percent on top speed, part of the boat's price }
M.STAGES = {
    { "Stage 1", 1.2, 4, 0.025 },
    { "Stage 2", 1.4, 8, 0.05 },
    { "Stage 3", 1.65, 12, 0.09 },
}

-- What can be chosen. part: of the boat's price; least, most: in dollars.
export type Group = { id: string, title: string, sub: string, one: string, part: number, least: number, most: number }
M.GROUPS = {
    { id = "look", title = "Paint jobs", sub = "The whole boat, ready-made", one = "Paint job", part = 0.015, least = 200, most = 2500 },
    { id = "hull", title = "Boat colour", sub = "The main paint", one = "Colour", part = 0.01, least = 150, most = 1500 },
    { id = "trim", title = "Second colour", sub = "Stripes and details", one = "Colour", part = 0.006, least = 100, most = 1000 },
    { id = "third", title = "Third colour", sub = "Details, and some wraps", one = "Colour", part = 0.006, least = 100, most = 1000 },
    { id = "seat", title = "Seats", sub = "Seats and trim inside", one = "Colour", part = 0.006, least = 100, most = 1000 },
    { id = "wrap", title = "Wraps", sub = "A print over the paint", one = "Wrap", part = 0.012, least = 200, most = 2000 },
    { id = "art", title = "Graphics", sub = "Small prints on top", one = "Graphic", part = 0.006, least = 100, most = 1000 },
    { id = "name", title = "Boat name", sub = "Painted on the boat", one = "Name", part = 0.001, least = 100, most = 250 },
    { id = "num", title = "Hull number", sub = "The registration number", one = "Number", part = 0.001, least = 50, most = 150 },
    { id = "motor", title = "Motor", sub = "How the motor looks", one = "Motor", part = 0.015, least = 300, most = 3000 },
    { id = "top", title = "Canopy & lights", sub = "What stands on top", one = "Top", part = 0.012, least = 250, most = 2500 },
    { id = "engine", title = "Engine", sub = "More power, higher top speed", one = "Stage", part = 0, least = 400, most = 24000 },
    { id = "strong", title = "Reinforced hull", sub = "Takes harder knocks", one = "Hull", part = 0.03, least = 400, most = 9000 },
} :: { Group }

local function group(id: string): Group
    for _, g in ipairs(M.GROUPS) do
        if g.id == id then return g end
    end
    error("no group " .. id)
end

local function round(v: number): number
    return if v >= 1000 then math.floor(v / 100 + 0.5) * 100 elseif v >= 100 then math.floor(v / 10 + 0.5) * 10 else math.floor(v + 0.5)
end

function M.price(item: catalog.Item, id: string, n: number): number
    local g = group(id)
    local part = if id == "engine" then M.STAGES[n][4] else g.part
    if config.TEST then return math.max(1, n % 3 + 1) end
    local most = if id == "engine" then g.most * M.STAGES[n][4] / M.STAGES[#M.STAGES][4] else g.most
    return round(math.clamp(item.price * part, if id == "engine" then g.least * n else g.least, most))
end

-- ---------------------------------------------------------------------------
-- What there is for a boat
-- ---------------------------------------------------------------------------
export type Choice = { n: number, name: string, c1: number?, c2: number?, hash: number, slot: number?, sub: string?, same: boolean? }

local lists: { [string]: { Choice } } = {}

-- The game crashed while one was put on (12-17, a look put on a boat made in that same second):
-- what is being put on is written down first and crossed out after. Still there at the next
-- start: the game did not live through it, and it is never put on again.
local MARK, BAD = "putting_on", "put_on_bad" -- (the older keys were for whole looks)
local GUARD = 5 -- seconds after the last part
local guard_until: number? = nil
local marked = "" -- what is written down now
local bad: { [string]: boolean } = {}
do
    local ok, list = pcall(vise.storage.get, BAD)
    if ok and type(list) == "string" then
        for k in string.gmatch(list, "[^;]+") do bad[k] = true end
    end
    local ok2, last = pcall(vise.storage.get, MARK)
    if ok2 and type(last) == "string" and last ~= "" then
        bad[last] = true
        local all = {}
        for k in pairs(bad) do table.insert(all, k) end
        pcall(vise.storage.set, BAD, table.concat(all, ";"))
        pcall(vise.storage.set, MARK, "")
        core.log("paint: the game stopped while " .. last .. " was put on: not used any more")
    end
end

local function guard(item: catalog.Item, id: string, n: number)
    guard_until = core.now() + GUARD
    local mark = item.id .. ":" .. id .. ":" .. n
    if mark == marked then return end -- (every set is a file written to disk)
    marked = mark
    pcall(vise.storage.set, MARK, mark)
end

function M.guard_off()
    if guard_until == nil then return end
    guard_until = nil
    marked = ""
    pcall(vise.storage.set, MARK, "")
end

-- The choices of one kind for a model. Choice n is kept in the save by its number, so the
-- order in looks.luau never changes.
-- Can parts be changed on this model? Not where the game does not know a model that has to be loaded
-- first (12-17, the Lure Predator: every motor and canopy was refused): then they are not offered.
local can_change: { [string]: boolean } = {}
local function parts_can(model: string): boolean
    local p = looks.PARTS[model]
    if p == nil then return false end
    if can_change[model] == nil then
        local all = true
        for _, m in ipairs(p.loose or {}) do
            local ok, known = core.try("STREAMING::IS_MODEL_VALID", "u64->b", m)
            if not ok or known ~= true then all = false end
        end
        can_change[model] = all
        if not all then core.log(model .. ": the game does not know the models of its parts, no motors and tops are offered") end
    end
    return can_change[model]
end

function M.choices(item: catalog.Item, id: string): { Choice }
    local key = item.id .. id
    if lists[key] ~= nil then return lists[key] end
    local out: { Choice } = {}
    local m = looks.MODELS[item.id]
    if m ~= nil then
        if id == "look" then
            for k, l in ipairs(looks.PAINTS[item.id] or {}) do
                table.insert(out, { n = l[1], name = "Look " .. k, c1 = l[2], c2 = l[3], hash = l[4][2], slot = l[4][1] })
            end
        elseif id == "hull" then
            for i, c in ipairs(looks.COLOURS) do table.insert(out, { n = i, name = c[1], c1 = c[2], hash = c[3], slot = 0xFDB508CB }) end
        elseif id == "seat" then
            -- (only where its own paint jobs have an inside)
            local rest = looks.REST[item.id]
            if rest ~= nil and table.find(rest.slots, looks.SEATSLOTS[2]) ~= nil then
                for i, c in ipairs(looks.SEATS) do table.insert(out, { n = i, name = c[1], c1 = c[2], hash = c[3][2], slot = looks.SEATSLOTS[2] }) end
            end
        elseif id == "trim" then
            for i, c in ipairs(looks.COLOURS) do
                if c[5] ~= 0 then table.insert(out, { n = i, name = c[1], c1 = c[2], hash = c[5], slot = 0x96853611 }) end
            end
        elseif id == "third" then
            labels.thirds(out)
        elseif id == "motor" or id == "top" then
            local p = if parts_can(item.id) then looks.PARTS[item.id] else nil
            for i, c in ipairs(if p ~= nil and p[id] ~= nil then p[id] else {}) do
                table.insert(out, { n = i, name = if id == "motor" then "Motor " .. i else c[1], hash = if id == "motor" then c else 0 })
            end
        elseif id == "engine" then
            if item.kind ~= "Kayak" then
                for i, s in ipairs(M.STAGES) do table.insert(out, { n = i, name = s[1], hash = 0 }) end
            end
        elseif id == "strong" then
            if item.kind ~= "Kayak" then out[1] = { n = 1, name = "Reinforced hull", hash = 0 } end
        elseif (id == "name" or id == "num") and (looks.SIGN[item.id] == nil or bad[item.id .. ":sign:1"]) then
            -- (they stand on a sign that cannot be made again here: they would not be seen)
        elseif m[id] ~= nil then
            local one = group(id).one
            local seen: { [string]: number } = {}
            for i, h in ipairs(m[id]) do
                local words = looks.TEXT[h]
                if words ~= nil then
                    seen[words] = (seen[words] or 0) + 1
                    if seen[words] > 1 then words = words .. " " .. seen[words] end
                end
                table.insert(out, { n = i, name = words or one .. " " .. i, hash = h, slot = looks.SLOT[id] })
            end
        end
    end
    labels.fill(item.id, id, out)
    for i = #out, 1, -1 do
        if bad[item.id .. ":" .. id .. ":" .. out[i].n] then table.remove(out, i) end
    end
    lists[key] = out
    return out
end

function M.choice(item: catalog.Item, id: string, n: number?): Choice?
    if n == nil then return nil end
    for _, c in ipairs(M.choices(item, id)) do
        if c.n == n then return c end
    end
    return nil
end

-- What lies over what (12-17: the Volatus showed no body colour). From the game's data: a wrap is a coat
-- with a colour of its own over the paint, graphics lie over the wrap; its own shop takes the wrap
-- off when a body colour is put on. So those that came with the paint job make way for what the
-- player chooses below them (dropped). Those the player paid for stay until taken off (over).
local function covers(hash: number?): boolean
    return hash ~= nil and hash ~= 0 and not looks.OPEN[hash]
end

local function chosen(item: catalog.Item, fit: store.Fit, id: string): boolean
    return M.choice(item, id, fit[id]) ~= nil
end

-- Is this print (wrap, art) of the paint job off, for something chosen that it would hide?
function M.dropped(item: catalog.Item, fit: store.Fit, id: string): boolean
    if (id ~= "wrap" and id ~= "art") or chosen(item, fit, id) then return false end
    if not (chosen(item, fit, "hull") or (id == "art" and chosen(item, fit, "wrap"))) then return false end
    local p = labels.look(item.id, fit.look)
    return p ~= nil and covers(p[looks.SLOT[id]])
end

-- A print of their own that hides this kind ("wrap", "art"), or nil.
function M.over(item: catalog.Item, fit: store.Fit, id: string): string?
    for _, top in ipairs(if id == "hull" then { "wrap", "art" } elseif id == "wrap" then { "art" } else {}) do
        local c = M.choice(item, top, fit[top])
        if c ~= nil and covers(c.hash) then return top end
    end
    return nil
end

-- Is this kind of the paint job out of sight, below its own prints or theirs?
local function unseen(item: catalog.Item, fit: store.Fit, id: string): boolean
    if M.over(item, fit, id) ~= nil then return true end
    local p = labels.look(item.id, fit.look)
    if p == nil then return false end
    for _, top in ipairs(if id == "hull" then { "wrap", "art" } elseif id == "wrap" then { "art" } else {}) do
        if not chosen(item, fit, top) and covers(p[looks.SLOT[top]]) and not M.dropped(item, fit, top) then return true end
    end
    return false
end

-- What is on the boat of one kind: chosen for it, or part of its paint job. The choice, and
-- whether it comes from the paint job.
function M.now(item: catalog.Item, fit: store.Fit, id: string): (Choice?, boolean)
    local c = M.choice(item, id, fit[id])
    if c ~= nil then return c, false end
    local p = labels.look(item.id, fit.look)
    if p == nil or M.dropped(item, fit, id) or unseen(item, fit, id) then return nil, false end
    for _, k in ipairs(M.choices(item, id)) do
        if k.slot ~= nil and p[k.slot] == k.hash then return k, true end
    end
    return nil, false
end

-- Was something put over the paint job since? (Picking that paint job again takes it off.)
function M.changed(fit: store.Fit): boolean
    return fit.hull ~= nil or fit.trim ~= nil or fit.third ~= nil or fit.wrap ~= nil or fit.art ~= nil or fit.seat ~= nil
end

-- The choices to show: without those that look like one before them (the one they have stays).
function M.offer(item: catalog.Item, fit: store.Fit, id: string): { Choice }
    local out: { Choice } = {}
    local known = false -- names and numbers: those whose words are not known are left out where others are
    if id == "name" or id == "num" then
        for _, c in ipairs(M.choices(item, id)) do known = known or (looks.TEXT or {})[c.hash] ~= nil end
    end
    for _, c in ipairs(M.choices(item, id)) do
        if not (c.same or (known and c.hash ~= 0 and (looks.TEXT or {})[c.hash] == nil)) or fit[id] == c.n then table.insert(out, c) end
    end
    return out
end

-- Can this one be put back to how it came? (the kinds that lie over the factory look)
function M.has_none(id: string): boolean
    return id ~= "look" and id ~= "motor" and id ~= "top" and id ~= "engine" and id ~= "strong"
end

-- ---------------------------------------------------------------------------
-- Dressing a boat
-- ---------------------------------------------------------------------------
-- Never put on a whole factory look (the game's preset): it also swaps the motor, the canopy, the
-- lights. The game makes such a part as a thing of its own without asking whether its model is
-- loaded, and it crashed on that twice (12-17, read in the game's code). Put on here are only
-- pieces without any model in the game's own data (looks.luau), and of those with a model only
-- motors and tops, once the models the game does not ask about are loaded (ready, below).
type Piece = { slot: number, hash: number, id: string, n: number, part: boolean?, off: boolean? } -- hash 0: nothing in that slot
local MOTOR = 0xBE7E6E4D
local SIGN = 0x31168094
local FONT, DARK, LIGHT = 0x578DE5E6, 0x5E87BE7F, 0x578AB018 -- the colour of the lettering
local LETTERS = { [0x316CE5E1] = true, [0x1A98695D] = true, [FONT] = true }
local WEAR = 0x5F826643 -- old and scratched: never on one of theirs
-- Taken off where neither the look nor a choice has one, or what the game gave it at random (and the
-- look before this one) would stay: second to fifth paint with their shine, wrap, graphics, name,
-- number, lettering, flight number.
local CLEAR = { 0x96853611, 0x7F520968, 0x5A3D8325, 0x05271C29, 0xE2A9482F, 0x68DBE4F2, 0xCA4430C4, 0x69D2023B,
    0x805D8F10, 0x46268FEE, 0x316CE5E1, 0x1A98695D, 0x578DE5E6, 0xD73595A6, WEAR }

local function wanted(item: catalog.Item, fit: store.Fit): { Piece }
    local out: { Piece } = {}
    local at: { [number]: number } = {}
    local function set(slot: number, hash: number, id: string, n: number)
        if slot == 0 or (hash == 0 and at[slot] ~= nil) then return end
        local p = { slot = slot, hash = hash, id = id, n = n }
        if at[slot] ~= nil then
            out[at[slot]] = p
        else
            table.insert(out, p)
            at[slot] = #out
        end
    end
    if M.choice(item, "look", fit.look) ~= nil then
        for _, l in ipairs(looks.PAINTS[item.id]) do
            if l[1] == fit.look then
                for i = 1, #l[4], 2 do set(l[4][i], l[4][i + 1], "look", l[1]) end
                local rest = looks.REST[item.id]
                if rest ~= nil and rest[l[1]] ~= nil then
                    for i, slot in ipairs(rest.slots) do set(slot, rest[l[1]][i], "rest", l[1]) end
                end
            end
        end
    end
    if M.choice(item, "hull", fit.hull) ~= nil then
        local n = fit.hull :: number
        set(0xFDB508CB, looks.COLOURS[n][3], "hull", n)
        set(0xACE68306, looks.COLOURS[n][4], "hull", n)
        if looks.SIGN[item.id] ~= nil then -- lettering that can be read on it
            local c = looks.COLOURS[n][2]
            local bright = (c // 65536) * 0.3 + (c // 256 % 256) * 0.59 + (c % 256) * 0.11
            set(FONT, if bright > 110 then DARK else LIGHT, "font", n)
        end
    end
    if M.choice(item, "trim", fit.trim) ~= nil then
        local n = fit.trim :: number
        set(0x96853611, looks.COLOURS[n][5], "trim", n)
        set(0x7F520968, looks.COLOURS[n][6], "trim", n)
    end
    if M.choice(item, "third", fit.third) ~= nil then
        local n = fit.third :: number
        set(0x5A3D8325, looks.THIRD[n][1], "third", n)
        set(0x05271C29, looks.THIRD[n][2], "third", n)
    end
    local seat = M.choice(item, "seat", fit.seat)
    if seat ~= nil then
        for i, slot in ipairs(looks.SEATSLOTS) do set(slot, looks.SEATS[seat.n][3][i], "seat", seat.n) end
    end
    for id, slot in pairs(looks.SLOT) do
        local c = if id == "engine" then nil else M.choice(item, id, fit[id])
        if c ~= nil then set(slot, c.hash, id, c.n) end
    end
    -- the prints of the paint job that would hide what was chosen
    for _, id in ipairs({ "wrap", "art" }) do
        if M.dropped(item, fit, id) then
            local by = if chosen(item, fit, "hull") then "hull" else "wrap"
            local slot = looks.SLOT[id]
            local p: Piece = { slot = slot, hash = 0, id = by, n = fit[by] or 0, off = true }
            if at[slot] ~= nil then out[at[slot]] = p end
        end
    end
    if #out > 0 and out[1].id ~= "off" and M.choice(item, "look", fit.look) ~= nil then
        for _, slot in ipairs(CLEAR) do set(slot, 0, "off", 0) end
    end
    -- what has a model comes last: first off, from the top down, then on, from the bottom up
    local parts = looks.PARTS[item.id]
    if parts ~= nil then
        local motor, top = M.choice(item, "motor", fit.motor), M.choice(item, "top", fit.top)
        if motor ~= nil then table.insert(out, { slot = MOTOR, hash = motor.hash, id = "motor", n = motor.n, part = true }) end
        if top ~= nil then
            local has = parts.top[top.n][2]
            for i = #parts.slots, 1, -1 do
                if has[i] == 0 then table.insert(out, { slot = parts.slots[i], hash = 0, id = "top", n = top.n, part = true }) end
            end
            for i, slot in ipairs(parts.slots) do
                if has[i] ~= 0 then table.insert(out, { slot = slot, hash = has[i], id = "top", n = top.n, part = true }) end
            end
        end
    end
    return out
end

M._wanted = wanted -- (for the tests)

local function there(v: string, slot: number): number
    local ok, r = core.try(CURRENT, "h,u32->u32", v, slot)
    return if ok and type(r) == "number" and r ~= 0xFFFFFFFF and r ~= -1 then r else 0
end

local last_put: { [string]: { [number]: number } } = {} -- what was put on last, by slot

-- What this mod put in a slot that the game does not read back, if the game still has it on: a tried-on
-- wrap stayed on for good (12-17) because nothing said it was there to be taken off.
local TRUST = false -- (tried 12-17: what the game loses of the paint was then not put on again)
local function left_on(v: string, slot: number): number
    local mine = last_put[v]
    local h = if mine ~= nil then mine[slot] else nil
    if h == nil or h == 0 then return 0 end
    local ok, r = core.try(IS_ON, "h,u32->b", v, h)
    return if ok and r == true then h else 0
end

-- (asking the game about one piece takes it about 20 ms, 12-17: 964 times in one session. So what this
-- mod put on itself is not asked about again; `ask` is for what the player is looking at.)
local function on_it(v: string, p: Piece, ask: boolean?): boolean
    local now = there(v, p.slot)
    if now ~= 0 then return now == p.hash end
    if p.hash == 0 then return left_on(v, p.slot) == 0 end
    local mine = last_put[v]
    if TRUST and not ask and mine ~= nil and mine[p.slot] == p.hash then return true end
    local ok, r = core.try(IS_ON, "h,u32->b", v, p.hash)
    return ok and r == true
end

-- Work done on it: the engine and the hull.
local function work(v: string, id: string, n: number)
    if id == "engine" then
        local s = M.STAGES[n]
        core.try("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE", "h,f32->", v, s[2])
        core.try("VEHICLE::MODIFY_VEHICLE_TOP_SPEED", "h,f32->", v, s[3])
    elseif id == "strong" then
        core.try("VEHICLE::SET_VEHICLE_STRONG", "h,b->", v, true)
    end
end

-- A job brings one to how it should be: only what differs is put on, a few pieces at a time; then
-- it is looked over again, for what the game did not take the first time.
local SETTLE = 4 -- seconds a new one is left alone
local AGAIN = 1 -- seconds until it is looked over
local PASSES = 4
-- The game can take long over one piece (12-17: about 40 ms, and it does not draw meanwhile). So
-- one piece a frame at most, and the next only after a rest that is as much longer as it took.
local REST_NEW, REST_LOOK = 6, 1.5 -- times what it took: a new one being painted, one tried on
local REST_MIN = 0.05 -- seconds
local SURE = 0.5 -- seconds until what is looked at is asked for again, if it is not on
local READ = 0.002 -- seconds of looking at pieces in one frame
local LOOKS = 12 -- and as many looked at: the work is spread over several frames
local PART = 0.5 -- seconds after one that has a model
local SEEN = 140 -- metres: further off the game may not have all of it loaded
type Job = { o: store.Owned, item: catalog.Item, ent: string, fit: store.Fit, want: { Piece }, i: number, pass: number, put: number, at: number, must: { [number]: boolean }, new: boolean, asked: number?, no_parts: boolean?, sign: number?, mesh: number?, tries: number?, made: number?, met: boolean?, front: number?, work: boolean?, last: number?, sure: number?, veil: boolean?, began: number? }
local jobs: { [number]: Job } = {}
local told: { [string]: boolean } = {}

-- A few models have a piece that the game makes as a thing of its own (PARTS.loose), and which
-- piece that is changes with the top. It does not ask whether the model is loaded. So no part is
-- changed until all of those are, and what the new parts are made of too; they are held until well
-- after. The game does not load them: the parts stay as they are, only the paint goes on.
local HOLD = 20 -- seconds after the last change
local WAIT = 12 -- seconds they may take to load
local held: { [string]: number } = {}
local asked_for: { [number]: number } = {} -- parts the game was told to get, as its own shop does

local function ready(j: Job): boolean
    local parts = looks.PARTS[j.item.id]
    local sign = if j.sign ~= nil then looks.SIGN[j.item.id] else nil
    if (parts == nil and sign == nil) or j.no_parts then return true end
    local all = true
    local function hold(m: string, must: boolean)
        local ok, known = core.try("STREAMING::IS_MODEL_VALID", "u64->b", m)
        if not ok or known ~= true then
            -- (what a part is made of is not always a model of its own: then the game sees to it)
            if must then
                j.no_parts = true
                core.log_once("loose " .. m, "the game does not know the model " .. m .. ": parts are left as they are")
            end
            return
        end
        core.try("STREAMING::REQUEST_MODEL", "u64->", m)
        held[m] = core.now() + HOLD
        local ok2, there_now = core.try("STREAMING::HAS_MODEL_LOADED", "u64->b", m)
        if not ok2 or there_now ~= true then all = false end
    end
    local function get(piece: number, models: { string })
        if asked_for[piece] == nil then
            core.try("VEHICLE::_PRELOAD_MOD_ITEM_ASSET", "u32->", piece)
            all = false -- (it has until the next time to begin)
        end
        asked_for[piece] = core.now() + HOLD
        for _, m in ipairs(models) do hold(m, false) end
    end
    if parts ~= nil then
        for _, m in ipairs(parts.loose or {}) do hold(m, true) end
        for _, p in ipairs(j.want) do
            if p.part and p.hash ~= 0 then get(p.hash, parts.models[p.hash] or {}) end
        end
    end
    if sign ~= nil then
        for _, s in ipairs(sign) do get(s[1], { s[2] }) end
    end
    if all or j.no_parts then
        j.asked = nil
        return true
    end
    j.asked = j.asked or core.now()
    if core.now() - j.asked > WAIT then
        j.no_parts = true
        core.log(j.item.name .. ": models not loaded in time, parts are left as they are")
        return true
    end
    return false
end

-- The models that are not needed any more (all of them when the mod stops).
function M.let_go(all: boolean?)
    if all and guard_until ~= nil then return end -- (something was put on a moment ago: the game may still be at it)
    for m, at in pairs(held) do
        if all or core.now() >= at then
            held[m] = nil
            core.try("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", m)
        end
    end
    for h, at in pairs(asked_for) do
        if all or core.now() >= at then
            asked_for[h] = nil
            core.try("MISC::_RELEASE_ITEM_ASSET", "u32->", h)
        end
    end
end

-- The next pieces; true once all of them were gone through this time.
local function note(v: string, slot: number, hash: number)
    last_put[v] = last_put[v] or {}
    last_put[v][slot] = hash
end

local function some(j: Job, parts_ready: boolean): boolean
    local done, seen = 0, 0
    local from = core.clock()
    while j.i <= #j.want do
        if seen >= LOOKS or (seen > 0 and core.clock() - from > READ) then
            j.put += done
            return false
        end
        -- what is looked at is made sure of before the rest of it is gone over
        if j.pass == 1 and j.front ~= nil and j.front > 0 and j.i == j.front + 1 and (j.sure or 0) < 2 then
            j.sure = (j.sure or 0) + 1
            if j.sure == 1 then
                j.at = core.now() + SURE
            else
                for k = 1, j.front do
                    if not on_it(j.ent, j.want[k]) then
                        j.i = 1
                        break
                    end
                end
            end
            j.put += done
            return false
        end
        seen += 1
        local p = j.want[j.i]
        j.i += 1
        if p.part and j.no_parts then continue end
        -- (one changed a moment ago is put on whatever the game says, unless it is the same again)
        local mine = last_put[j.ent]
        if (j.pass == 1 and j.sure ~= 2 and j.must[p.slot] and (mine == nil or mine[p.slot] ~= p.hash)) or not on_it(j.ent, p) then
            if p.part and (done > 0 or not parts_ready) then
                j.i -= 1 -- (a part goes on by itself, and not before its models are there)
                j.put += done
                return false
            end
            if LETTERS[p.slot] and (p.hash ~= 0 or there(j.ent, p.slot) ~= 0) then j.sign = 1 end
            if p.hash ~= 0 then
                guard(j.item, if p.id == "rest" then "look" elseif p.id == "font" then "hull" else p.id, p.n)
                core.try(ADD, "h,u32->", j.ent, p.hash)
                done += 1
                note(j.ent, p.slot, p.hash)
            else
                local old = there(j.ent, p.slot)
                if old == 0 then old = left_on(j.ent, p.slot) end
                if old ~= 0 then
                    if p.part then guard(j.item, p.id, p.n) end
                    core.try(REMOVE, "h,u32->", j.ent, old)
                    done += 1
                    note(j.ent, p.slot, 0)
                end
            end
            if p.part and done > 0 then
                j.put += done
                j.at = core.now() + PART
                return j.i > #j.want
            end
            if done > 0 then
                if j.pass == 1 and (j.front == nil or j.i - 1 <= j.front) then j.last = core.now() end -- (what is looked at, not the rest)
                j.put += done
                j.at = core.now() + math.max(REST_MIN, (core.clock() - from) * (if j.new then REST_NEW else REST_LOOK))
                return j.i > #j.want
            end
        end
    end
    j.put += done
    return true
end

-- The name and the number stand on a piece of their own, and it keeps the words it was made with
-- (seen in the game 12-17: the new name was on, the old one stayed to be read). So after a change it
-- is taken off and put on again, and what was on when it was made is kept: as long as that is not
-- what is on now, it is made again. True while that is not done.
local made_with: { [string]: string } = {} -- by vehicle
local made_at: { [string]: number } = {}
local no_sign: { [number]: boolean } = {} -- by number in the save: the words last put on cannot be seen
local REMAKES = 3 -- in one job

local function words(v: string): string
    local s = ""
    for slot in pairs(LETTERS) do s ..= string.format("%x=%x ", slot, there(v, slot)) end
    return s
end

local function blank(v: string): boolean -- the game does not say what is on it
    return there(v, 0xFDB508CB) == 0 and there(v, MOTOR) == 0 and there(v, SIGN) == 0
end

local function new_sign(j: Job): boolean
    local all = looks.SIGN[j.item.id]
    if all == nil then return false end
    if j.sign == nil then
        local was = made_with[j.ent]
        if was == nil or was == words(j.ent) or (j.made or 0) >= REMAKES then return false end
        j.sign = 1
    end
    local function give_up(): boolean
        j.sign = nil
        j.made = REMAKES
        no_sign[j.o.n] = true
        return false
    end
    if bad[j.item.id .. ":sign:1"] then return give_up() end
    if not ready(j) then return true end
    if j.no_parts then return give_up() end
    local now = there(j.ent, SIGN)
    if j.sign == 1 then
        -- (the one put on a moment ago may not be there to be seen yet)
        if made_at[j.ent] ~= nil and core.now() < made_at[j.ent] + PART * 2 then
            j.at = made_at[j.ent] + PART * 2
            return true
        end
        j.mesh = j.mesh or all[1][1]
        for _, s in ipairs(all) do
            if s[1] == now then j.mesh = now end
        end
        j.sign, j.tries, j.at = 2, 0, core.now() + PART
        if now ~= 0 then
            guard(j.item, "sign", 1)
            core.try(REMOVE, "h,u32->", j.ent, now)
        end
        return true -- (the words need a moment too, before it is made again)
    end
    j.at = core.now() + PART
    j.tries = (j.tries or 0) + 1
    if j.sign == 2 then
        if now ~= 0 and j.tries <= 4 then
            core.try(REMOVE, "h,u32->", j.ent, now)
            return true
        end
        for _, p in ipairs(j.want) do
            if LETTERS[p.slot] and j.tries <= 6 and not on_it(j.ent, p) then
                if j.tries == 4 and p.hash ~= 0 then core.try(ADD, "h,u32->", j.ent, p.hash) end
                return true -- (its words are not on yet)
            end
        end
        j.sign, j.tries = 3, 0
    elseif now == j.mesh then
        j.sign = nil
        j.made = (j.made or 0) + 1
        no_sign[j.o.n] = nil
        return made_with[j.ent] ~= words(j.ent) and j.made < REMAKES -- (then once more, the next time)
    elseif j.tries > 5 then
        return give_up()
    end
    guard(j.item, "sign", 1)
    made_with[j.ent], made_at[j.ent] = words(j.ent), core.now()
    core.try(ADD, "h,u32->", j.ent, j.mesh)
    return true
end

-- The game gives a new one any motor and top: it keeps the ones it was first seen with.
local function first_parts(j: Job)
    local sign = looks.SIGN[j.item.id]
    if blank(j.ent) then return end -- (asked again the next time it is looked over)
    j.met = true
    if sign ~= nil and there(j.ent, SIGN) == 0 then j.sign = 1 end
    local parts = looks.PARTS[j.item.id]
    if parts == nil then return end
    local changed = false
    if parts.motor ~= nil and M.choice(j.item, "motor", j.o.fit.motor) == nil then
        local now = there(j.ent, MOTOR)
        for _, c in ipairs(M.choices(j.item, "motor")) do
            if c.hash == now or not changed then j.o.fit.motor = c.n changed = true end
            if c.hash == now then break end
        end
    end
    if parts.top ~= nil and M.choice(j.item, "top", j.o.fit.top) == nil then
        local best = -1
        for _, c in ipairs(M.choices(j.item, "top")) do
            local same = 0
            for i, slot in ipairs(parts.slots) do
                if there(j.ent, slot) == parts.top[c.n][2][i] then same += if i == 1 then 10 else 1 end
            end
            if same > best then best = same j.o.fit.top = c.n changed = true end
        end
    end
    if changed then
        j.fit = table.clone(j.o.fit)
        j.want = wanted(j.item, j.fit)
        store.write()
    end
end

-- A new one is made in a look the game picks, and was seen changing colour (12-17). So it is shown only once
-- its paint is on: after the first going-over, or after VEIL seconds whatever happened.
local VEIL = 8
local function unveil(j: Job)
    if not j.veil then return end
    j.veil = nil
    core.try("ENTITY::SET_ENTITY_VISIBLE", "h,b->", j.ent, true)
end

local function go(n: number, j: Job)
    j.began = j.began or core.now()
    if j.new and j.i == 1 and not j.met then first_parts(j) end
    if not some(j, ready(j)) then return end
    -- (the sign after the look-over: what the game lost of the paint is not kept waiting by it)
    if (j.pass > 1 or j.put == 0) and new_sign(j) then return end
    if j.pass == 1 and (j.new or j.work) then
        for _, id in ipairs({ "engine", "strong" }) do
            if M.choice(j.item, id, j.o.fit[id]) ~= nil then work(j.ent, id, j.o.fit[id] :: number) end
        end
    end
    -- (what was asked a moment before this job may only come now: then it is always looked over once)
    if (j.put == 0 and (j.pass > 1 or next(j.must) == nil)) or j.pass >= PASSES then
        if j.new and not told[j.item.id] then
            told[j.item.id] = true
            local off = 0
            for _, p in ipairs(j.want) do
                local now = there(j.ent, p.slot) -- (only what the game reads back: asking about each took over half a second at once, 12-17)
                if now ~= 0 and now ~= p.hash then off += 1 end
            end
            core.log_once("dressed " .. j.item.id, string.format("%s dressed: look %d, %d pieces, %d of them not on by the game's count", j.item.name, j.fit.look or 0, #j.want, off))
        end
        unveil(j)
        jobs[n] = nil
        return
    end
    unveil(j)
    j.pass, j.i, j.put, j.at = j.pass + 1, 1, 0, core.now() + AGAIN
end

-- Four times a second (from the main script).
function M.tick()
    if guard_until ~= nil and core.now() >= guard_until then M.guard_off() end
    M.let_go()
    for v in pairs(last_put) do
        if not core.exists(v) then last_put[v] = nil end
    end
end

-- Each frame: a little of the work, if there is any.
function M.step(ped: string)
    for n, j in pairs(jobs) do
        if garage.entity(j.o) ~= j.ent or not core.exists(j.ent) then
            jobs[n] = nil
        elseif j.veil and j.began ~= nil and core.now() - j.began > VEIL then
            unveil(j)
        elseif core.now() >= j.at then
            if j.new then
                local x, y = core.coords(j.ent)
                local px, py = core.coords(ped)
                if x == nil or y == nil or px == nil or py == nil or core.flat(x, y, px, py) > SEEN then
                    j.at = core.now() + 1 -- when they come nearer
                    continue
                end
            end
            go(n, j)
            return
        end
    end
end

-- To how `fit` says, beginning now. `must`: slots put on whatever the game says is in them
-- (they were changed a moment ago, and its answer may be from before that).
local function dress(o: store.Owned, v: string, item: catalog.Item, fit: store.Fit, must: { [number]: boolean })
    local j: Job = { o = o, item = item, ent = v, fit = table.clone(fit), want = wanted(item, fit), i = 1, pass = 1, put = 0, at = 0, must = must, new = false }
    -- what is looked at goes on first, the rest after it (parts keep their place at the end)
    local first, rest = {} :: { Piece }, {} :: { Piece }
    for _, p in ipairs(j.want) do table.insert(if must[p.slot] and not p.part then first else rest, p) end
    j.front = #first
    for _, p in ipairs(rest) do table.insert(first, p) end
    j.want = first
    local was = jobs[o.n]
    if was ~= nil then unveil(was) end
    if was ~= nil and was.ent == v and was.sign ~= nil then j.sign, j.mesh = 1, was.mesh end -- (its sign may be off just now)
    -- (tried on while a new one is still being painted: this paints the rest of it too, and its work is still to do)
    if was ~= nil and was.ent == v and was.pass == 1 and (was.new or was.work) then
        if was.new and not was.met then first_parts(was) end
        j.work = true
    end
    no_sign[o.n] = nil
    jobs[o.n] = j
    go(o.n, j)
end

-- The look a boat came with: one of the everyday ones, always the same for that boat. (The
-- game picks one at random each time it is made: it would change colour with every session.)
local function first_look(o: store.Owned, item: catalog.Item): number?
    local all = M.choices(item, "look")
    return if #all > 0 then all[(o.n - 1) % #all + 1].n else nil
end

-- A boat was laid in the water (garage.adopt, before it is seen).
function M.laid(o: store.Owned, item: catalog.Item, v: string)
    if not config.PAINT then return end
    last_put[v] = nil -- (a new one: nothing this mod put on is on it, whatever was made under that name before)
    if M.choice(item, "look", o.fit.look) == nil then
        o.fit.look = first_look(o, item)
        if o.fit.look ~= nil then store.write() end
    end
    jobs[o.n] = { o = o, item = item, ent = v, fit = table.clone(o.fit), want = wanted(item, o.fit), i = 1, pass = 1, put = 0, at = core.now() + SETTLE, must = {}, new = true, veil = true }
end

-- Is it kept out of sight until its paint is on? (asked by the garage when it would show it)
function M.veiled(o: store.Owned): boolean
    local j = jobs[o.n]
    return j ~= nil and j.veil == true
end

-- ---------------------------------------------------------------------------
-- Trying one on, and paying for it
-- ---------------------------------------------------------------------------
export type Trial = { o: store.Owned, item: catalog.Item, id: string, n: number?, ent: string, at: number, state: string, slots: { [number]: boolean } }
local trial: Trial? = nil

function M.trial(): Trial?
    return trial
end

-- The boat itself, if it is out and they stand by it; else nil and why.
local function by_it(o: store.Owned, item: catalog.Item): (string?, string?)
    if o.lost then return nil, "It is a wreck. Repair it first." end
    local ped = core.player()
    local v = garage.entity(o)
    if ped == nil or v == nil or not core.exists(v) then return nil, "Go to your " .. item.name .. " to work on it." end
    local x, y = core.coords(v)
    local px, py = core.coords(ped)
    if x == nil or y == nil or px == nil or py == nil or core.flat(x, y, px, py) > M.NEAR then
        return nil, "Go to your " .. item.name .. " to work on it."
    end
    return v, nil
end

-- Can it be worked on where they stand? If not, why.
function M.near(o: store.Owned, item: catalog.Item): (boolean, string)
    local v, why = by_it(o, item)
    return v ~= nil, why or ""
end

-- Back to how it was.
function M.cancel()
    local t = trial
    trial = nil
    if t == nil or t.state == "kept" or not core.exists(t.ent) or garage.entity(t.o) ~= t.ent then return end
    dress(t.o, t.ent, t.item, t.o.fit, t.slots)
end

-- With `n` put on. A new look starts from a clean boat; only its name and number stay.
local function with(fit: store.Fit, id: string, n: number?): store.Fit
    local out = table.clone(fit)
    if id == "look" then out.hull, out.trim, out.third, out.wrap, out.art, out.seat = nil, nil, nil, nil, nil, nil end
    out[id] = n
    return out
end

-- The prints of the paint job that this choice would take off: "wrap", "art", "both" or nil.
function M.takes(item: catalog.Item, fit: store.Fit, id: string, n: number?): string?
    local new = with(fit, id, n)
    if id == "look" or n == nil then return nil end
    local wrap = M.dropped(item, new, "wrap") and not M.dropped(item, fit, "wrap") and not chosen(item, fit, "wrap")
    local art = M.dropped(item, new, "art") and not M.dropped(item, fit, "art")
    return if wrap and art then "both" elseif wrap then "wrap" elseif art then "art" else nil
end

-- Puts a choice on the boat to look at (n nil: that kind taken off). False and why if not.
function M.try_on(o: store.Owned, item: catalog.Item, id: string, n: number?): (boolean, string)
    if not config.PAINT then return false, "Painting is switched off." end
    local v, why = by_it(o, item)
    if v == nil then return false, why or "" end
    if n ~= nil and M.choice(item, id, n) == nil then return false, "That is not made for this boat." end
    local top = if n ~= nil then M.over(item, o.fit, id) else nil
    if top ~= nil then
        M.cancel() -- (what was tried on before it goes back)
        return false, labels.OVER[top]
    end
    local fit = with(o.fit, id, n)
    -- the slots this one changes, and those the one tried on before it changed
    local slots: { [number]: boolean } = if trial ~= nil and trial.o == o then table.clone(trial.slots) else {}
    for _, p in ipairs(wanted(item, fit)) do
        if p.id == id then slots[p.slot] = true end
    end
    if n == nil then -- (taken off: what it had changed)
        for _, p in ipairs(wanted(item, o.fit)) do
            if p.id == id then slots[p.slot] = true end
        end
    end
    trial = nil
    dress(o, v, item, fit, slots)
    trial = { o = o, item = item, id = id, n = n, ent = v, at = core.now(), state = if n == nil then "on" else "asked", slots = slots }
    return true, ""
end

-- While one is tried on (from the app, each frame it is open): true when its state changed.
function M.watch(): boolean
    local t = trial
    if t == nil then return false end
    if not core.exists(t.ent) or garage.entity(t.o) ~= t.ent then
        trial = nil
        return true
    end
    if t.state ~= "asked" then return false end
    local j = jobs[t.o.n]
    if j ~= nil and (t.id == "name" or t.id == "num") then
        t.at = core.now() -- (they are to be seen when the sign is made again, at the end)
        return false
    end
    -- (not all of it was asked for yet, or it may have to be asked for once more)
    local last = if j == nil then 0 elseif t.id == "motor" or t.id == "top" then #j.want else j.front or #j.want
    if j ~= nil and j.pass <= (if j.front ~= nil and j.front > 0 then 1 else 2) and j.i <= last then
        t.at = core.now()
        if j.pass == 1 then return false end
    end
    if j ~= nil and j.last ~= nil then t.at = math.max(t.at, j.last) end -- (a piece was put on only now)
    local on = true
    for _, p in ipairs(wanted(t.item, with(t.o.fit, t.id, t.n))) do
        if p.id == t.id and (p.hash ~= 0 or p.part or p.off) and not on_it(t.ent, p, true) then on = false end
    end
    if (t.id == "name" or t.id == "num") and no_sign[t.o.n] then
        t.state = "no"
        core.log(t.item.name .. ": its sign could not be made again, the " .. t.id .. " would not be seen")
        return true
    end
    if on then
        core.log(string.format("%s: looking at %s %d: on it", t.item.name, t.id, t.n or 0))
        t.state = "on"
        return true
    end
    if core.now() - t.at > (if t.id == "motor" or t.id == "top" then CHECK else 3) then
        t.state = "no"
        core.log(string.format("%s: %s %d did not go on", t.item.name, t.id, t.n or 0))
        return true
    end
    return false
end

local function pay(price: number): string?
    local total = cash.total()
    if total == nil then return "Your money cannot be read right now. Try again." end
    if total < price then return "You need " .. core.money(price) .. ". You have " .. core.money(total) .. "." end
    if not cash.take(price) then return "The payment failed. Nothing was charged." end
    return nil
end

-- What is tried on is paid for and stays.
function M.keep(): (boolean, string)
    local t = trial
    if t == nil then return false, "It is not on the boat any more." end
    if t.state ~= "on" then
        M.cancel()
        return false, "It does not fit this boat. Nothing was charged."
    end
    if table.find(store.all(), t.o) == nil then
        trial = nil
        return false, "It is not yours any more."
    end
    local price = if t.n ~= nil then M.price(t.item, t.id, t.n) else 0
    if price > 0 then
        local no = pay(price)
        if no ~= nil then
            M.cancel()
            return false, no
        end
    end
    t.o.fit = with(t.o.fit, t.id, t.n)
    t.state = "kept"
    trial = nil
    store.write()
    core.log(string.format("%s: %s %d for %d", t.item.name, t.id, t.n or 0, price))
    return true, if price > 0 then "Done! Save your game to keep it." else "Taken off."
end

-- The engine and the hull: work done on the boat there and then.
function M.fit_up(o: store.Owned, item: catalog.Item, id: string, n: number): (boolean, string)
    if (o.fit[id] or 0) >= n then return false, "It has that already." end
    if not config.PAINT then return false, "Upgrades are switched off." end
    local v, why = by_it(o, item)
    if v == nil then return false, why or "" end
    local price = M.price(item, id, n)
    local no = pay(price)
    if no ~= nil then return false, no end
    local function top(): number
        local ok, s = core.try("VEHICLE::GET_VEHICLE_ESTIMATED_MAX_SPEED", "h->f32", v)
        return if ok and type(s) == "number" then s else 0
    end
    local before = top()
    work(v, id, n)
    o.fit[id] = n
    store.write()
    core.log(string.format("%s: %s %d for %d (top speed by the game's count %.1f, now %.1f)", item.name, id, n, price, before, top()))
    return true, if id == "engine" then M.STAGES[n][1] .. " engine fitted." else "Hull reinforced."
end

return M
