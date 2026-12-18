--!strict
-- Boats & Planes: what is for sale. A new boat is one more line here.
--   id: kept in the save, so never change one that is out; it is also the game's model name.
--   pic: its place in the picture sheets (boats_1.png holds 1 to 16, boats_2.png the rest).

local core = require("marina/core")
local config = require("marina/config")

export type Item = {
    id: string, name: string, kind: string, price: number, pic: number, words: string,
    small: boolean, -- two of these fit at a dock
    key: string,
}

local M = {}

M.RESALE = 0.6 -- of the price, when sold back
M.RECOVER = 0.05 -- of the price, to bring back a wreck

local function item(pic: number, id: string, name: string, kind: string, price: number, words: string): Item
    return { id = id, name = name, kind = kind, price = if config.TEST then config.TEST_PRICE else price, pic = pic,
        words = words, small = kind == "Jet ski" or kind == "Kayak", key = tostring(vise.mm3_64(id)) }
end

-- Cheapest first.
M.ITEMS = {
    item(1, "kayak", "Crest Kayak", "Kayak", 400, "No fuel, no noise, no excuses. Bring a paddle."),
    item(2, "seashark", "Seashark Hydroblast", "Jet ski", 8500, "The one everybody learns on. Starts every time."),
    item(3, "azure", "Seashark Azure", "Jet ski", 11000, "Three seats and a lot more pull than it looks."),
    item(4, "sedna", "Seashark Sedna", "Jet ski", 13500, "Loud green and quick. You will be noticed."),
    item(5, "skivvy", "Lure Predator L20S", "Skiff", 18000, "Shallow water and shade. An easy day out."),
    item(6, "dinghy", "Dingus Como", "Inflatable", 21000, "Takes a beating and comes back for more."),
    item(8, "airgator", "Airgator Airboat 09", "Airboat", 25000, "Made for the swamp. Hold on to your hat."),
    item(7, "nepa", "Dingus Nepa", "Inflatable", 32000, "Twin outboards on a hull that shrugs off chop."),
    item(9, "bombora", "Bombora S23 CCS", "Fishing", 38000, "A clean centre console, ready for the flats."),
    item(24, "tao", "Nagasaki Tao", "Wake boat", 46000, "Tower up, music on, somebody on the rope behind."),
    item(10, "lurepredator", "Lure Predator L35P", "Fishing", 56000, "Runs far, fishes hard, gets you home by dark."),
    item(16, "seacab", "Hulls Seacab", "Water taxi", 64000, "Retired from the tourist run. Room for everyone."),
    item(12, "squalo", "Shitzu Squalo", "Cruiser", 70000, "Weekends at anchor, with a cabin to sleep it off."),
    item(15, "hemming", "Rugger Hemming", "Work boat", 85000, "Honest, heavy and built to work every day."),
    item(25, "seaenchantress", "Hulls Sea Enchantress", "Dive boat", 95000, "Took tourists to the reef for years. Knows the way."),
    item(11, "rhode", "Rugger Rhode", "Sport fisher", 105000, "Four engines. The fish do not stand a chance."),
    item(26, "clarion", "Clarion", "Speedboat", 115000, "Long nose, big engines, no patience."),
    item(13, "speeder700gt", "Speeder 700 GT", "Speedboat", 125000, "Low, long and fast. Best seen leaving."),
    item(14, "shasa", "Calder Shasa", "Cruiser", 150000, "Sun deck up top, shade below. Bring friends."),
    item(27, "blade500", "Blade 500", "Race boat", 175000, "Twin hulls that barely touch the water."),
    item(18, "fortune", "Rugger Fortune", "Tug", 185000, "More muscle than manners. Pulls anything."),
    item(21, "cretacean", "Rugger Cretacean", "Trawler", 220000, "A working shrimper with the smell to prove it."),
    item(17, "torlan", "Calder Torlan", "Yacht", 300000, "A dark hull and a quiet cabin. Very tidy."),
    item(22, "marquis", "Calder Marquis", "Sailing yacht", 340000, "One tall mast and nowhere to be."),
    item(20, "dibnah", "Calder Dibnah", "Yacht", 650000, "Three decks of showing off."),
    item(19, "yakuruna", "Calder Yakuruna", "Yacht", 850000, "The one they point at from the beach."),
    item(23, "calder", "Calder CB69", "Yacht", 1300000, "A floating house with a better view."),
} :: { Item }

function M.get(id: string): Item?
    for _, i in ipairs(M.ITEMS) do
        if i.id == id then return i end
    end
    return nil
end

function M.sale(i: Item): number
    return math.floor(i.price * M.RESALE)
end

function M.recover(i: Item): number
    return math.max(1, math.floor(i.price * M.RECOVER))
end

local HEAVY = { Yacht = true, ["Sailing yacht"] = true, Trawler = true, Tug = true }

-- What it costs to have one brought somewhere, by the metres between.
function M.bring(i: Item, metres: number): number
    if config.TEST then return 1 end
    local base, km = 600, 350
    if i.small then base, km = 250, 150 elseif HEAVY[i.kind] then base, km = 2500, 900 end
    return math.floor((base + km * metres / 1000) / 50 + 0.5) * 50
end

function M.same_model(i: Item, key: string?): boolean
    return key ~= nil and core.key(i.key) == key
end


return M
