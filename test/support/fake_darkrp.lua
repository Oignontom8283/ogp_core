-- A fake DarkRP for the tests of the link with it. It follows the real DarkRP 2.7.0 code that was read, not memory:
--   modules/money/sv_money.lua   addMoney: floors the amount, calls the hook "playerWalletChanged"(ply, amount, oldMoney)
--                                BEFORE the change (a number returned replaces the new total), then setDarkRPVar("money")
--   base/sv_entityvars.lua       setDarkRPVar calls hook "DarkRPVarChanged"(ply, var, old, new) BEFORE storing the value
--   base/sv_util.lua             DarkRP.notify(ply, msgtype, len, msg)
-- Anything the link uses must exist here under the same name; if DarkRP changes, change this file and the link together.

local Fake = {}

local STARTING_MONEY = 500

function Fake.player(p, world, getEnv)
    p.darkvars = { money = STARTING_MONEY }

    local function hooks() return getEnv().hook end

    function p:getDarkRPVar(var) return self.darkvars[var] end

    function p:setDarkRPVar(var, value)
        hooks().Run("DarkRPVarChanged", self, var, self.darkvars[var], value)
        self.darkvars[var] = value
    end

    function p:addMoney(amount)
        amount = tonumber(amount)
        amount = amount and amount == amount and math.floor(amount)
        if not amount then return false end
        local old = self:getDarkRPVar("money")
        local total = old + amount
        total = hooks().Run("playerWalletChanged", self, amount, old) or total
        self:setDarkRPVar("money", total)
    end

    function p:canAfford(amount) return self:getDarkRPVar("money") >= amount end
end

function Fake.env(env, world)
    env.DarkRP = {
        notify = function(ply, msgtype, len, msg)
            world.notices[#world.notices + 1] = { ply = ply, type = msgtype, length = len, text = msg }
        end,
        formatMoney = function(n)
            local digits = tostring(math.floor(math.abs(n)))
            digits = digits:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
            return (n < 0 and "-" or "") .. "$" .. digits
        end,
    }
end

return Fake
