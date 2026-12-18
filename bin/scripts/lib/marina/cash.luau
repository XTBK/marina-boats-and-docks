--!strict
-- Boats & Planes: the player's money. Wallet first, then the bank.

local core = require("marina/core")

local M = {}

local WALLET, BANK = 0x96F2DE61, 0x545AA73A

-- The balance after adding d (0 only reads). The game answers -1 for a pot that holds nothing
-- yet (no cash on him): nil here, and counted as 0 below.
local function add(bucket: number, d: number): number?
    local ok, v = core.try("VISE::_ADD_CASH", "u32,i64->i64", bucket, d)
    local n = if ok then tonumber(v) else nil
    return if n ~= nil and n >= 0 then n else nil
end

function M.total(): number?
    local w, b = add(WALLET, 0), add(BANK, 0)
    if w == nil and b == nil then return nil end
    return (w or 0) + (b or 0)
end

-- Takes d out of a pot that holds `had`. Emptied to the last dollar it may answer as a pot that holds
-- nothing yet: that is a yes too. Whatever went out without the whole being taken is put back.
local function less(bucket: number, had: number, d: number): boolean
    if add(bucket, -d) == had - d then return true end
    local now = add(bucket, 0)
    if now == nil then return d == had end
    if now == had - d then return true end
    if now < had then add(bucket, had - now) end
    return false
end

-- Takes the whole price or nothing.
function M.take(price: number): boolean
    local w, b = add(WALLET, 0) or 0, add(BANK, 0) or 0
    if w + b < price then return false end
    local from_wallet = math.min(w, price)
    local from_bank = price - from_wallet
    if from_wallet > 0 and not less(WALLET, w, from_wallet) then return false end
    if from_bank > 0 and not less(BANK, b, from_bank) then
        if from_wallet > 0 then add(WALLET, from_wallet) end
        return false
    end
    return true
end

function M.give(amount: number): boolean
    return add(BANK, amount) ~= nil or add(WALLET, amount) ~= nil
end

return M
