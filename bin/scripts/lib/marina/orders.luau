--!strict
-- Boats & Planes: buying, selling, moving and bringing back boats, and buying docks.
-- Nothing here waits. Each returns done and the words for the player.

local core = require("marina/core")
local catalog = require("marina/catalog")
local places = require("marina/places")
local store = require("marina/store")
local cash = require("marina/cash")
local garage = require("marina/garage")

local M = {}
M.NEW = garage.NEW

-- ---------------------------------------------------------------------------
-- Room: a dock holds one boat, or two small ones (jet skis, kayaks)
-- ---------------------------------------------------------------------------
function M.mine(d: places.Dock): boolean
    return d.price == 0 or store.has_dock(d.id)
end

M.room = garage.room

-- "Empty", "1 boat", "1 jet ski, room for 1 more" ...
function M.holds(d: places.Dock): string
    local boats, small = 0, 0
    for _, o in ipairs(store.at(d.id)) do
        local item = catalog.get(o.item)
        if item ~= nil and item.small then small += 1 else boats += 1 end
    end
    if boats + small == 0 then return "Empty berth" end
    if boats > 0 then return "Berth taken" end
    return if small == 1 then "Room for 1 more jet ski" else "Both jet ski berths taken"
end

local function can_pay(price: number): string?
    local total = cash.total()
    if total == nil then return "Your money cannot be read right now. Try again." end
    if total < price then return "You need " .. core.money(price) .. ". You have " .. core.money(total) .. "." end
    return nil
end

local function owned(o: store.Owned): boolean
    return table.find(store.all(), o) ~= nil
end

-- Why a boat of this kind cannot go to that dock now (nil: it can).
function M.no_dock(d: places.Dock, item: catalog.Item): string?
    if not M.mine(d) then return "You do not own " .. d.name .. "." end
    if d.big and item.small then return d.name .. " takes boats and yachts only." end
    if not garage.room(d, item) then return d.name .. " has no free berth." end
    if garage.too_big(d, item) then return "It is too big for " .. d.name .. "." end
    return nil
end

-- ---------------------------------------------------------------------------
-- Docks
-- ---------------------------------------------------------------------------
function M.buy_dock(d: places.Dock): (boolean, string)
    if M.mine(d) then return false, d.name .. " is already yours." end
    local no = can_pay(d.price)
    if no ~= nil then return false, no end
    if not cash.take(d.price) then return false, "The payment failed. Nothing was charged." end
    store.set_dock(d.id, true)
    core.log(string.format("dock %s bought for %d", d.id, d.price))
    return true, d.name .. " is yours."
end

function M.dock_pays(d: places.Dock): number
    return math.floor(d.price * catalog.RESALE)
end

function M.sell_dock(d: places.Dock): (boolean, string)
    if d.price == 0 or not M.mine(d) then return false, d.name .. " cannot be sold." end
    if #store.at(d.id) > 0 then return false, "Move or sell the boat there first." end
    local paid = M.dock_pays(d)
    if not cash.give(paid) then return false, "The payment did not go through. You still own it." end
    store.set_dock(d.id, false)
    core.log(string.format("dock %s sold for %d", d.id, paid))
    return true, d.name .. " sold for " .. core.money(paid) .. "."
end

-- ---------------------------------------------------------------------------
-- Boats
-- ---------------------------------------------------------------------------
function M.buy(item: catalog.Item, d: places.Dock): (boolean, string)
    if #store.all() >= store.MAX then return false, "You own " .. store.MAX .. " boats. Sell one first." end
    local no = M.no_dock(d, item) or can_pay(item.price)
    if no ~= nil then return false, no end
    if not cash.take(item.price) then return false, "The payment failed. Nothing was charged." end
    local o = store.add(item.id, d.id, d.x, d.y, d.z, M.NEW, true)
    garage.ordered(o)
    core.notice(item.name .. " bought", "It is being brought to " .. d.name .. " and tied up there.", 8)
    core.log(string.format("bought %s for %d, to %s", item.id, item.price, d.id))
    return true, "Yours! It is being tied up at " .. d.name .. "."
end

-- What selling it pays: all of it back while it was never delivered, nothing for a wreck.
function M.pays(o: store.Owned, item: catalog.Item): number
    if o.lost and o.out then return math.max(0, catalog.sale(item) - catalog.recover(item)) end -- adrift: less the fee
    if o.lost then return 0 end
    return if o.wait and o.h == M.NEW then item.price else catalog.sale(item)
end

function M.sell(o: store.Owned, item: catalog.Item): (boolean, string)
    local ped = core.player()
    if ped == nil or not owned(o) then return false, "It is not yours any more." end
    if not garage.put_away(o, ped) then return false, "Get off the " .. item.name .. " first." end
    local paid = M.pays(o, item)
    if paid > 0 and not cash.give(paid) then return false, "The payment did not go through. You still own it." end
    store.remove(o)
    core.log(string.format("sold %s for %d", item.id, paid))
    if paid == 0 then return true, item.name .. " scrapped. The berth is free." end
    return true, item.name .. " sold for " .. core.money(paid) .. "."
end

function M.recover(o: store.Owned, item: catalog.Item): (boolean, string)
    local ped = core.player()
    if ped == nil or not owned(o) or not (o.lost or o.out) then return false, "It is at its dock." end
    if garage.in_use(o, ped) then return false, "Get off the " .. item.name .. " first." end
    local fee = catalog.recover(item)
    local no = can_pay(fee)
    if no ~= nil then return false, no end
    if not cash.take(fee) then return false, "The payment failed. Nothing was charged." end
    garage.put_away(o, ped)
    local out = o.out
    o.lost, o.out, o.wait = false, false, true
    garage.fresh(o)
    store.write()
    local d = places.get(o.dock)
    return true, (if out then "Brought in" else "Repaired") .. ". It is tied up at " .. (if d ~= nil then d.name else "its dock") .. "."
end

-- What bringing it here costs now, and how far it is. nil and why when it cannot be ordered.
function M.bring_fee(o: store.Owned, item: catalog.Item): (number?, string?)
    local ped = core.player()
    if ped == nil or not owned(o) or o.lost then return nil, "It cannot be brought now." end
    if garage.on_the_way(o) then return nil, "It is on its way to you." end
    if o.wait then return nil, "It is not at its dock yet." end
    local px, py = core.coords(ped)
    local x, y = garage.icon_at(o, ped)
    if px == nil or py == nil then return nil, "It cannot be brought now." end
    if x == nil or y == nil then return nil, "You are on it." end
    local far = core.flat(px, py, x, y)
    if far < 150 then return nil, "It is right here." end
    return catalog.bring(item, far), nil
end

function M.bring(o: store.Owned, item: catalog.Item): (boolean, string)
    local fee, why = M.bring_fee(o, item)
    if fee == nil then return false, why or "" end
    local ped = core.player()
    if ped == nil then return false, "It cannot be brought now." end
    if garage.in_use(o, ped) then return false, "Somebody is on the " .. item.name .. "." end
    local px, py, pz = core.coords(ped)
    if px == nil or py == nil or pz == nil then return false, "It cannot be brought now." end
    local at = garage.water_near(item, px, py, pz)
    if at == nil then return false, "No deep water near you. Nothing was charged." end
    local no = can_pay(fee)
    if no ~= nil then return false, no end
    if not cash.take(fee) then return false, "The payment failed. Nothing was charged." end
    garage.bring(o, item, at, function() cash.give(fee) end)
    core.log(string.format("%s ordered to %.1f %.1f for %d", item.id, at[1], at[2], fee))
    return true, "On its way. Look for it in the water near you."
end

function M.move(o: store.Owned, item: catalog.Item, d: places.Dock): (boolean, string)
    local ped = core.player()
    if ped == nil or not owned(o) or o.lost then return false, "It cannot be moved now." end
    if o.out then return false, "Dock it first, or have it brought in." end
    local no = M.no_dock(d, item)
    if no ~= nil then return false, no end
    if not garage.put_away(o, ped) then return false, "Get off the " .. item.name .. " first." end
    o.dock, o.wait = d.id, true
    garage.fresh(o)
    store.write()
    return true, item.name .. " moved to " .. d.name .. "."
end

return M
