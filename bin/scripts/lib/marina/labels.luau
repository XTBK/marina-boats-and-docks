--!strict
-- What paint & upgrades are called in the app, and what the app says about them.
-- The colours are read from the game (its own mod shop asks for them the same way); where it does
-- not answer, the ones from looks.luau are used. A look is named after its two main colours.

local core = require("marina/core")
local looks = require("marina/looks")

local M = {}

local MAIN, SECOND, THIRD = 0xFDB508CB, 0x96853611, 0x5A3D8325
local FOURTH, FIFTH = 0xE2A9482F, 0xCA4430C4
local UNKNOWN = 0x969696 -- looks.luau: no colour was found for it

-- The first page: what one can see or feel on the boat. A part with one kind opens its list at once (`less`: its line where a kind of it is missing);
-- one with nothing for that boat is not shown.
M.MENU = {
    { title = "Colours", sub = "Boat, stripes and seats", less = "Boat and stripes", kinds = { "hull", "trim", "third", "seat" } },
    { title = "Motor", sub = "How the motor looks", kinds = { "motor" } },
    { title = "Canopy & lights", sub = "What stands on top", kinds = { "top" } },
    { title = "Wraps & graphics", sub = "Prints over the paint", kinds = { "wrap", "art" } },
    { title = "Name & number", sub = "The lettering on it", kinds = { "name", "num" } },
    { title = "Performance", sub = "Faster and tougher", kinds = { "engine", "strong" } },
} :: { { title: string, sub: string, less: string?, kinds: { string } } }

-- The one line over a list: how it stands with the choice the player is on.
M.STATE = {
    soon = "Being put on...",
    slow = "Being fitted, this takes a few seconds...",
    on = "On your boat to look at, not paid",
    over = "Not paid. Replaces your own colours",
    buy = "Being put on, then paid...",
    no = "Could not be put on, nothing paid",
    yours = "This is yours",
    wrap = "Not paid. Takes its factory wrap off",
    art = "Not paid. Takes its graphics off",
    both = "Not paid. Takes its factory prints off",
    far = "Go to your boat to try this on",
} :: { [string]: string }
-- A print they paid for lies over what they want to change: it is not taken off behind their back.
M.OVER = { wrap = "Take your wrap off first", art = "Take your graphics off first" } :: { [string]: string }
M.UNDER = { wrap = "Under your wrap", art = "Under your graphics" } :: { [string]: string }
-- From this price on, Select asks once more before it pays.
M.MUST_ASK = 2000
M.YES, M.NO = "Yes, keep it", "No, not now"
M.WORK = "Paid and fitted at once"
-- What stands on top: the first thing is the name, the rest goes under it. What every one of them has
-- is not said, nor the parts that only change in shape (frame, engine, seats: seen on the boat).
local function top_names(list: { any })
    local count: { [string]: number } = {}
    for _, c in ipairs(list) do
        for _, w in ipairs(string.split(c.name, ", ")) do count[string.lower(w)] = (count[string.lower(w)] or 0) + 1 end
    end
    local used: { [string]: number } = {}
    for _, c in ipairs(list) do
        local style = string.match(c.name, "^Setup (%d+)$")
        if string.find(c.name, "^Open") then
            c.name = "Nothing on top"
        elseif style ~= nil then
            c.name = "Style " .. style
        else
            local said: { string } = {}
            for _, w in ipairs(string.split(c.name, ", ")) do
                local low = string.lower(w)
                local shape = string.find(low, "^frame") or string.find(low, "^engine") or string.find(low, "^seats")
                if shape == nil and (count[low] < #list or #list == 1) then table.insert(said, low) end
            end
            if #said > 0 then
                c.name = string.upper(string.sub(said[1], 1, 1)) .. string.sub(said[1], 2)
                if #said > 1 then
                    local more = table.concat(said, ", ", 2)
                    c.sub = string.upper(string.sub(more, 1, 1)) .. string.sub(more, 2)
                end
            end
        end
        local key = c.name .. (c.sub or "")
        used[key] = (used[key] or 0) + 1
        if used[key] > 1 then c.name ..= " (" .. used[key] .. ")" end
    end
end

-- Names for colours: { name, r, g, b }
M.NAMES = {} :: { string }
local NAMES: { { any } } = {
    { "Black", 26, 26, 28 }, { "Dark grey", 72, 74, 78 }, { "Slate", 98, 111, 127 }, { "Grey", 122, 122, 122 },
    { "Silver", 162, 165, 170 }, { "Light grey", 194, 194, 194 }, { "White", 228, 227, 223 }, { "Cream", 214, 200, 165 },
    { "Sand", 160, 140, 110 }, { "Bronze", 130, 100, 60 }, { "Brown", 85, 55, 40 }, { "Dark brown", 50, 34, 28 },
    { "Gold", 172, 145, 50 }, { "Yellow", 220, 190, 50 }, { "Orange", 200, 110, 40 }, { "Rust", 155, 72, 46 },
    { "Red", 185, 35, 35 }, { "Dark red", 117, 28, 28 }, { "Wine", 85, 22, 32 }, { "Pink", 200, 110, 140 },
    { "Magenta", 120, 30, 80 }, { "Purple", 70, 40, 100 }, { "Navy", 30, 36, 80 }, { "Blue", 40, 70, 150 },
    { "Midnight", 21, 28, 42 }, { "Sky blue", 110, 160, 205 }, { "Teal", 21, 122, 124 }, { "Dark teal", 15, 60, 66 },
    { "Sea green", 60, 130, 100 }, { "Forest green", 21, 53, 34 }, { "Green", 60, 115, 30 }, { "Lime", 130, 170, 50 },
    { "Olive", 82, 92, 68 },
}

-- Two colours in one name, short enough for a row: "Light grey & dark brown" is "Grey & brown"
-- (the swatch shows how dark it is).
local function last(s: string): string
    local w = string.match(s, "(%S+)$") or s
    return string.upper(string.sub(w, 1, 1)) .. string.sub(w, 2)
end

function M.two(a: string, b: string): string
    local name = a .. " & " .. string.lower(b)
    if #name <= 17 then return name end
    if last(a) == last(b) then
        return (string.match(a, "^(%S+) ") or a) .. " & " .. string.lower(b)
    end
    name = a .. " & " .. string.lower(last(b))
    return if #name <= 17 then name else last(a) .. " & " .. string.lower(last(b))
end

-- How far apart two colours look (CIE Lab; hue counts more than light).
local function lab(r: number, g: number, b: number): (number, number, number)
    local function lin(v: number): number
        v /= 255
        return if v > 0.04045 then ((v + 0.055) / 1.055) ^ 2.4 else v / 12.92
    end
    local function f(t: number): number
        return if t > 0.008856 then t ^ (1 / 3) else 7.787 * t + 16 / 116
    end
    local R, G, B = lin(r), lin(g), lin(b)
    local x = f((0.4124 * R + 0.3576 * G + 0.1805 * B) / 0.9505)
    local y = f(0.2126 * R + 0.7152 * G + 0.0722 * B)
    local z = f((0.0193 * R + 0.1192 * G + 0.9505 * B) / 1.089)
    return 116 * y - 16, 500 * (x - y), 200 * (y - z)
end

for _, n in ipairs(NAMES) do table.insert(M.NAMES, n[1]) n[5], n[6], n[7] = lab(n[2], n[3], n[4]) end

function M.colour_name(c: number): string
    local l, a, b = lab(c // 65536, c // 256 % 256, c % 256)
    local best, far = "Grey", math.huge
    for _, n in ipairs(NAMES) do
        local d = ((l - n[5]) * 0.8) ^ 2 + ((a - n[6]) * 1.3) ^ 2 + ((b - n[7]) * 1.3) ^ 2
        if d < far then best, far = n[1], d end
    end
    return best
end

-- The colour of a paint as the game has it (0xRRGGBB), or nil.
local read: { [number]: number } = {} -- (-1: the game did not say)
local function game_colour(hash: number): number?
    if read[hash] == nil then
        local r, g, b = buffer.create(16), buffer.create(16), buffer.create(16)
        local ok, yes = core.try("VEHICLE::_GET_PURCHASABLE_PAINT_RGB", "u32,buf,buf,buf->b", hash, r, g, b)
        read[hash] = -1
        if ok and yes == true then
            local x, y, z = buffer.readi32(r, 0), buffer.readi32(g, 0), buffer.readi32(b, 0)
            if x >= 0 and x < 256 and y >= 0 and y < 256 and z >= 0 and z < 256 then
                read[hash] = x * 65536 + y * 256 + z
                core.log_once("paint colours", string.format("colours read from the game: %08X is %06X", hash, read[hash]))
            end
        end
    end
    return if read[hash] >= 0 then read[hash] else nil
end

-- The sold colours by their pieces: their names and swatches are used wherever they turn up.
local sold: { [number]: { any } } = {}
for _, c in ipairs(looks.COLOURS) do
    sold[c[3]] = c
    if c[5] ~= 0 then sold[c[5]] = c end
end

-- The third paints as choices: those the game gives a colour for, one of each name.
function M.thirds(out: { any })
    local seen: { [string]: boolean } = {}
    for i, p in ipairs(looks.THIRD) do
        local c = game_colour(p[1])
        local name = if c ~= nil then M.colour_name(c) else nil
        if name ~= nil and not seen[name] then
            seen[name] = true
            table.insert(out, { n = i, name = name, c1 = c, hash = p[1], slot = THIRD })
        end
    end
end

-- Name and swatch of a paint; `guess` is what looks.luau has for it.
local function paint_of(hash: number?, guess: number?): (string?, number?)
    if hash == nil then return nil, nil end
    local s = sold[hash]
    local c = game_colour(hash) or (if s ~= nil then s[2] elseif guess ~= UNKNOWN then guess else nil)
    if s ~= nil then return s[1], c end
    return if c ~= nil then M.colour_name(c) else nil, c
end

local function pieces(l: { any }): { [number]: number }
    local by: { [number]: number } = {}
    for i = 1, #l[4], 2 do by[l[4][i]] = l[4][i + 1] end
    return by
end

-- The pieces of look n of a model by slot, or nil.
-- (asked every frame while a list is open, so kept; not to be changed)
local known: { [string]: { any } } = {}
function M.look(model: string, n: number?): ({ [number]: number }?, { any }?)
    if n == nil then return nil, nil end
    local key = model .. n
    local k = known[key]
    if k ~= nil then return k[1], k[2] end
    for _, l in ipairs(looks.PAINTS[model] or {}) do
        if l[1] == n then
            local by = pieces(l)
            local rest = looks.REST ~= nil and looks.REST[model] or nil
            if rest ~= nil and rest[n] ~= nil then
                for i, slot in ipairs(rest.slots) do by[slot] = rest[n][i] end
            end
            known[key] = { by, l }
            return by, l
        end
    end
    return nil, nil
end

-- The colour of the seats a paint job has ("Cream seats"), where it is one of those sold.
local function seat_of(p: { [number]: number }, short: boolean): string?
    for _, c in ipairs(looks.SEATS or {}) do
        if p[looks.SEATSLOTS[2]] == c[3][2] then return (if short and #c[1] > 8 then last(c[1]) else c[1]) .. " seats" end
    end
    return nil
end

-- What there is without a choice of their own: what the paint job has, or nothing.
function M.none(model: string, look: number?, id: string): string
    local p = M.look(model, look)
    local slot = looks.SLOT[id]
    if slot ~= nil and (p == nil or p[slot] == nil) then
        return if id == "wrap" then "No wrap" elseif id == "art" then "No graphics" elseif id == "name" then "No name" else "No number"
    end
    return "As it came"
end

-- Gives the choices of one kind their names, swatches and a line of words. `same`: the paint of
-- one that comes before it, only its shine or number differs.
function M.fill(model: string, id: string, list: { any })
    if id == "hull" or id == "trim" then
        for _, c in ipairs(list) do
            local _, colour = paint_of(c.hash, c.c1)
            c.c1 = colour or c.c1
        end
    elseif id == "top" then
        top_names(list)
    elseif id == "look" then
        local names: { [string]: number } = {}
        local seen: { [string]: boolean } = {}
        for _, c in ipairs(list) do
            local p, l = M.look(model, c.n)
            if p ~= nil and l ~= nil then
                local n1, c1 = paint_of(p[MAIN], l[2])
                local n2, c2 = paint_of(p[SECOND], l[3])
                local name = n1 or "Factory paint"
                if n2 ~= nil and n2 ~= n1 then name = M.two(name, n2) end
                local wrap, art = p[looks.SLOT.wrap] ~= nil, p[looks.SLOT.art] ~= nil
                c.c1, c.c2 = c1 or c.c1, c2
                local prints = if wrap then "wrap" elseif art then "graphics" else nil
                local seat = seat_of(p, prints ~= nil)
                c.sub = if seat ~= nil and prints ~= nil then seat .. ", " .. prints
                    elseif wrap then "With a wrap" elseif art then "With graphics" else seat or "Paint only"
                -- (a shine, a name or a number is not a look of its own)
                local key = string.format("%d %d %d %d %d %d %d", p[MAIN] or 0, p[SECOND] or 0, p[THIRD] or 0, p[FOURTH] or 0, p[FIFTH] or 0,
                    p[looks.SLOT.wrap] or 0, p[looks.SLOT.art] or 0)
                local rest = looks.REST ~= nil and looks.REST[model] or nil
                if rest ~= nil and rest[c.n] ~= nil then key ..= table.concat(rest[c.n], " ") end
                c.same = seen[key] == true
                seen[key] = true
                if not c.same then
                    names[name] = (names[name] or 0) + 1
                    if names[name] > 1 then name ..= " " .. names[name] end
                end
                c.name = name
            end
        end
    end
end

return M
