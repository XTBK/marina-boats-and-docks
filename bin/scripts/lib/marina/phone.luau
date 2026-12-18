--!strict
-- Boats & Planes: the MARINA app on the game's own phone: buy a boat and choose its dock, see
-- what you own, move it, sell it, bring back a wreck, and find your docks.
--
-- The page is drawn INTO the phone's screen the way the fishing mod's FISHING app is (that
-- code, proven in the game, is used here as it was): the game gives a drawing surface, the
-- phone in your hand shows it, and only the parts that changed are painted again.
--
-- D-pad / arrows / wheel move, A (Enter) picks, LB RB (Q E) change page, B (Backspace) goes
-- back and closes. While it is open the game's own menu and phone buttons are held.

local UI = require("ui_kit")
local Input = require("ui_kit_input")
local GameUI = require("game_ui")
local base = require("marina/core")
local catalog = require("marina/catalog")
local places = require("marina/places")
local store = require("marina/store")
local cash = require("marina/cash")
local garage = require("marina/garage")
local labels = require("marina/labels")
local orders = require("marina/orders")
local paint = require("marina/paint")

local core = { try = base.try, log = base.log, log_once = base.log_once, money = base.money,
    valid = base.exists, player_ped = base.player, model_of = base.model_of }

local Draw = UI.draw

local M = {}

-- Is the save loaded (boats_and_planes.luau answers)?
function M.ready(): boolean return false end

-- The page is laid out in units: 1080 high (as the kit's screen) and as wide as the
-- surface's shape makes it.
local RT_W, RT_H = 690, 1206
local H = 1080
local W = math.floor(H * RT_W / RT_H + 0.5) -- 618
local BATCH = 240 -- pieces a frame at most
local LAY = 4 -- bands newly laid out in a frame at most
local LAY_FRAMES = 5 -- frames a page may take to be laid out (a picture not there yet is not waited for)
local REPEAT = 3 -- frames each part of the page is painted in
local REFRESH = 2 -- seconds: all of it painted again now and then (should a part be lost)
local WAIT_FRAMES = 2 -- frames between putting the surface on the phone and the first paint
local SETTLE = 3 -- seconds after opening in which the whole page is painted again and again
local SETTLE_EVERY = 0.25 -- seconds: how often, then
local CHECKS = { 0.25, 1, 3 } -- seconds after opening: does the phone still show our surface?
local PUT_AGAIN = 2 -- times at most the surface is put on the phone again in one open

-- Natives by hash (1.0.2.1; names are not always in the game's table at run time)
local NAT = {
    sprite = "0x9F47B86CD5A28148", -- GRAPHICS::_DRAW_SCRIPT_SPRITE_WITH_UV
    render_id = "0xD72A98A81AAF321E", -- HUD::SET_TEXT_RENDER_ID
    allocate = "0x1C97BB4B57671734", -- GRAPHICS::_ALLOCATE_RENDER_TARGET
    deallocate = "0xB349B42239365CDF", -- GRAPHICS::_DEALLOCATE_RENDER_TARGET
    -- (the checker calls it a stub: only its answer is a constant 1, the binding itself is
    -- done, as VICEHUSTLING's TRAP app uses it in the game)
    put_on = "0x8322B5196D98C143", -- vise-validate: ignore; GRAPHICS::_UPDATE_RENDER_TARGET_ON_ENTITY
    entity_rt = "0x05DB53CE80F94EE6", -- HUD::_GET_ENTITY_RENDER_TARGET_ID
    frame = "0x030EFF3E882056A7", -- MISC::GET_FRAME_COUNT
    just = "0xE224B6D0A7FBE8EF", -- PAD::IS_CONTROL_JUST_PRESSED
    disable = "0xF863094301664992", -- PAD::DISABLE_CONTROL_ACTION
}
local SPRITE_SIG = "u64,u32,f32,f32,f32,f32,f32,i32,i32,i32,i32,f32,f32,f32,f32->"

-- The game's menu and phone buttons, held while the app is open so the phone behind it
-- does not move or open another app (read first: the kit reads them before this).
local HOLD: { number } = {
    0x6319DB71, 0x05CA7C52, 0xA65EBAB4, 0xDEB34313, -- frontend up, down, left, right
    0x171910DC, 0xC7B5340A, 0x156F7119, 0x6DB8C62F, 0x7C0162C0, -- select, accept, cancel, X, Y
    0xE885EF16, 0x17BEC168, 0x51104035, 0x6FED71BC, -- LB, RB, LT, RT
    0x8CFFE0A1, 0x78114AB3, 0x877F1027, 0x08BD758C, 0x4AF4D473, -- nav up, down, left, right; delete
    0x911CB09E, 0x4403F97F, 0xAD7FCC5B, 0x65F9EC5B, -- game menu up, down, left, right
    0x85397EB5, 0x43DBF61F, 0x308588E6, 0xFBD7B3E6, 0xD596CFB0, -- select, accept, cancel, option, extra
    0xCBD5B26E, 0x110AD1D2, 0x81457A1A, 0x9DA42644, -- tab left, right, scroll forward, backward
    0x0DC15ADD, 0xB1DA5574, 0x1AF81D9E, 0x82A9B758, -- script pad up, down, left, right
    0xDD833287, -- cellphone cancel
    0x62800C92, 0x8BDE7443, 0x9D2AEA88, 0x27568539, -- cursor scroll up, down, accept, cancel
}
local WHEEL_UP = { 0x62800C92, 0x9DA42644 } -- cursor scroll up, game menu scroll backward
local WHEEL_DOWN = { 0x8BDE7443, 0x81457A1A } -- cursor scroll down, game menu scroll forward

-- Colours: a bright boat market by the sea. Warm paper, white cards, navy ink, coral prices.
local WHITE = { 255, 255, 255, 1 }
local INK = { 11, 27, 51, 1 }
local SOFT = { 92, 104, 124, 1 }
local FAINT = { 150, 156, 168, 1 }
local TEAL = { 14, 165, 168, 1 }
local CORAL = { 226, 78, 66, 1 }
local SAND = { 246, 231, 211, 1 }
local SHADE = { 70, 50, 40, 0.16 }
local GOOD = { 168, 240, 214, 1 }
local BAD = { 255, 196, 178, 1 }

-- Pictures: the boats (the game's own, 512 x 256 each, four a row) and the app's artwork.
local DIR = "boats_and_planes/"
local SHEETS = { DIR .. "boats_1.png", DIR .. "boats_2.png" }
local ART = DIR .. "art.png"

-- Layout
local HEAD_Y1 = 172
local TABS_Y1 = 252
local FOOT_Y0 = 1002
local MARGIN = 24
local CARD_H = 150 -- a boat's card: five on a page
local ROW_H = 106 -- a plain row
local HELP_H = 66 -- one line of words over the rows
local HERO_H = 420 -- the big picture, the words and the price on a boat's own page

local TABS = { "BOATS", "GARAGE", "DOCKS" }

local P: { [string]: any } = {
    blur = false,
    is_open = false,
    tab = 1,
    sel = { 1, 1, 1 },
    first = { 1, 1, 1 },
}

-- The surface and the phone
local S = {
    epoch = 0,
    rt = -1, -- our surface
    was = -1, -- the phone's own surface, given back on close
    phone = nil :: string?, -- the phone in your hand
    painted = {} :: { [number]: string }, -- each band's look when last painted
    queue = {} :: { any }, -- batches waiting: { calls, bands }
    missing = false, -- a band waits for a picture the game has not got yet
    retry = 0,
    at = 0, -- pieces of the current batch: painted in how many frames so far
    frame = -1,
    dirty = true,
    since_full = 0,
    pieces_total = 0,
    laid = 0, -- bands in the last layout
    kept = {} :: { [number]: { key: string, calls: { any } } }, -- each band as last laid out
    tries = 0, -- frames the page has been laid out in so far
    lays = 0, -- bands laid out so far (for the tests)
    coats = 0, -- whole paints while the app is closed
    first_done = false,
    linger = 0, -- seconds the buttons stay held after closing
    why = "",
    device = "",
    -- this open, for its log line
    age = 0, -- seconds since it opened
    next_full = 0, -- age at which the page is painted whole again (while settling)
    bound_frame = -1, -- game frame the surface was put on the phone
    t0 = 0, -- ms (wall clock) when it opened
    f0 = -1, -- game frame when it opened
    t_surface = -1, -- ms after opening: the surface on the phone
    t_first = -1, -- ms after opening: the page first painted whole
    f_first = -1, -- frames after opening: the same
    lay_ms = -1, -- ms the first layout took (pictures loaded then, if any)
    fulls = 0, -- whole-page paints finished
    check_i = 1,
    seen = {} :: { string }, -- what the phone showed at each check
    put_again = 0,
    told = false, -- the open's log line written
    odd = false, -- opened though the game said the phone was not out: it counts while it is in the hand
    odd_task = false, -- and its phone task was running then (with the game's "also then" answer)
}

-- For previews (offline): the page is shown in a phone shape on the screen, no surface.
M._preview = false

local function log(text: string)
    core.log("phone: " .. text)
end

local function try(name: string, sig: string, ...: any): (boolean, ...any)
    return core.try(name, sig, ...)
end

-- Milliseconds on VISE's clock (0 where there is none), and the game's frame count.
local function clock_ms(): number
    local ok, t = pcall(function(): any
        local st = (vise :: any).stats
        return if type(st) == "function" then st().uptime_ms else nil
    end)
    return if ok and type(t) == "number" then t else 0
end

local function game_frame(): number
    local ok, f = pcall(vise.native.call, NAT.frame, "->i32")
    return if ok and type(f) == "number" then f else -1
end

local function since_open(): number
    return math.max(0, math.floor(clock_ms() - S.t0 + 0.5))
end

-- ---------------------------------------------------------------------------
-- The phone in your hand
-- ---------------------------------------------------------------------------
-- Is the game's phone out (its task running, its state up)?
local function phone_out(ped: string): boolean
    local ok1, task = try("PED::IS_PED_RUNNING_MOBILE_PHONE_TASK", "h,b->b", ped, false)
    local ok2, st = try("MOBILE::_GET_MOBILE_PHONE_STATE_FOR_PED", "h->i32", ped)
    if not (ok1 and ok2) or type(st) ~= "number" then return false end
    return st >= 0 and task == true
end

-- The phone itself: the thing in either hand with the phone's model.
local function find_phone(ped: string): string?
    local okm, pm = try("MOBILE::_GET_MOBILE_PHONE_MODEL_FOR_PED", "h->u64", ped)
    local want = if okm and type(pm) == "string" and #pm > 2 then base.key(pm) else nil
    if want == nil or want == "0X0" or want == "0X0000000000000000" then return nil end
    for _, hand in ipairs({ "ENTITY::_GET_ENTITY_ATTACHED_TO_PED_RIGHT_HAND", "ENTITY::_GET_ENTITY_ATTACHED_TO_PED_LEFT_HAND" }) do
        local ok, e = try(hand, "h->h", ped)
        if ok and core.valid(e) and e ~= ped and core.model_of(e) == want then
            return e
        end
    end
    return nil
end

-- The phone task, also in the one state of the player in which the game's plain answer is no (read in
-- its code, 12-17: the task runs, a state field of the player is 5, and the task native says no unless its
-- second argument is true; the phone state native then says -1 whatever is asked). The game's own scripts
-- ask with true in some places.
local function task_up(ped: string): boolean
    local ok, task = try("PED::IS_PED_RUNNING_MOBILE_PHONE_TASK", "h,b->b", ped, true)
    return ok and task == true
end

-- ---------------------------------------------------------------------------
-- The page: bands of pieces, laid out with the UI kit in its "record" mode
-- ---------------------------------------------------------------------------
-- Runs fn with the kit recording its pieces on a W x H page, and gives the pieces.
local function capture(y0: number, y1: number, fn: () -> ()): { any }
    local st: any = Draw.state
    local saved = { st.backend, st.width, st.count, st.skipped, st.clip, st.alpha, st.fade, st.record }
    st.backend, st.width, st.count, st.skipped = "record", W, 0, false
    st.alpha, st.fade, st.record = 1, nil, {}
    st.clip = { 0, y0, W, y1 - y0 }
    local ok, err = pcall(fn)
    local out = st.record
    st.backend, st.width, st.count, st.skipped = saved[1], saved[2], saved[3], saved[4]
    st.clip, st.alpha, st.fade, st.record = saved[5], saved[6], saved[7], saved[8]
    if not ok then error(err, 0) end
    return out
end

local function text(s: string, x: number, cap_top: number, cap: number, face: string, color: { number },
    align: string?, max_w: number?)
    Draw.text(s, x, cap_top, { size = Draw.cap_size(cap, face), face = face, color = color, capline = true,
        align = align, max_width = max_w })
end

local function measure(s: string, cap: number, face: string): number
    return Draw.measure(s, Draw.cap_size(cap, face), face)
end

function M.load_pictures()
    for _, path in ipairs({ ART, SHEETS[1], SHEETS[2] }) do Draw.picture(path) end
end

-- The height at which words fit their place: as asked, or smaller, at least 17.
local function fit_cap(s: string, cap: number, w: number, face: string?): number
    return math.clamp(math.floor(cap * w * 0.97 / math.max(1, measure(s, cap, face or "bold")) * 2) / 2, math.min(cap, 17), cap)
end

-- The page's own background, the part of it behind the band being drawn.
local function paper(y0: number, y1: number)
    Draw.rect(0, y0, W, y1 - y0, SAND)
    local a = Draw.picture(ART)
    if a ~= nil then
        Draw.image(a, 0, y0, W, y1 - y0, WHITE, { 1006 / 1024, (2 + y0 / H * 508) / 512, 1018 / 1024, (2 + y1 / H * 508) / 512 })
    end
end

local function boat_picture(item: catalog.Item, x: number, y: number, w: number, h: number)
    local s = if item.pic > 16 then 2 else 1
    local k = (item.pic - 1) % 16
    local p = Draw.picture(SHEETS[s])
    if p == nil then
        Draw.round_rect(x, y, w, h, 12, SAND)
        return
    end
    local rows = if s == 1 then 4 else 3
    local u, v = (k % 4) / 4, (k // 4) / rows
    Draw.image(p, x, y, w, h, WHITE, { u + 0.5 / 2048, v + 0.5 / (rows * 256), u + 0.25 - 0.5 / 2048, v + 1 / rows - 0.5 / (rows * 256) })
end

local function badge(mine: boolean, x: number, y: number, size: number)
    local a = Draw.picture(ART)
    local u = if mine then 0 else 140
    if a ~= nil then Draw.image(a, x, y, size, size, WHITE, { u / 1024, 300 / 512, (u + 128) / 1024, 428 / 512 }) end
end

local function card(x: number, y: number, w: number, h: number, on: boolean)
    Draw.shadow(x + 3, y + 5, w - 6, h - 5, 9, SHADE)
    if on then Draw.round_rect(x - 4, y - 4, w + 8, h + 8, 18, TEAL) end
    Draw.round_rect(x, y, w, h, 14, WHITE)
end

-- Words over as many lines as they need (two at most), cut between words.
local function lines(s: string, cap: number, face: string, w: number): { string }
    local out, now = {}, ""
    for word in string.gmatch(s, "%S+") do
        local try_it = if now == "" then word else now .. " " .. word
        if now ~= "" and measure(try_it, cap, face) > w and #out == 0 then
            table.insert(out, now)
            now = word
        else
            now = try_it
        end
    end
    table.insert(out, now)
    return out
end

-- ---------------------------------------------------------------------------
-- What the pages say
-- ---------------------------------------------------------------------------
type Row = { title: string, sub: string?, right: string?, rc: { number }?, run: (() -> ())?,
    item: catalog.Item?, -- a boat's card, with its picture
    dock: boolean?, -- a dock's row: true for one that is the player's
    main: boolean?, -- the button that pays
    c1: number?, c2: number?, -- a paint: its colours (0xRRGGBB)
    on: boolean?, -- what the boat has now
}
type Page = { title: string, rows: () -> { Row }, sel: number, first: number, item: catalog.Item?,
    help: (() -> string)?, browse: any?, list: any? } -- help: one line over the rows; browse: see browse_page;
    -- list: on the question before paying, the list it was asked from

local pages: { Page } = {} -- opened over the tabs, the last one shown
local said = { text = "", left = 0, good = true } -- the answer to the last order, in the header

local function now_page(): Page?
    return pages[#pages]
end

local function push(title: string, rows: () -> { Row }, item: catalog.Item?)
    table.insert(pages, { title = title, rows = rows, sel = 1, first = 1, item = item })
    S.dirty = true
end

-- An order was carried out: its words go in the header, and the tabs come back.
local function answer(done: boolean, words: string)
    said.text, said.left, said.good = words, 6, done
    pages = {}
    S.dirty = true
end

local function ask(title: string, yes: string, sub: string?, right: string?, item: catalog.Item?, run: () -> (boolean, string))
    push(title, function()
        return {
            { title = yes, sub = sub, right = right, main = true, run = function() answer(run()) end },
            { title = "Cancel", run = function()
                table.remove(pages)
                S.dirty = true
            end },
        }
    end, item)
end

local function buy_dock(d: places.Dock)
    ask(d.name, "Buy this dock", d.area, core.money(d.price), nil, function()
        return orders.buy_dock(d)
    end)
end

-- The docks to choose from for a boat, each free one starting `pick`.
local function dock_rows(item: catalog.Item, not_this: string?, pick: (places.Dock) -> ()): { Row }
    local out: { Row } = {}
    for _, d in ipairs(places.DOCKS) do
        if d.id ~= not_this then
            if not orders.mine(d) then
                table.insert(out, { title = d.name, sub = if d.big then "For sale, fits yachts" else "For sale", dock = false, right = core.money(d.price), rc = CORAL,
                    run = function() buy_dock(d) end })
            else
                local why = if garage.too_big(d, item) then "Too small for this boat"
                    elseif d.big and item.small then "Boats and yachts only"
                    elseif not garage.room(d, item) then orders.holds(d) else nil
                table.insert(out, { title = d.name, sub = why or orders.holds(d), dock = true,
                    right = if why then (if garage.room(d, item) or (d.big and item.small) then "No" else "Full") else nil, rc = FAINT, run = if why then nil else function() pick(d) end })
            end
        end
    end
    return out
end

local function listing(item: catalog.Item)
    push(item.name, function()
        return { { title = "Buy now", sub = "Delivered to your dock", right = core.money(item.price), main = true, run = function()
            push("Deliver to", function()
                return dock_rows(item, nil, function(d)
                    ask("Confirm", "Pay " .. core.money(item.price), "Delivered to " .. d.name, nil, item, function()
                        local done, words = orders.buy(item, d)
                        if done then P.tab, P.sel[2] = 2, #store.all() end -- their new boat, under GARAGE
                        return done, words
                    end)
                end)
            end)
        end } }
    end, item)
end

local function boat_rows(): { Row }
    local money = cash.total() or 0
    local out: { Row } = {}
    for _, item in ipairs(catalog.ITEMS) do
        table.insert(out, { title = item.name, sub = item.kind, right = core.money(item.price), item = item,
            rc = if money >= item.price then CORAL else FAINT, run = function() listing(item) end })
    end
    return out
end

local function status(o: store.Owned): string
    local d = places.get(o.dock)
    local at = if d ~= nil then d.name else "its dock"
    if o.lost then return if o.out then "Adrift" else "Wrecked" end
    if garage.on_the_way(o) then return "On its way to you" end
    if o.out then return "Left out" end
    if o.wait and o.h == orders.NEW then return "On its way" end
    return "At " .. at
end

-- key: the map icon it goes to (shop.route, set by the main script)
M.route = function(_: string, _: string, _: number, _: number, _: number): boolean return false end
local function waypoint(name: string, key: string, x: number, y: number, z: number)
    local ok = M.route(name, key, x, y, z)
    answer(ok == true, if ok then "Waypoint set to " .. name .. "." else "The waypoint could not be set.")
end

-- ---------------------------------------------------------------------------
-- Paint & upgrades
-- ---------------------------------------------------------------------------
-- A word in the header, the pages stay open.
local function tell_them(words: string, good: boolean)
    said.text, said.left, said.good = words, 6, good
    S.dirty = true
end

-- A list of things to see on the boat: what the player rests on is put on it by itself, Select
-- pays for it and keeps it, going back leaves the boat as it was.
local REST = 0.4 -- seconds on a row before it is put on
local RETRY = 1 -- seconds between two goes when the boat cannot be worked on
type Browse = { o: store.Owned, item: catalog.Item, g: paint.Group, list: { paint.Choice }, -- n 0: their own taken off
    at: number, rest: number, wait: number, why: string?, buy: number? }

local function browse_list(o: store.Owned, item: catalog.Item, g: paint.Group): { paint.Choice }
    local list = table.clone(paint.offer(item, o.fit, g.id))
    if paint.has_none(g.id) and (o.fit[g.id] ~= nil or paint.now(item, o.fit, g.id) == nil) then
        table.insert(list, 1, { n = 0, name = labels.none(item.id, if paint.dropped(item, o.fit, g.id) then nil else o.fit.look, g.id), hash = 0 })
    end
    return list
end

-- Is this how the boat is, paid for? (A paint job that was changed since can be had again, plain.)
local function theirs(b: Browse, c: paint.Choice, known: paint.Choice?): boolean
    if c.n == 0 then return b.o.fit[b.g.id] == nil end
    local has = known or paint.now(b.item, b.o.fit, b.g.id)
    return has ~= nil and has.n == c.n and not (b.g.id == "look" and paint.changed(b.o.fit))
end

local function tried(b: Browse, c: paint.Choice): paint.Trial?
    local t = paint.trial()
    return if t ~= nil and t.o == b.o and t.id == b.g.id and (t.n or 0) == c.n then t else nil
end

local function browse_state(b: Browse, sel: number): string
    local c = b.list[sel]
    if c == nil then return "" end
    if b.why ~= nil then return b.why end
    if theirs(b, c) then return labels.STATE.yours end
    if b.buy == c.n then return labels.STATE.buy end
    local t = tried(b, c)
    if t == nil or t.state == "asked" then
        return if b.g.id == "motor" or b.g.id == "top" or b.g.id == "name" or b.g.id == "num" then labels.STATE.slow else labels.STATE.soon
    end
    if t.state ~= "on" then return labels.STATE.no end
    local takes = paint.takes(b.item, b.o.fit, b.g.id, if c.n == 0 then nil else c.n)
    if takes ~= nil then return labels.STATE[takes] end
    return if b.g.id == "look" and paint.changed(b.o.fit) then labels.STATE.over else labels.STATE.on
end

-- Each frame while such a list is open.
local function browse(b: Browse, sel: number, dt: number)
    local c = b.list[sel]
    if c == nil then return end
    if sel ~= b.at then
        b.at, b.rest, b.wait, b.buy = sel, 0, 0, nil
        if b.why ~= nil and paint.near(b.o, b.item) then b.why = nil end
        S.dirty = true
    end
    b.rest += dt
    b.wait -= dt
    -- walked away from it: as it was, and the line says where to go
    if paint.trial() ~= nil and b.wait <= 0 then
        if not paint.near(b.o, b.item) then
            paint.cancel()
            b.why, b.buy, b.wait = labels.STATE.far, nil, RETRY
            S.dirty = true
            return
        end
    end
    if theirs(b, c) then
        if paint.trial() ~= nil and b.rest >= REST then paint.cancel() end
        return
    end
    local t = tried(b, c)
    if t == nil then
        if (b.rest < REST and b.buy == nil) or b.wait > 0 then return end
        local ok, why = paint.try_on(b.o, b.item, b.g.id, if c.n == 0 then nil else c.n)
        local line = if ok then nil elseif string.find(why, "^Go to your") ~= nil then labels.STATE.far else why
        b.wait = if ok then 0 else RETRY
        if not ok and b.buy ~= nil then
            b.buy = nil
            tell_them(why, false)
        end
        if line ~= b.why or ok then
            b.why = line
            S.dirty = true
        end
        return
    end
    if b.buy == nil or t.state == "asked" then return end
    b.buy = nil -- (once, whatever comes of it)
    if t.state ~= "on" then
        tell_them(labels.STATE.no, false)
        return
    end
    local done, words = paint.keep()
    tell_them(words, done)
    b.list = browse_list(b.o, b.item, b.g)
    b.rest = 0
    local page = now_page()
    if page ~= nil then
        page.sel = math.clamp(page.sel, 1, math.max(1, #b.list))
        local has = paint.now(b.item, b.o.fit, b.g.id)
        for i, k in ipairs(b.list) do
            if done and (if has ~= nil then k.n == has.n else k.n == 0) then page.sel = i end
        end
        b.at = page.sel
    end
end

-- The question before a dear one is paid. What it is about stays on the boat meanwhile.
local function ask_page(b: Browse, c: paint.Choice, price: number)
    local from = now_page()
    local since = S.age
    local function back()
        table.remove(pages)
        S.dirty = true
    end
    push("Pay " .. core.money(price) .. "?", function(): { Row }
        return { { title = labels.YES, sub = c.name, right = core.money(price), main = true, run = function()
            if S.age - since < 0.3 then return end -- (Select pressed twice by accident is no answer)
            back()
            b.buy, b.wait = c.n, 0
        end }, { title = labels.NO, run = back } }
    end)
    local page = pages[#pages]
    page.browse, page.list = b, from
    page.help = function(): string
        return browse_state(b, if from ~= nil then from.sel else 1)
    end
end

-- Away from it, or it cannot be put on: there is nothing to ask any more.
local function ask_over(b: Browse)
    local t = paint.trial()
    if b.why == nil and (t == nil or t.state ~= "no") then return end
    table.remove(pages)
    tell_them(b.why or labels.STATE.no, false)
end

local function browse_page(o: store.Owned, item: catalog.Item, g: paint.Group)
    local b: Browse = { o = o, item = item, g = g, list = browse_list(o, item, g), at = 1, rest = 0, wait = 0 }
    push(g.title, function(): { Row }
        local out: { Row } = {}
        local now = paint.now(item, o.fit, g.id)
        for _, c in ipairs(b.list) do
            local mine = if now == nil then c.n == 0 and theirs(b, c) else theirs(b, c, now) -- (what is on it: looked up once)
            local was = not mine and now ~= nil and now.n == c.n -- (a paint job, changed since)
            table.insert(out, { title = c.name, sub = if was then "Yours, as it came" else c.sub, c1 = c.c1, c2 = c.c2, on = mine,
                right = if mine then nil elseif c.n == 0 then "Free" else core.money(paint.price(item, g.id, c.n)), rc = CORAL, run = function()
                    local t = tried(b, c)
                    if mine then
                        tell_them(labels.STATE.yours, true)
                    elseif c.n ~= 0 and b.buy ~= c.n and b.why == nil and (t == nil or t.state ~= "no") and paint.price(item, g.id, c.n) >= labels.MUST_ASK then
                        ask_page(b, c, paint.price(item, g.id, c.n))
                    else
                        b.buy, b.wait = c.n, 0
                    end
                    S.dirty = true
                end })
        end
        return out
    end)
    local page = pages[#pages]
    page.browse = b
    page.help = function(): string
        return browse_state(b, page.sel)
    end
    local now = paint.now(item, o.fit, g.id)
    for i, c in ipairs(b.list) do
        if now ~= nil and c.n == now.n then page.sel, b.at = i, i end
    end
end

-- The engine and the hull: nothing to see first, so it is asked once more.
local function work_page(o: store.Owned, item: catalog.Item, title: string, kinds: { paint.Group })
    push(title, function(): { Row }
        local out: { Row } = {}
        for _, g in ipairs(kinds) do
            for _, c in ipairs(paint.choices(item, g.id)) do
                local mine = (o.fit[g.id] or 0) >= c.n
                local stage = if g.id == "engine" then paint.STAGES[c.n] else nil
                local name = if stage ~= nil then "Engine " .. string.lower(c.name) else c.name
                table.insert(out, { title = name, on = mine,
                    sub = if stage ~= nil then string.format("+%d%% power, +%d%% speed", math.floor((stage[2] - 1) * 100 + 0.5), stage[3]) else g.sub,
                    right = if mine then nil else core.money(paint.price(item, g.id, c.n)), rc = CORAL, run = if mine then nil else function()
                        push("Confirm", function(): { Row }
                            return { { title = "Pay " .. core.money(paint.price(item, g.id, c.n)), sub = name .. " for your " .. item.name, main = true, run = function()
                                local done, words = paint.fit_up(o, item, g.id, c.n)
                                table.remove(pages)
                                tell_them(words, done)
                            end }, { title = "Cancel", run = function()
                                table.remove(pages)
                                S.dirty = true
                            end } }
                        end)
                    end })
            end
        end
        return out
    end)
    pages[#pages].help = function(): string
        return labels.WORK
    end
end

-- The kinds of one part of the menu that there is something to choose of (a kind paint.luau does
-- not know is left out).
local function kinds_of(o: store.Owned, item: catalog.Item, ids: { string }): { paint.Group }
    local out: { paint.Group } = {}
    for _, id in ipairs(ids) do
        for _, g in ipairs(paint.GROUPS) do
            if g.id == id then
                local n = #paint.offer(item, o.fit, id)
                local one = false -- is the only one there is worth showing?
                if n == 1 then
                    one = id == "engine" or id == "strong" or paint.now(item, o.fit, id) == nil
                        or (id == "look" and paint.changed(o.fit)) or (paint.has_none(id) and o.fit[id] ~= nil)
                end
                if n > 1 or one then table.insert(out, g) end
            end
        end
    end
    return out
end

local function kinds_page(o: store.Owned, item: catalog.Item, title: string, ids: { string })
    push(title, function(): { Row }
        local out: { Row } = {}
        for _, g in ipairs(kinds_of(o, item, ids)) do
            local c = paint.now(item, o.fit, g.id)
            local over = paint.over(item, o.fit, g.id)
            table.insert(out, { title = g.title, sub = if over ~= nil then labels.UNDER[over] elseif c ~= nil then "Now: " .. c.name else g.sub, c1 = if c ~= nil then c.c1 else nil,
                run = function() browse_page(o, item, g) end })
        end
        return out
    end)
end

local function paint_page(o: store.Owned, item: catalog.Item)
    push("Make it yours", function(): { Row }
        local out: { Row } = {}
        for _, part in ipairs(labels.MENU) do
            local kinds = kinds_of(o, item, part.kinds)
            if #kinds > 0 then
                local first = paint.now(item, o.fit, kinds[1].id)
                local second = if kinds[1].id == "hull" then paint.now(item, o.fit, "trim") else nil
                table.insert(out, { title = part.title, sub = if #kinds < #part.kinds and part.less ~= nil then part.less else part.sub, c1 = if first ~= nil then first.c1 else nil,
                    c2 = if second ~= nil then second.c1 elseif first ~= nil then first.c2 else nil, run = function()
                        if part.kinds[1] == "engine" then work_page(o, item, part.title, kinds)
                        elseif #kinds == 1 then browse_page(o, item, kinds[1])
                        else kinds_page(o, item, part.title, part.kinds) end
                    end })
            end
        end
        return out
    end)
end

local function owned_page(o: store.Owned, item: catalog.Item)
    push(item.name, function()
        local out: { Row } = {}
        if o.lost or o.out then
            table.insert(out, { title = if o.out then "Have it brought in" else "Repair it", sub = "Back at its dock", right = core.money(catalog.recover(item)), main = true,
                run = function() answer(orders.recover(o, item)) end })
        end
        if not o.lost then
            table.insert(out, { title = "Make it yours", sub = "Paint, seats, motor and more", run = function() paint_page(o, item) end })
            local fee, why = orders.bring_fee(o, item)
            table.insert(out, { title = "Bring it to me", sub = why or "To the nearest deep water", right = if fee ~= nil then core.money(fee) else nil, rc = CORAL,
                run = if fee == nil then nil else function()
                    ask("Bring it to me", "Pay " .. core.money(fee), "It comes to the water near you", nil, nil, function() return orders.bring(o, item) end)
                end })
            table.insert(out, { title = "Set waypoint", run = function()
                local ped = core.player_ped()
                local x, y, z = nil, nil, nil
                if ped ~= nil then x, y, z = garage.left_at(o, ped) end
                local d = places.get(o.dock)
                if x ~= nil and y ~= nil and z ~= nil then
                    waypoint("your " .. item.name, "boat" .. o.n, x, y, z)
                elseif d ~= nil then
                    waypoint(d.name, d.id, d.x, d.y, d.z)
                end
            end })
            if not o.out then table.insert(out, { title = "Move to another dock", run = function()
                push("Move to", function()
                    return dock_rows(item, o.dock, function(d) answer(orders.move(o, item, d)) end)
                end)
            end }) end
        end
        local pays = orders.pays(o, item)
        local wreck = o.lost and not o.out
        table.insert(out, { title = if wreck then "Scrap it" else "Sell it", right = if pays > 0 then core.money(pays) else nil, rc = CORAL, run = function()
            ask(item.name, if wreck then "Yes, scrap it" else "Sell for " .. core.money(pays),
                if wreck then "You get nothing for a wreck" else nil, nil, item, function()
                return orders.sell(o, item)
            end)
        end })
        return out
    end, item)
end

local function garage_rows(): { Row }
    local out: { Row } = {}
    for _, o in ipairs(store.all()) do
        local item = catalog.get(o.item)
        if item ~= nil then
            table.insert(out, { title = item.name, sub = status(o), item = item, run = function() owned_page(o, item) end })
        end
    end
    return out
end

local function docks_rows(): { Row }
    local ped = core.player_ped()
    local x, y = nil :: number?, nil :: number?
    if ped ~= nil then x, y = base.coords(ped) end
    local out: { Row } = {}
    for _, d in ipairs(places.DOCKS) do
        local far = if x ~= nil and y ~= nil then base.flat(x, y, d.x, d.y) else nil
        local away = if far == nil then "" elseif far < 950 then string.format("%d m", far) else string.format("%.1f km", far / 1000)
        local mine = orders.mine(d)
        table.insert(out, { title = d.name, dock = mine, sub = if mine then orders.holds(d) else d.area,
            right = if mine then away else core.money(d.price), rc = if mine then SOFT else CORAL, run = function()
                push(d.name, function()
                    local rows: { Row } = {}
                    if not orders.mine(d) then
                        table.insert(rows, { title = "Buy this dock", sub = if d.big then "One yacht or big boat" else "One boat or two jet skis", right = core.money(d.price), main = true,
                            run = function() buy_dock(d) end })
                    end
                    table.insert(rows, { title = "Set waypoint", right = away, rc = SOFT, run = function() waypoint(d.name, d.id, d.x, d.y, d.z) end })
                    if orders.mine(d) and d.price > 0 then
                        table.insert(rows, { title = "Sell this dock", right = core.money(orders.dock_pays(d)), rc = CORAL, run = function()
                            ask(d.name, "Sell for " .. core.money(orders.dock_pays(d)), "It must be empty", nil, nil, function()
                                return orders.sell_dock(d)
                            end)
                        end })
                    end
                    return rows
                end)
            end })
    end
    return out
end

-- The rows shown now: the open page's, else the tab's.
local function rows_of(tab: number): { Row }
    local p = now_page()
    if p ~= nil then return p.rows() end
    if not M.ready() then return { { title = "Loading your save..." } } end
    if tab == 1 then return boat_rows() elseif tab == 2 then return garage_rows() end
    return docks_rows()
end

local EMPTY = { "Nothing for sale today.", "No boats yet. Find one under BOATS.", "No docks yet." }

local function keys_text(): (string, string, string)
    if Input.device() == "pad" then return "LB RB", "B", "A" end
    return "Q E", "Backspace", "Enter"
end

-- A paint: a disc of its main colour, a smaller one of the second.
local function swatch(x: number, y: number, c1: number, c2: number?)
    local function disc(dx: number, dy: number, size: number, c: number)
        Draw.round_rect(dx - 2, dy - 2, size + 4, size + 4, (size + 4) / 2, { 214, 208, 200, 1 })
        Draw.round_rect(dx, dy, size, size, size / 2, { c // 65536, c // 256 % 256, c % 256, 1 })
    end
    disc(x, y, 60, c1)
    if c2 ~= nil and c2 ~= c1 then disc(x + 38, y + 34, 28, c2) end
end

-- One row: a boat's card, a dock's, a plain one or the button that pays.
local function draw_row(row: Row, on: boolean, y: number, h: number)
    local x, w = MARGIN, W - MARGIN * 2
    if row.main then
        Draw.shadow(x + 3, y + 5, w - 6, h - 5, 9, SHADE)
        if on then Draw.round_rect(x - 4, y - 4, w + 8, h + 8, 18, INK) end
        Draw.round_rect(x, y, w, h, 14, if on then TEAL else { 60, 178, 180, 1 })
        local rw = if row.right ~= nil then measure(row.right, 30, "bold") + 20 else 0
        if row.right ~= nil then text(row.right, x + w - 22, y + (h - 30) / 2, 30, "bold", WHITE, "right") end
        local cap = fit_cap(row.title, 28, w - 44 - rw)
        text(row.title, x + 22, if row.sub then y + 20 + (28 - cap) / 2 else y + (h - cap) / 2, cap, "bold", WHITE, nil, w - 44 - rw)
        if row.sub ~= nil then text(row.sub, x + 22, y + 62, 19, "plain", WHITE, nil, w - 44 - rw) end
        return
    end
    card(x, y, w, h, on)
    local item = row.item
    if item ~= nil then
        local ph = h - 16
        boat_picture(item, x + 8, y + 8, ph * 2, ph)
        local tx = x + 8 + ph * 2 + 18
        local tw = x + w - 14 - tx
        local cap = math.clamp(math.floor(24 * tw / math.max(1, measure(row.title, 24, "bold"))), 17, 24)
        local top = if row.right ~= nil then y + 18 else y + 40
        text(row.title, tx, top + (24 - cap) / 2, cap, "bold", INK, nil, tw)
        if row.sub ~= nil then text(row.sub, tx, top + 38, 19, "plain", SOFT, nil, tw) end
        if row.right ~= nil then text(row.right, tx, y + h - 46, 28, "bold", row.rc or INK, nil, tw) end
        return
    end
    local tx = x + 20
    if row.dock ~= nil then
        badge(row.dock, x + 12, y + (h - 70) / 2, 70)
        tx = x + 96
    end
    if row.c1 ~= nil then
        swatch(x + 16, y + (h - 60) / 2, row.c1, row.c2)
        tx = x + 100
    end
    local rw = 0
    if row.on then
        rw = measure("YOURS", 17, "bold") + 44
        Draw.round_rect(x + w - 14 - rw + 12, y + (h - 34) / 2, rw - 12, 34, 17, TEAL)
        text("YOURS", x + w - 14 - (rw - 12) / 2, y + (h - 17) / 2, 17, "bold", WHITE, "center")
    elseif row.right ~= nil then
        rw = measure(row.right, 25, "bold") + 18
        text(row.right, x + w - 18, y + (h - 25) / 2, 25, "bold", row.rc or INK, "right")
    end
    local tw = x + w - 18 - tx - rw
    local ink = if row.run ~= nil then INK else SOFT
    -- (a long name is set smaller before it is cut)
    local cap = math.clamp(math.floor(25 * tw / math.max(1, measure(row.title, 25, "bold"))), 17, 25)
    if row.sub ~= nil then
        text(row.title, tx, y + 20 + (25 - cap) / 2, cap, "bold", ink, nil, tw)
        text(row.sub, tx, y + 58, 19, "plain", SOFT, nil, tw)
    else
        text(row.title, tx, y + (h - cap) / 2, cap, "bold", ink, nil, tw)
    end
end

-- What a row shows, in words: as long as that is the same it is not laid out again.
local function row_key(row: Row?, on: boolean): string
    if row == nil then return "" end
    local pic = ""
    if row.item ~= nil then
        local p = Draw.picture(SHEETS[if row.item.pic > 16 then 2 else 1])
        pic = row.item.id .. (if p ~= nil then tostring(p.key) else "-")
    end
    local rc = row.rc
    return table.concat({ row.title, row.sub or "-", row.right or "-", if rc ~= nil then table.concat(rc, ",") else "-", tostring(row.c1), tostring(row.c2),
        tostring(row.on == true), tostring(row.main == true), tostring(row.dock), tostring(row.run ~= nil), tostring(on), pic }, "\1")
end

-- The bands of the page now: { y0, y1, fn, what it shows }
local function bands(): { { any } }
    local out: { { any } } = {}
    local rows = rows_of(P.tab)
    local n = #rows
    local tab = P.tab
    local page = now_page()
    local hero = if page ~= nil then page.item else nil
    local help = if page ~= nil and page.help ~= nil then page.help() else nil
    local top = if hero ~= nil then TABS_Y1 + HERO_H elseif help ~= nil then TABS_Y1 + HELP_H else TABS_Y1
    local rh = if n > 0 and rows[1].item ~= nil then CARD_H else ROW_H
    local shown = math.floor((FOOT_Y0 - top) / rh)
    local sel = if page ~= nil then page.sel else P.sel[tab]
    local first = if page ~= nil then page.first else P.first[tab]
    sel = math.clamp(sel, 1, math.max(1, n))
    first = math.clamp(first, 1, math.max(1, n - shown + 1))
    if sel < first then first = sel end
    if sel > first + shown - 1 then first = sel - shown + 1 end
    if page ~= nil then page.sel, page.first = sel, first else P.sel[tab], P.first[tab] = sel, first end

    local total = if said.left > 0 then nil else cash.total()
    -- the header: the sea at dusk, the name, the player's money or the last answer
    table.insert(out, { 0, HEAD_Y1, function()
        Draw.rect(0, 0, W, HEAD_Y1, INK)
        local a = Draw.picture(ART)
        if a ~= nil then Draw.image(a, 0, 0, W, HEAD_Y1, WHITE, { 1 / 1024, 1 / 512, 689 / 1024, 193 / 512 }) end
        text("MARINA", MARGIN, 56, 40, "bold", WHITE, nil, W - MARGIN * 2)
        if said.left > 0 then
            Draw.rect(0, 112, W, HEAD_Y1 - 112, { 11, 27, 51, 0.82 })
            text(said.text, MARGIN, 131, fit_cap(said.text, 22, W - MARGIN * 2, "plain"), "plain", if said.good then GOOD else BAD, nil, W - MARGIN * 2)
        else
            text(if total ~= nil then core.money(total) .. " to spend" else "Boats and docks of Leonida", MARGIN, 124, 21, "plain", SAND, nil, W - MARGIN * 2)
        end
        Draw.rect(0, HEAD_Y1 - 4, W, 4, CORAL)
    end, "head" .. (if said.left > 0 then said.text .. tostring(said.good) else tostring(total)) })
    -- the tabs, or the open page's name
    table.insert(out, { HEAD_Y1, TABS_Y1, function()
        paper(HEAD_Y1, TABS_Y1)
        if page ~= nil then
            Draw.shape("chevron_left", MARGIN, HEAD_Y1 + 25, 18, 30, TEAL)
            text(page.title, MARGIN + 34, HEAD_Y1 + 27, 27, "bold", INK, nil, W - MARGIN * 2 - 34)
            return
        end
        local third = (W - MARGIN * 2) / #TABS
        for i, name in ipairs(TABS) do
            local x = MARGIN + third * (i - 1)
            if i == tab then Draw.round_rect(x + 4, HEAD_Y1 + 14, third - 8, 52, 26, INK) end
            text(name, x + third / 2, HEAD_Y1 + 30, 21, "bold", if i == tab then WHITE else SOFT, "center")
        end
    end, if page ~= nil then "page" .. page.title else "tabs" .. tab })
    -- a boat's own page: the picture, what it is and what they say about it
    if hero ~= nil and page ~= nil then
        table.insert(out, { TABS_Y1, top, function()
            paper(TABS_Y1, top)
            local w = W - MARGIN * 2
            card(MARGIN, TABS_Y1 + 2, w, HERO_H - 18, false)
            boat_picture(hero, MARGIN + 8, TABS_Y1 + 10, w - 16, (w - 16) / 2)
            local y = TABS_Y1 + 10 + (w - 16) / 2 + 18
            local kw = measure(hero.kind, 18, "bold") + 28
            Draw.round_rect(MARGIN + 18, y, kw, 34, 17, SAND)
            text(hero.kind, MARGIN + 18 + kw / 2, y + 8, 18, "bold", INK, "center")
            text(if hero.small then "Two fit at a dock" else "Takes a whole dock", MARGIN + w - 18, y + 8, 18, "plain", SOFT, "right")
            for i, s in ipairs(lines(hero.words, 19, "plain", w - 36)) do
                text(s, MARGIN + 18, y + 18 + i * 26, 19, "plain", SOFT, nil, w - 36)
            end
        end, "hero" .. row_key({ title = "", item = hero } :: any, false) })
    end
    -- what this page is for, or what is on the boat to look at
    if help ~= nil and hero == nil then
        table.insert(out, { TABS_Y1, top, function()
            paper(TABS_Y1, top)
            local x, w = MARGIN, W - MARGIN * 2
            Draw.round_rect(x, TABS_Y1 + 2, w, HELP_H - 10, 14, INK)
            text(help, x + 20, TABS_Y1 + 21, 19, "plain", WHITE, nil, w - 40)
        end, "help" .. help })
    end
    -- the rows
    for k = 1, shown do
        local i = first + k - 1
        local y0 = top + (k - 1) * rh
        local y1 = if k == shown then FOOT_Y0 else y0 + rh
        local row = rows[i]
        table.insert(out, { y0, y1, function()
            paper(y0, y1)
            if row ~= nil then
                draw_row(row, i == sel, y0 + 7, rh - 16)
            elseif k == 1 then
                text(EMPTY[tab], W / 2, y0 + 44, 22, "plain", SOFT, "center")
            end
        end, string.format("row %d %d %d %d ", y0, y1, k, if n == 0 then tab else 0) .. row_key(row, i == sel) })
    end
    -- the footer
    local tabs_k, back_k, ok_k = keys_text()
    local keys = if page ~= nil and page.browse ~= nil and page.list == nil then ok_k .. "  Buy it    " .. back_k .. "  Back, nothing paid"
        elseif page ~= nil then ok_k .. "  Select    " .. back_k .. "  Back" else ok_k .. "  Select    " .. tabs_k .. "  Pages    " .. back_k .. "  Close"
    local count = if n > shown then string.format("%d / %d", sel, n) else ""
    table.insert(out, { FOOT_Y0, H, function()
        Draw.rect(0, FOOT_Y0, W, H - FOOT_Y0, INK)
        text(keys, MARGIN, FOOT_Y0 + 27, 17, "plain", SAND, nil, W - MARGIN * 2 - (if count ~= "" then 80 else 0))
        if count ~= "" then text(count, W - MARGIN, FOOT_Y0 + 27, 17, "plain", SAND, "right") end
    end, "foot" .. keys .. count })
    return out
end

-- A piece as the sprite call takes it: middle, size (0..1 of the surface), colour 0..255.
local function to_call(p: { any }): { any }?
    local key = p[10]
    if type(key) ~= "string" or key == "" then return nil end
    local nw, nh = p[4] / W, p[5] / H
    return { key, p[11], p[2] / W + nw / 2, p[3] / H + nh / 2, nw, nh, math.rad(p[16] or 0),
        math.floor(p[6] + 0.5), math.floor(p[7] + 0.5), math.floor(p[8] + 0.5), math.floor(p[9] * 255 + 0.5),
        p[12], p[13], p[14], p[15] }
end

-- The pictures every band stands on: the kit's and the page's own paper.
local function ground(): string
    local a = Draw.picture(ART)
    return tostring(Draw.state.atlas_key) .. (if a ~= nil then tostring(a.key) else "-")
end

-- A band's pieces, ready to paint, and whether a picture of it is not there yet. What was laid out
-- for the same words is used again: moving one row down lays out two rows, not the whole page.
local function lay(i: number, b: { any }): ({ any }, boolean)
    local key = ground() .. b[4]
    local was = S.kept[i]
    if was ~= nil and was.key == key then return was.calls, false end
    local calls: { any } = {}
    local missing = false
    for _, p in ipairs(capture(b[1], b[2], b[3])) do
        local c = to_call(p)
        if c ~= nil then table.insert(calls, c) else missing = true end
    end
    S.kept[i] = if missing then nil else { key = key, calls = calls }
    S.lays += 1
    return calls, missing
end

-- A new page is laid out over a few frames, some bands in each; then it is painted. True: all laid out.
local function laid_out(): boolean
    S.tries += 1
    local fresh, on = 0, ground()
    for i, b in ipairs(bands()) do
        local was = S.kept[i]
        if was == nil or was.key ~= on .. b[4] then
            if fresh >= LAY and S.tries < LAY_FRAMES then return false end
            lay(i, b)
            fresh += 1
        end
    end
    S.tries = 0
    return true
end

-- Lays the page out and queues the bands that look different from what is on the surface.
-- A batch is { calls, bands = { { band, look } } }: a band counts as painted (S.painted)
-- only once its batch has been painted in all its frames.
local function repaint(all: boolean)
    S.dirty = false
    S.missing = false
    -- what still waits is replaced by the newest look; a batch already part-painted leaves
    -- its bands unknown, so they are painted again whatever they show now
    local head = S.queue[1]
    if head ~= nil and S.at > 0 then
        for _, b in ipairs(head.bands) do S.painted[b[1]] = "" end
    end
    S.queue, S.at = {}, 0
    if all then
        S.painted = {}
        S.since_full, S.retry = 0, 0
    end
    local whole = next(S.painted) == nil
    local t_lay = if S.lay_ms < 0 then clock_ms() else 0
    local list = bands()
    local batch: { [string]: any } = { calls = {}, bands = {} }
    local queued, parts = 0, 0
    for i, b in ipairs(list) do
        local calls, missing = lay(i, b)
        -- a band with a picture the game has not got yet is painted again later
        local sig = if missing then "" else b[4]
        if missing then S.missing = true end
        if all or missing or S.painted[i] ~= sig then
            if #batch.calls > 0 and #batch.calls + #calls > BATCH then
                table.insert(S.queue, batch)
                batch = { calls = {}, bands = {} }
                parts += 1
            end
            -- (a band of more than a frame's pieces goes on in the next batch: nothing is left out)
            if #calls > BATCH then S.painted[i] = "" end
            for _, c in ipairs(calls) do
                if #batch.calls >= BATCH then
                    table.insert(S.queue, batch)
                    batch = { calls = {}, bands = {} }
                    parts += 1
                end
                table.insert(batch.calls, c)
            end
            table.insert(batch.bands, { i, sig })
            queued += #calls
        end
    end
    if #batch.bands > 0 then
        batch.whole = whole
        table.insert(S.queue, batch)
        parts += 1
    end
    S.pieces_total = queued
    S.laid = 0
    for _, b in ipairs(list) do S.laid += 1 end
    if S.lay_ms < 0 then
        -- (the first layout of an open: a picture the game has not got yet is loaded now)
        S.lay_ms = math.max(0, math.floor(clock_ms() - t_lay + 0.5))
        log(string.format("painting the page: %d pieces in %d parts (laid out in %d ms, %d ms after opening)",
            queued, parts, S.lay_ms, since_open()))
    end
end

-- For the tests: the page laid out afresh, what waits to be painted, the most of one frame.
M._look_in = function(): ({ { any } }, { any }, number)
    local out = {}
    for i, b in ipairs(bands()) do
        local calls = {}
        for _, p in ipairs(capture(b[1], b[2], b[3])) do table.insert(calls, to_call(p) or false) end
        out[i] = calls
    end
    return out, S.queue, BATCH
end

function P._again() S.painted, S.queue, S.at, S.dirty, S.since_full = {}, {}, 0, true, 0 end
function P._cold() P._again() S.kept, S.tries = {}, 0 end

-- One frame's painting: the batch at the head of the queue, into the surface.
local function paint_frame()
    local okf, f = pcall(vise.native.call, NAT.frame, "->i32")
    if okf and type(f) == "number" and f > 0 then
        if f == S.frame then return end -- a second tick in the same frame
        S.frame = f
        -- a surface just put on the phone is given a frame or two before anything is drawn
        if S.bound_frame >= 0 and f < S.bound_frame + WAIT_FRAMES then return end
    end
    local batch = S.queue[1]
    if batch == nil then return end
    if not try(NAT.render_id, "i32->", S.rt) then return end
    local N = vise.native.call
    local bad = 0
    for _, c in ipairs(batch.calls) do
        local ok = pcall(N, NAT.sprite, SPRITE_SIG, c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8], c[9], c[10],
            c[11], c[12], c[13], c[14], c[15])
        if not ok then bad += 1 end
    end
    try(NAT.render_id, "i32->", 0)
    if bad > 0 then core.log_once("phone sprite", "phone: " .. bad .. " pieces were refused by the game") end
    S.at += 1
    if S.at >= REPEAT then
        S.at = 0
        table.remove(S.queue, 1)
        for _, b in ipairs(batch.bands) do S.painted[b[1]] = b[2] end
        if #S.queue == 0 and batch.whole == true then S.fulls += 1 end
        if #S.queue == 0 and not S.first_done then
            S.first_done = true
            S.t_first = since_open()
            local fr = game_frame()
            S.f_first = if fr >= 0 and S.f0 >= 0 then fr - S.f0 else -1
            log(string.format("the page is on the phone's screen (%d ms, %d frames after opening)", S.t_first,
                S.f_first))
        end
    end
end

-- Offline preview: the whole page in a phone shape in the middle of the screen.
local function preview_frame()
    local st: any = Draw.state
    if st.backend ~= "record" then return end
    local sh = Draw.height() * 0.86
    local sc = sh / H
    local sw = W * sc
    local x0, y0 = (Draw.width() - sw) / 2, (Draw.height() - sh) / 2
    Draw.rect(x0 - 22, y0 - 40, sw + 44, sh + 80, { 20, 20, 22, 1 })
    for _, b in ipairs(bands()) do
        for _, p in ipairs(capture(b[1], b[2], b[3])) do
            local q = table.clone(p)
            q[2], q[3], q[4], q[5] = x0 + p[2] * sc, y0 + p[3] * sc, p[4] * sc, p[5] * sc
            table.insert(st.record, q)
        end
    end
end

-- ---------------------------------------------------------------------------
-- The surface on the phone
-- ---------------------------------------------------------------------------
local function surface_on(phone: string): boolean
    if S.rt < 0 then
        local ok, id = try(NAT.allocate, "i32,i32,i32,b->i32", RT_W, RT_H, 28, false)
        if not ok or type(id) ~= "number" or id < 0 then
            log("the game gave no surface for the phone's screen (" .. tostring(id) .. ")")
            return false
        end
        S.rt = id
    end
    if S.phone ~= phone then
        local ok, was = try(NAT.entity_rt, "h,i32->i32", phone, 0)
        S.was = if ok and type(was) == "number" and was ~= S.rt then was else -1
        try(NAT.put_on, "h,i32,i32->i32", phone, 0, S.rt)
        S.phone = phone
        S.painted, S.queue, S.at, S.dirty = {}, {}, 0, true
        S.bound_frame = game_frame()
        S.t_surface = since_open()
        log(string.format("on the phone's screen (surface %d, the phone's own %d), %d ms after opening", S.rt,
            S.was, S.t_surface))
    end
    return true
end

local function surface_off()
    if S.rt < 0 then return end
    if S.was > 0 and S.phone ~= nil and core.valid(S.phone) then
        try(NAT.put_on, "h,i32,i32->i32", S.phone, 0, S.was)
    end
    try(NAT.deallocate, "i32->", S.rt)
    S.rt, S.was, S.phone = -1, -1, nil
    S.painted, S.queue, S.at, S.kept = {}, {}, 0, {}
end

-- ---------------------------------------------------------------------------
-- The app as a kit screen (the kit reads the buttons and holds the game's gameplay ones)
-- ---------------------------------------------------------------------------
local function hold_buttons()
    for _, h in ipairs(HOLD) do
        pcall(vise.native.call, NAT.disable, "i32,u32,b->", 0, h, false)
    end
end

local function wheel(list: { number }): boolean
    for _, h in ipairs(list) do
        local ok, v = pcall(vise.native.call, NAT.just, "i32,u32->b", 0, h)
        if ok and v == true then return true end
    end
    return false
end

-- A new open: its clock and its log line start again.
local function open_reset()
    S.age, S.next_full, S.bound_frame = 0, 0, -1
    S.t0, S.f0 = clock_ms(), game_frame()
    S.t_surface, S.t_first, S.f_first, S.lay_ms = -1, -1, -1, -1
    S.fulls, S.check_i, S.seen, S.put_again, S.told = 0, 1, {}, 0, false
end

-- Does the phone still show our surface? Asked at CHECKS seconds after opening; if it
-- shows another, ours is put on it again (at most PUT_AGAIN times) and all painted again.
local function check_screen()
    if S.check_i > #CHECKS or S.age < CHECKS[S.check_i] then return end
    S.check_i += 1
    if S.phone == nil or S.rt < 0 then return end
    local ok, id = try(NAT.entity_rt, "h,i32->i32", S.phone, 0)
    local shown = if ok and type(id) == "number" then id else -1
    table.insert(S.seen, tostring(shown))
    if shown >= 0 and shown ~= S.rt and S.put_again < PUT_AGAIN then
        S.put_again += 1
        try(NAT.put_on, "h,i32,i32->i32", S.phone, 0, S.rt)
        S.painted, S.dirty = {}, true
        log(string.format("the phone showed surface %d, not ours (%d), %.2f s after opening: ours put on again",
            shown, S.rt, S.age))
    end
end

-- The open's one line: how long each step took (ms after opening), how often the whole
-- page was painted in the first SETTLE seconds, what the phone showed at each check.
local function tell(why: string)
    if S.told then return end
    S.told = true
    log(string.format("open %s: surface %d ms, laid out in %d ms, first page %d ms (%d frames), " ..
        "whole page painted %d times, the phone showed %s (ours %d), put on again %d",
        why, S.t_surface, S.lay_ms, S.t_first, S.f_first, S.fulls,
        if #S.seen > 0 then table.concat(S.seen, "/") else "-", S.rt, S.put_again))
end

function P._opened(self: any)
    self.is_open = true
    S.since_full, S.first_done, S.dirty, S.device, S.retry = 0, false, true, Input.device(), 0
    log("opened")
end

function P._closed(self: any)
    self.is_open = false
    paint.cancel()
    tell("closed early")
    surface_off()
    S.linger = 0.5
    log("closed (" .. (if S.why ~= "" then S.why else "closed") .. ")")
    S.why = ""
end

local function step(d: number)
    local n = #rows_of(P.tab)
    local page = now_page()
    local was = if page ~= nil then page.sel else P.sel[P.tab]
    local to = math.clamp(was + d, 1, math.max(1, n))
    if page ~= nil then page.sel = to else P.sel[P.tab] = to end
    if to ~= was then S.dirty = true end
end

local function pick()
    local page = now_page()
    local row = rows_of(P.tab)[if page ~= nil then page.sel else P.sel[P.tab]]
    if row ~= nil and row.run ~= nil then row.run() end
end

function P.update(self: any, dt: number): boolean
    if not M._preview then
        local ped = core.player_ped()
        if ped == nil or not (phone_out(ped) or (S.odd and (not S.odd_task or task_up(ped)) and find_phone(ped) ~= nil)) then
            S.why = "the phone was put away"
            return false
        end
        local phone = S.phone
        if phone == nil or not core.valid(phone) then
            phone = find_phone(ped)
            if phone == nil then
                S.why = "the phone is not in a hand"
                return false
            end
        end
        if not surface_on(phone :: string) then
            S.why = "no surface"
            return false
        end
        S.age += dt
        check_screen()
        if S.age >= SETTLE then tell("settled") end
        -- the mouse wheel, read before the buttons are held
        if wheel(WHEEL_UP) then step(-1) end
        if wheel(WHEEL_DOWN) then step(1) end
        hold_buttons()
    end
    -- what is tried on comes off again when its page is left, whichever way
    local top = now_page()
    if paint.trial() ~= nil and (top == nil or top.browse == nil) then paint.cancel() end
    if paint.watch() then S.dirty = true end
    if top ~= nil and top.browse ~= nil then
        browse(top.browse, (top.list or top).sel, dt)
        if top.list ~= nil then ask_over(top.browse) end
    end
    if Input.pressed("back") then
        if #pages == 0 then
            S.why = "back"
            return false
        end
        table.remove(pages)
        S.dirty = true
    end
    if said.left > 0 then
        said.left -= dt
        if said.left <= 0 then S.dirty = true end
    end
    -- (not in the first moments: the press that opened the app)
    if S.age > 0.4 and Input.pressed("accept") then pick() end
    if #pages == 0 and (Input.pressed("tab_left") or Input.pressed("left")) then
        self.tab = (self.tab - 2) % #TABS + 1
        S.dirty = true
    end
    if #pages == 0 and (Input.pressed("tab_right") or Input.pressed("right")) then
        self.tab = self.tab % #TABS + 1
        S.dirty = true
    end
    if Input.pressed("up") then step(-1) end
    if Input.pressed("down") then step(1) end
    if Input.device() ~= S.device then
        S.device = Input.device()
        S.dirty = true -- the footer names the buttons
    end
    S.since_full += dt
    S.dirty = S.dirty or S.epoch ~= garage.epoch
    if S.epoch ~= garage.epoch then
        S.epoch = garage.epoch -- another save came in: what the open pages speak of is gone
        pages = {}
    end
    return true
end

function P.draw(self: any, _on_top: boolean?)
    if M._preview then
        preview_frame()
        return
    end
    if S.rt < 0 then return end
    if S.since_full >= REFRESH then
        repaint(true)
    elseif S.dirty then
        if laid_out() then repaint(false) end
    elseif S.age < SETTLE and #S.queue == 0 and S.age >= S.next_full then
        -- the first seconds: the whole page again and again, should a paint not have taken
        S.next_full = S.age + SETTLE_EVERY
        repaint(true)
    elseif S.missing and #S.queue == 0 and S.since_full >= S.retry then
        -- a picture was not there yet: looked at again once a second
        S.retry = S.since_full + 1
        repaint(false)
    end
    paint_frame()
end

-- ---------------------------------------------------------------------------
-- For app.luau
-- ---------------------------------------------------------------------------

function M.is_open(): boolean
    return P.is_open
end

-- While the phone is out and the app is closed, its first page is already painted on a surface of
-- its own, so a tap on the tile shows the page at once and not a blank or old picture.
local ready_at = 0 -- seconds until the phone is looked for again
-- With both mods on the phone there is one surface only: the game gives both the same one (12-17:
-- what one app painted ahead came up in the other). So one of them has it at a time. The one that
-- opens takes it over, and painted ahead is then only an empty page, which does for both.
local OTHER = "hangar.screen"
local function other(what: string): any
    local ex = (vise :: any).exports
    if ex == nil or ex.has == nil or not ex.has(OTHER) then return nil end
    local ok, a, b = pcall(ex.call, OTHER, what)
    if not ok then return nil end
    return if type(a) == "boolean" and b ~= nil then b else a
end

-- Asked by the other app. "state": open, ready or none. "give": it opens, the surface is its own now.
function M.screen(what: string): any
    if what ~= "give" then return if P.is_open then "open" elseif S.rt >= 0 then "ready" else "none" end
    if P.is_open then
        S.why = "the other app was opened"
        pcall(UI.unfocus, P)
    end
    local id = S.rt
    S.rt, S.was, S.phone = -1, -1, nil
    S.painted, S.queue, S.at, S.kept, S.coats = {}, {}, 0, {}, 0
    ready_at = 1
    return id
end

local function blank_page()
    local calls = {}
    for _, q in ipairs(capture(0, H, function()
        Draw.rect(0, 0, W, H, { 238, 242, 247, 1 })
        Draw.rect(0, 0, W, HEAD_Y1, INK)
    end)) do
        local c = to_call(q)
        if c ~= nil then table.insert(calls, c) end
    end
    S.queue, S.at, S.painted = { { calls = calls, bands = {} } }, 0, {}
end

local function get_ready(dt: number)
    ready_at -= dt
    if ready_at <= 0 then
        ready_at = 0.3
        local ped = core.player_ped()
        if ped == nil or not M.ready() or not phone_out(ped) then
            surface_off()
            return
        end
        if S.rt < 0 then
            local theirs = other("state")
            if theirs == "open" or theirs == "ready" then return end
            local ok, id = try(NAT.allocate, "i32,i32,i32,b->i32", RT_W, RT_H, 28, false)
            if not ok or type(id) ~= "number" or id < 0 then
                ready_at = 5
                return
            end
            S.rt, S.bound_frame, S.lay_ms, S.first_done = id, -1, 0, true
            S.painted, S.queue, S.at, S.dirty, S.since_full = {}, {}, 0, true, 0
            S.coats = 0
            pages = {}
        end
    end
    if S.rt < 0 then return end
    if other("state") ~= nil then
        if S.coats == 0 then
            S.coats = 1
            blank_page()
        end
        if #S.queue > 0 then paint_frame() end
        return
    end
    S.since_full += dt
    -- painted twice, then left alone: nobody sees it yet, and opening looks for what has changed since
    if #S.queue == 0 then
        if S.coats < 2 and (S.coats == 0 or S.since_full >= REFRESH) then
            if laid_out() then
                S.coats += 1
                repaint(true)
            end
        elseif S.missing and S.since_full >= REFRESH then
            S.since_full = 0
            repaint(false)
        end
    end
    if #S.queue > 0 then paint_frame() end
end

-- Opens the app on the phone's screen if the phone is out and in a hand; false otherwise
-- (nothing opens then).
function M.open(): boolean
    if P.is_open then return true end
    open_reset()
    if not M._preview then
        local ped = core.player_ped()
        if ped == nil then return false end
        -- (the tile was tapped, so the phone is out; on 12-17 the game's own two answers said it was not)
        local out, phone = phone_out(ped), find_phone(ped)
        S.odd = not out
        S.odd_task = S.odd and task_up(ped)
        if not out then
            local _, task = try("PED::IS_PED_RUNNING_MOBILE_PHONE_TASK", "h,b->b", ped, false)
            local _, up = try("MOBILE::_GET_MOBILE_PHONE_STATE_FOR_PED", "h->i32", ped)
            log(string.format("the game says it is not out (task %s, also then %s, state %s), in a hand: %s, in a vehicle: %s", tostring(task), tostring(S.odd_task), tostring(up),
                tostring(phone ~= nil), tostring(base.using(ped) ~= nil)))
        end
        if phone == nil then
            log("the phone is not in a hand (in a vehicle?): not opened")
            return false
        end
        if S.rt < 0 then
            local id = other("give")
            if type(id) == "number" and id >= 0 then S.rt = id end
        elseif S.coats == 0 or other("state") ~= nil then
            S.painted = {}
        end
        if not surface_on(phone) then return false end
    end
    pages, said.left = {}, 0
    UI.focus(P)
    return true
end

-- Every tick (after the kit's): the buttons stay held a moment after closing, so the
-- closing press does not reach the phone behind.
function M.tick(dt: number)
    if S.linger > 0 and not P.is_open then
        S.linger -= dt
        if not M._preview then hold_buttons() end
    end
    if not P.is_open and not M._preview and S.linger <= 0 then
        local ok, err = pcall(get_ready, dt)
        if not ok then
            core.log_once("phone ready", "phone: not painted ahead: " .. tostring(err))
            ready_at = 60
        end
    end
end

function M.close()
    if P.is_open then
        S.why = "the mod stopped"
        pcall(UI.unfocus, P)
    end
    paint.cancel()
    surface_off()
end

function M.state(): { [string]: any }
    local page = now_page()
    local row = rows_of(P.tab)[if page ~= nil then page.sel else P.sel[P.tab]]
    return { open = P.is_open, tab = P.tab, sel = if page ~= nil then page.sel else P.sel[P.tab], depth = #pages, title = if page ~= nil then page.title else "",
        said = said.text, rows = #rows_of(P.tab), rt = S.rt, help = if page ~= nil and page.help ~= nil then page.help() else nil,
        row = if row ~= nil then { title = row.title, sub = row.sub, right = row.right, on = row.on == true } else nil,
        painting = #S.queue, painted = S.first_done, missing = S.missing, bands = S.laid, pieces = S.pieces_total,
        fulls = S.fulls, lays = S.lays, age = S.age, put_again = S.put_again, told = S.told }
end

M._screen = P
M._W, M._H = W, H

return M
