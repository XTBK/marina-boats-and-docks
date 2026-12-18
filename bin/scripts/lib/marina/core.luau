--!strict
-- Boats & Planes: shared building blocks.

local M = {}

local N = vise.native.call
M.ZERO = string.rep("\0", 16)

-- ---------------------------------------------------------------------------
-- Log
-- ---------------------------------------------------------------------------
local said: { [string]: boolean } = {}
function M.log(msg: string)
    vise.log("marina: " .. msg)
end
function M.log_once(key: string, msg: string)
    if not said[key] then
        said[key] = true
        M.log(msg)
    end
end

-- Seconds on the computer's clock, for measuring (0 where VISE has none).
local tell: any = if (vise :: any).time ~= nil then (vise :: any).time.clock else nil
function M.clock(): number
    return if tell ~= nil then tell() else 0
end

-- What the game's own calls cost, in milliseconds (they can be slow, and the frame waits for them).
local cost: { [string]: { number } } = {} -- how often over 2 ms, together, the most
function M.took(name: string, ms: number)
    if ms <= 2 then return end
    local c = cost[name] or { 0, 0, 0 }
    c[1], c[2], c[3] = c[1] + 1, c[2] + ms, math.max(c[3], ms)
    cost[name] = c
end
function M.slow(): string
    local names = {}
    for name in pairs(cost) do table.insert(names, name) end
    table.sort(names, function(a, b) return cost[a][2] > cost[b][2] end)
    local out = {}
    for i = 1, math.min(#names, 6) do
        local c = cost[names[i]]
        table.insert(out, string.format("%s %d times, %.0f ms together, %.0f at most", names[i], c[1], c[2], c[3]))
    end
    return if #out > 0 then table.concat(out, "; ") else "none"
end

-- A native call that never raises; a failure is logged once per native.
function M.try(name: string, sig: string, ...: any): (boolean, ...any)
    local from = M.clock()
    local r = table.pack(pcall(N, name, sig, ...))
    local ms = (M.clock() - from) * 1000
    if ms > 2 then M.took(name, ms) end
    if not r[1] then
        M.log_once("fail " .. name, name .. " failed: " .. tostring(r[2]))
        return false
    end
    return true, table.unpack(r, 2, r.n)
end

function M.has(name: string): boolean
    local ok, res = pcall(vise.native.resolve, name)
    return ok and res ~= nil and res ~= false
end

-- ---------------------------------------------------------------------------
-- Time: seconds of play since the script started, kept by a handler that never waits
-- ---------------------------------------------------------------------------
local clock_s = 0
vise.on_tick(function(dt: number)
    if type(dt) == "number" and dt > 0 and dt < 5 then clock_s += dt end
end)
function M.now(): number
    return clock_s
end

-- ---------------------------------------------------------------------------
-- Entities
-- ---------------------------------------------------------------------------
function M.exists(h: any): boolean
    if type(h) ~= "string" or #h ~= 16 or h == M.ZERO or not vise.native.handle_valid(h) then return false end
    local ok, e = M.try("ENTITY::DOES_ENTITY_EXIST", "h->b", h)
    return ok and e == true
end

function M.coords(h: any): (number?, number?, number?)
    local ok, x, y, z = M.try("ENTITY::GET_ENTITY_COORDS", "h,b->v3", h, true)
    if ok and type(x) == "number" then return x, y, z end
    return nil, nil, nil
end

function M.heading(h: any): number
    local ok, v = M.try("ENTITY::GET_ENTITY_HEADING", "h->f32", h)
    return if ok and type(v) == "number" then v else 0
end

function M.speed(h: any): number
    local ok, v = M.try("ENTITY::GET_ENTITY_SPEED", "h->f32", h)
    return if ok and type(v) == "number" then v else 0
end

function M.dead(h: any): boolean
    local ok, v = M.try("ENTITY::IS_ENTITY_DEAD", "h->b", h)
    return ok and v == true
end

function M.in_water(h: any): boolean
    local ok, v = M.try("ENTITY::IS_ENTITY_IN_WATER", "h->b", h)
    return ok and v == true
end

-- Distance on the map (height left out).
function M.flat(ax: number, ay: number, bx: number, by: number): number
    local dx, dy = ax - bx, ay - by
    return math.sqrt(dx * dx + dy * dy)
end

-- One spelling for a model key, whichever call it came from.
function M.key(v: any): string
    return "0X" .. string.upper(string.sub(tostring(v), 3))
end

function M.model_of(h: any): string?
    local ok, m = M.try("ENTITY::GET_ENTITY_MODEL", "h->u64", h)
    return if ok and type(m) == "string" then M.key(m) else nil
end

function M.player(): string?
    local ok, p = M.try("PLAYER::PLAYER_PED_ID", "->h")
    if ok and M.exists(p) then return p end
    return nil
end

-- Who is being played: "j" for Jason, "l" for Lucia, nil when the game does not say.
function M.who(): string?
    local ok, c = M.try("PLAYER::_GET_PLAYER_CHARACTER_HASH", "i32->u32", 0)
    if not ok then return nil end
    return if c == 0x072B3FF4 then "j" elseif c == 0xD058819F then "l" else nil -- player_jason, player_lucia
end

-- What the player is using now (climbing on counts).
function M.using(ped: string): string?
    local ok, v = M.try("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", ped, false)
    if ok and M.exists(v) then return v end
    return nil
end

-- Is anybody on it, the player or not? (by hash: the name is mapped to another call in places)
function M.occupied(h: any): boolean
    for seat = -1, 8 do
        local ok, p = M.try("0x8F49AC9944BF22DD", "h,i32->h", h, seat) -- VEHICLE::GET_PED_IN_VEHICLE_SEAT
        if not ok then return true end -- not known: treated as yes, so nothing is deleted
        if M.exists(p) then return true end
    end
    return false
end

-- Takes a boat out of sight: unseen and nothing to bump into, so it sinks away.
-- The game ignores every delete call for a boat made through VISE (seen in the game, 12-16).
-- Nothing else is done to it on purpose: VISE's notes record the game crashing within minutes
-- when made vehicles were held still underground and used again (entity-lifecycle, section 4).
-- It is not claimed either, so the game is free to clear it away. Never for an occupied boat.
function M.vanish(h: any)
    if not M.exists(h) then return end
    M.try("ENTITY::SET_ENTITY_VISIBLE", "h,b->", h, false)
    M.try("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", h, false, true, false)
    M.try("VEHICLE::SET_BOAT_ANCHOR", "h,b->", h, false)
end

-- Would the player see something appear at x, y (in front of the camera and near enough)?
function M.in_view(x: number, y: number): boolean
    local ok, cx, cy = M.try("CAMERA::GET_GAMEPLAY_CAM_COORD", "->v3")
    local ok2, _, _, rz = M.try("CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", 2)
    if not (ok and ok2) or type(cx) ~= "number" or type(cy) ~= "number" or type(rz) ~= "number" then return false end
    local dx, dy = x - cx, y - cy
    local far = math.sqrt(dx * dx + dy * dy)
    if far > 140 then return false end
    return far < 12 or (dx * -math.sin(rz) + dy * math.cos(rz)) / far > 0.5
end

-- ---------------------------------------------------------------------------
-- Words
-- ---------------------------------------------------------------------------
function M.notice(title: string, body: string, seconds: number?)
    pcall(function()
        if vise.gameui ~= nil and vise.gameui.available() then
            vise.gameui.notice("tip", title, body, nil, seconds or 6)
        end
    end)
end

local told: { [string]: boolean } = {}
function M.notice_once(key: string, title: string, body: string)
    if told[key] then return end
    told[key] = true
    M.notice(title, body, 10)
end

function M.money(v: number): string
    local s = tostring(math.floor(v + 0.5))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    if out:sub(1, 1) == "," then out = out:sub(2) end
    return "$" .. out
end

return M
