--!strict
-- Boats & Planes: where a boat lies at a dock. The dock's shape is read from the game round
-- the player's spot (water, dock, shore), and the hull is laid along a dock edge, parallel
-- to it and close enough to step across, with open water ahead.
-- Headings are radians, as the game's: the bow points to (-sin h, cos h).

export type Size = { w: number, l: number, cx: number, cy: number } -- the hull, and its middle from the boat's own point
export type Spot = { x: number, y: number, h: number } -- the hull's middle
export type Other = { x: number, y: number, h: number, size: Size }
-- depth of open water at x, y (0: shore or shallow), or -1 where one can stand on the dock
export type Probe = (x: number, y: number) -> number

local M = {}
local R = 26 -- metres round the player's spot that are looked at
local GAP = 0.45 -- metres between the hull and the dock
local STEP = math.pi / 12

-- The dock's shape as a grid of 1 m cells. `rest` is called now and then (gives way a frame).
function M.read(x0: number, y0: number, probe: Probe, rest: () -> ()): { number }
    local g = table.create((R * 2 + 1) ^ 2, 0)
    for i = -R, R do
        for j = -R, R do
            g[(i + R) * (R * 2 + 1) + j + R + 1] = probe(x0 + i, y0 + j)
        end
        rest()
    end
    return g
end

local function at(g: { number }, dx: number, dy: number): number
    local i, j = math.floor(dx + 0.5), math.floor(dy + 0.5)
    if i < -R or i > R or j < -R or j > R then return 0 end
    return g[(i + R) * (R * 2 + 1) + j + R + 1]
end

local function inside(o: Other, x: number, y: number, margin: number): boolean
    local dx, dy = x - o.x, y - o.y
    local along = -math.sin(o.h) * dx + math.cos(o.h) * dy
    local across = math.cos(o.h) * dx + math.sin(o.h) * dy
    return math.abs(along) < o.size.l / 2 + margin and math.abs(across) < o.size.w / 2 + margin
end

-- Is there dock within `margin` metres of the hull's side or ends?
function M.alongside(g: { number }, x0: number, y0: number, hull: Other, margin: number): boolean
    local reach = math.ceil(math.max(hull.size.l, hull.size.w) / 2 + margin) + 1
    local ci, cj = math.floor(hull.x - x0 + 0.5), math.floor(hull.y - y0 + 0.5)
    for i = ci - reach, ci + reach do
        for j = cj - reach, cj + reach do
            if at(g, i, j) == -1 and inside(hull, x0 + i, y0 + j, margin) then return true end
        end
    end
    return false
end

-- Water a hull needs under it.
function M.draught(size: Size): number
    return if size.l < 5 then 0.7 elseif size.l < 10 then 1.0 else 1.6
end

-- Does the hull lie wholly in open water there, clear of the others?
local function clear(depth: (number, number) -> number, x: number, y: number, h: number, size: Size, others: { Other }): boolean
    local fx, fy, rx, ry = -math.sin(h), math.cos(h), math.cos(h), math.sin(h)
    local need = M.draught(size)
    local nl, nw = math.max(2, math.ceil(size.l)), math.max(2, math.ceil(size.w))
    for a = 0, nl do
        local u = (a / nl - 0.5) * size.l
        for b = 0, nw do
            local v = (b / nw - 0.5) * size.w
            local px, py = x + fx * u + rx * v, y + fy * u + ry * v
            if depth(px, py) < need then return false end
            for _, o in ipairs(others) do
                if inside(o, px, py, 0.6) then return false end
            end
        end
    end
    return true
end

-- The best place for a hull of `size` at the dock, or nil. probe is asked again for the last
-- half metre, finer than the grid.
function M.fit(g: { number }, x0: number, y0: number, size: Size, others: { Other }, probe: Probe, rest: () -> (), side: { number }?): Spot?
    -- the game stops a script that does too much in one frame: a frame is given after so many looks
    local looks = 0
    local function depth(x: number, y: number): number
        looks += 1
        return at(g, x - x0, y - y0)
    end
    local function fine(x: number, y: number): number
        looks += 8 -- (asks the game)
        return probe(x, y)
    end
    local function breathe()
        if looks > 1200 then
            looks = 0
            rest()
        end
    end
    -- the dock's cells with water beside them
    local edge: { { number } } = {}
    for i = -R + 2, R - 2 do
        for j = -R + 2, R - 2 do
            if at(g, i, j) == -1 and (at(g, i - 2, j) > 0 or at(g, i + 2, j) > 0 or at(g, i, j - 2) > 0 or at(g, i, j + 2) > 0) then
                table.insert(edge, { i, j })
            end
        end
        if i % 6 == 0 then rest() end
    end
    local found: { { s: number, x: number, y: number, h: number, side: number } } = {}
    for k = 0, 23 do
        local h = k * STEP
        local fx, fy, rx, ry = -math.sin(h), math.cos(h), math.cos(h), math.sin(h)
        -- the dock on the boat's right hand (the other side is the heading turned round)
        -- (a long hull up to half a step off the edge's line swings its ends towards the dock: it is
        -- tried that much farther out, and turned and moved up to the edge below)
        local off = size.w / 2 + GAP + 0.6 + math.max(0, size.l / 2 * math.sin(STEP / 2) - 0.9)
        do
            for _, e in ipairs(edge) do
                local i, j = e[1], e[2]
                breathe()
                if at(g, i - rx * 1.5, j - ry * 1.5) > 0 then
                    local x, y = x0 + i - rx * off, y0 + j - ry * off
                    local touch, n = 0, math.max(3, math.floor(size.l))
                    for a = 0, n do
                        local u = (a / n - 0.5) * size.l
                        if depth(x + fx * u + rx * off, y + fy * u + ry * off) == -1 then touch += 1 end
                    end
                    local share = touch / (n + 1)
                    if (share >= 0.45 or share * size.l >= 5) and clear(depth, x, y, h, size, others) then
                        local ahead = 0
                        for a = 1, 10 do
                            if depth(x + fx * (size.l / 2 + a), y + fy * (size.l / 2 + a)) > 0.7 then ahead += 1 else break end
                        end
                        local far = math.sqrt((x - x0) ^ 2 + (y - y0) ^ 2)
                        local wrong = side ~= nil and (x - x0) * side[1] + (y - y0) * side[2] < 0
                        table.insert(found, { s = (if wrong then -20 else 0) + share * 10 + ahead * 0.25 - math.max(0, far - size.w) * 0.2, x = x, y = y, h = h, side = 1 })
                    end
                end
            end
        end
    end
    table.sort(found, function(a, b) return a.s > b.s end)

    -- the last half metre: turned to lie along the edge, then moved up to it
    local second: Spot?, second_even = nil, math.huge -- no straight edge: the straightest
    for c = 1, math.min(#found, 12) do
        local f = found[c]
        local best, best_even, best_gap = nil :: number?, math.huge, 0
        for t = -4, 4 do
            local h = f.h + t * math.pi / 72
            local fx, fy, rx, ry = -math.sin(h), math.cos(h), math.cos(h), math.sin(h)
            local gaps: { number } = {}
            for a = -3, 3 do
                local u = a / 7 * size.l
                for e = 0, 40 do
                    local off = e * 0.1 - 0.8
                    if fine(f.x + fx * u + rx * (size.w / 2 + off), f.y + fy * u + ry * (size.w / 2 + off)) == -1 then
                        table.insert(gaps, off)
                        break
                    end
                end
            end
            if #gaps >= 3 then
                local low, sum = math.huge, 0
                for _, v in ipairs(gaps) do low = math.min(low, v) end
                for _, v in ipairs(gaps) do sum += math.min(v - low, 1) end
                local even = sum / #gaps + (7 - #gaps) * 0.2 + math.abs(t) * 0.002
                if even < best_even then best, best_even, best_gap = h, even, low end
            end
            rest()
        end
        if best ~= nil then
            local move = best_gap - GAP
            local x, y = f.x + math.cos(best) * move, f.y + math.sin(best) * move
            if clear(fine, x, y, best, size, others) then
                local spot = { x = x, y = y, h = math.atan2(math.sin(best), math.cos(best)) }
                if best_even < 0.15 then return spot end
                if best_even < second_even then second, second_even = spot, best_even end
            end
        end
        rest()
    end
    return second
end

return M
