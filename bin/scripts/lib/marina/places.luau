--!strict
-- Boats & Planes: the docks. x, y, z is where the player stood on the dock when it was picked.

local config = require("marina/config")

export type Dock = { id: string, name: string, area: string, x: number, y: number, z: number, reach: number, price: number,
    big: boolean, -- for boats and yachts only, no jet skis or kayaks
    side: { number }? } -- the way to the water they are to lie in, where a dock has two sides

local M = {}

local function dock(id: string, name: string, area: string, x: number, y: number, z: number, price: number, big: boolean?, side: { number }?): Dock
    return { id = id, name = name, area = area, x = x, y = y, z = z, reach = 40, big = big == true, side = side,
        price = if price > 0 and config.TEST then config.TEST_DOCK_PRICE else price }
end

-- The ids are kept in the save, so never change one. (test, test2, test3: the spots' first names)
M.DOCKS = {
    dock("keys", "Jason's Dock", "Leonida Keys", -2383.2, -5522.6, 1.35, 0),
    dock("test", "Gellhorn Dock", "Port Gellhorn", -6612.1, 3451.8, 2.5, 5000),
    dock("test2", "Village Dock", "West fishing village", -5141.2, -3342.3, 2.36, 4000),
    dock("test3", "Vice City Dock", "Vice City", -224.1, 876.8, 2.43, 8000),
    -- the long pier, at the edge of its outer side (worked out from the map, not stood on)
    dock("beach", "Vice Beach Marina", "Vice Beach", 1362.3, -121.1, 2.79, 12000, true, { -0.94, -0.34 }),
} :: { Dock }

-- The dock nearest to x, y that reaches it.
function M.nearest(x: number, y: number): Dock?
    local best, bd = nil :: Dock?, math.huge
    for _, d in ipairs(M.DOCKS) do
        local r = math.sqrt((d.x - x) ^ 2 + (d.y - y) ^ 2)
        if r <= d.reach and r < bd then best, bd = d, r end
    end
    return best
end

function M.get(id: string): Dock?
    for _, d in ipairs(M.DOCKS) do
        if d.id == id then return d end
    end
    return nil
end

return M
