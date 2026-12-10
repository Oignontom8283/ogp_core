-- Money: a wallet for every connected player, the same whatever holds the money underneath.
--
--   player.money.Get()                    the balance
--   player.money.Has(100)                 can they pay it?
--   player.money.Add(50, "salary")        give money              -> true, or false and a message
--   player.money.Take(30, "shop")         take money; refused if they have less
--   player.money.Set(1000, "reset")       set the balance
--   player.money.balance                  read it like a variable; assigning to it is Set
--   OGP.Money.Transfer(from, to, 20, "gift")
--
-- Under DarkRP the money is DarkRP's own (ply:addMoney, the "money" variable, its database), so everything
-- that already uses DarkRP's money keeps working. Without DarkRP, OGP keeps the balance in the player's saved data.
-- Amounts are whole numbers. Bad arguments raise an error; things that can simply not happen (not enough money, an
-- addon refused it) return false and a message.

OGP.Money = OGP.Money or {}
local Money = OGP.Money
local Objects = OGP.Objects

local DATA_KEY = "ogp_money.balance"
local JOURNAL_SIZE = 200
local DEFAULT_REASON = "unspecified"

local journal = {}
local pendingReason -- the reason of the change OGP is making right now, so the change DarkRP reports gets it

-- Which holds the money -----------------------------------------------------------------------------------------

local function underDarkRP()
    return OGP.DarkRP ~= nil and OGP.DarkRP.IsRunning()
end

-- "darkrp" or "builtin".
function Money.GetProvider()
    return underDarkRP() and "darkrp" or "builtin"
end

local function balanceOf(player)
    if underDarkRP() then return player:GetEntity():getDarkRPVar("money") or 0 end
    return player:GetData(DATA_KEY, 0)
end

-- Shows an amount the way the server does: "$1,500" under DarkRP (its currency setting), "$1500" otherwise.
function Money.Format(amount)
    if underDarkRP() and DarkRP.formatMoney then return DarkRP.formatMoney(amount) end
    return "$" .. tostring(amount)
end

-- Journal and events ----------------------------------------------------------------------------------------------

local function record(player, delta, balance, reason)
    journal[#journal + 1] = { time = os and os.time and os.time() or 0, player = player.id, delta = delta, balance = balance, reason = reason }
    if #journal > JOURNAL_SIZE then table.remove(journal, 1) end
    hook.Run("OGP.MoneyChanged", player, delta, balance, reason)
end

-- The last transactions, newest last: { time, player, delta, balance, reason }.
function Money.GetJournal(limit)
    local from = limit and math.max(1, #journal - limit + 1) or 1
    local copy = {}
    for i = from, #journal do copy[#copy + 1] = journal[i] end
    return copy
end

-- Checks ------------------------------------------------------------------------------------------------------------

local function checkAmount(amount, what)
    if type(amount) ~= "number" or amount ~= amount or amount == math.huge or amount == -math.huge or amount % 1 ~= 0 then
        error((what or "the amount") .. " must be a whole number, got " .. tostring(amount), 3)
    end
end

local function checkReason(reason)
    if reason == nil then return DEFAULT_REASON end
    if type(reason) ~= "string" or reason == "" or #reason > 64 then error("the reason must be a text of at most 64 characters", 3) end
    return reason
end

local function checkPlayer(player)
    if type(player) ~= "table" or not player.IsA or not player:IsA(OGP.Player) then
        error("expected a connected Player", 3)
    end
    if not player:IsOnline() then error("player " .. tostring(player.id) .. " has disconnected", 3) end
end

-- Changing the balance ----------------------------------------------------------------------------------------------

-- Moves the balance by `delta` (negative to take). `force` skips the veto, for undoing a change that was allowed.
local function change(player, delta, reason, force)
    if delta == 0 then return true end
    local before = balanceOf(player)
    if delta < 0 and before + delta < 0 then
        return false, string.format("not enough money (has %s, needs %s)", Money.Format(before), Money.Format(-delta))
    end

    if not force and hook.Run("OGP.MoneyChanging", player, delta, reason) == false then
        return false, "refused by an addon"
    end

    if underDarkRP() then
        pendingReason = reason
        local ok, err = pcall(player:GetEntity().addMoney, player:GetEntity(), delta)
        pendingReason = nil
        if not ok then error(err, 0) end
        -- DarkRP reports the change through DarkRPVarChanged, where it is recorded
    else
        player:SetData(DATA_KEY, before + delta)
        record(player, delta, before + delta, reason)
    end
    return true
end

-- The wallet as a section of every connected player ----------------------------------------------------------

Objects.RegisterFacet(OGP.Player, "money", function(player)
    local wallet = {}

    function wallet.Get() return balanceOf(player) end

    function wallet.Has(amount)
        checkAmount(amount)
        return balanceOf(player) >= amount
    end

    function wallet.Add(amount, reason)
        checkAmount(amount)
        if amount < 0 then error("Add gives money: use Take to take some", 2) end
        return change(player, amount, checkReason(reason))
    end

    function wallet.Take(amount, reason)
        checkAmount(amount)
        if amount < 0 then error("Take takes money: use Add to give some", 2) end
        return change(player, -amount, checkReason(reason))
    end

    function wallet.Set(amount, reason)
        checkAmount(amount)
        if amount < 0 then error("a balance can not be negative", 2) end
        return change(player, amount - balanceOf(player), checkReason(reason))
    end

    return setmetatable(wallet, {
        __index = function(_, key)
            if key == "balance" then return balanceOf(player) end
        end,
        __newindex = function(t, key, value)
            if key ~= "balance" then rawset(t, key, value) return end
            local ok, err = wallet.Set(value, "assigned")
            if not ok then error("balance " .. err, 2) end
        end,
    })
end)

-- Takes `amount` from one player and gives it to another, or does nothing: if the second step fails, the first is undone.
-- Returns true, or false and a message.
function Money.Transfer(from, to, amount, reason)
    checkPlayer(from)
    checkPlayer(to)
    checkAmount(amount)
    if amount <= 0 then error("the amount to transfer must be above zero", 2) end
    if from == to then return false, "a player can not pay themselves" end
    reason = checkReason(reason)

    local ok, err = change(from, -amount, reason)
    if not ok then return false, err end
    ok, err = change(to, amount, reason)
    if not ok then
        change(from, amount, "transfer undone", true)
        return false, err
    end
    return true
end

-- Money changed under DarkRP (by OGP or by anything else: salaries, shops, the console) ------------------------------

-- DarkRP calls this just before it stores the new value: `old` is nil the first time, when the player's money is loaded.
hook.Add("DarkRPVarChanged", "OGP.Money", function(ply, var, old, new)
    if not underDarkRP() or var ~= "money" or old == nil or new == nil or old == new then return end -- an emulation of DarkRP shows OGP's own
    local player = OGP.Players.GetByEntity(ply)
    if not player then return end
    record(player, new - old, new, pendingReason or "darkrp")
end)
