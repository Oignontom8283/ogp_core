-- Loadout: what a player is given when they spawn or change job, as a chain of steps.
--
--   OGP.Loadout.AddStep("my_addon.armor", function(player, ctx) player:SetArmor(50) end, { order = 200 })
--   OGP.Loadout.Replace("ogp_core.weapons", function(player, ctx) ... end)   -- an inventory gives the weapons its own way
--   OGP.Loadout.Remove("my_addon.armor")
--   OGP.Loadout.Give(player, { reason = "spawn" })                          -- runs the chain
--
-- Steps run by `order` (lowest first, then by id). A step that fails is reported and the next ones still run.
-- ctx is a table shared by the steps of one run: { reason = "spawn" | "job" | ..., job = <job id or nil> } plus anything
-- a step puts in it. A step returns false to stop the chain (the steps after it do not run).
-- The core brings one step, "ogp_core.weapons" (order 100): it gives the weapons listed in ctx.weapons.

OGP.Loadout = OGP.Loadout or {}
local Loadout = OGP.Loadout

local ID_PATTERN = "^[a-z][a-z0-9_]*%.[a-z0-9_.]+$"

Loadout._steps = Loadout._steps or {} -- id -> { id, run, order }

local function checkId(id)
    if type(id) ~= "string" or not string.match(id, ID_PATTERN) then
        error("loadout step id must look like '<addon>.<step>', got '" .. tostring(id) .. "'", 3)
    end
end

-- Adds a step (or replaces the one with the same id). opts.order: when it runs (100 by default).
function Loadout.AddStep(id, run, opts)
    checkId(id)
    if type(run) ~= "function" then error("a loadout step needs a function", 2) end
    opts = opts or {}
    if opts.order ~= nil and type(opts.order) ~= "number" then error("a step's order is a number", 2) end
    local old = Loadout._steps[id]
    Loadout._steps[id] = { id = id, run = run, order = opts.order or (old and old.order) or 100 }
end

-- Replaces what an existing step does, keeping its place in the chain. Returns false if there is no such step.
function Loadout.Replace(id, run)
    checkId(id)
    if type(run) ~= "function" then error("a loadout step needs a function", 2) end
    local step = Loadout._steps[id]
    if not step then return false end
    step.run = run
    return true
end

function Loadout.Remove(id)
    local had = Loadout._steps[id] ~= nil
    Loadout._steps[id] = nil
    return had
end

-- The steps in the order they run: { { id, order }, ... }.
function Loadout.List()
    local list = {}
    for _, step in pairs(Loadout._steps) do list[#list + 1] = step end
    table.sort(list, function(a, b)
        if a.order ~= b.order then return a.order < b.order end
        return a.id < b.id
    end)
    local out = {}
    for i, step in ipairs(list) do out[i] = { id = step.id, order = step.order } end
    return out
end

-- Runs the chain for a connected player. Returns the context the steps filled.
function Loadout.Give(player, ctx)
    if type(player) ~= "table" or not player.IsA or not player:IsA(OGP.Player) then error("Loadout.Give needs a connected player", 2) end
    ctx = ctx or {}
    ctx.weapons = ctx.weapons or {}
    for _, entry in ipairs(Loadout.List()) do
        local step = Loadout._steps[entry.id]
        local ok, result = pcall(step.run, player, ctx)
        if not ok then
            OGP.Log.Error("loadout step '%s' failed: %s", step.id, tostring(result))
        elseif result == false then
            break
        end
    end
    hook.Run("OGP.LoadoutGiven", player, ctx)
    return ctx
end

-- The core's step: the weapons of ctx.weapons, given directly.
Loadout.AddStep("ogp_core.weapons", function(player, ctx)
    for _, class in ipairs(ctx.weapons) do
        if type(class) == "string" and class ~= "" then player:GetEntity():Give(class) end
    end
end, { order = 100 })
