-- Jobs, on both sides. The server owns them (sv_jobs.lua); clients get a read-only copy of what anyone may see of them
-- (name, description, color, models, salary, limit, category, the fields addons declared) to draw menus and the HUD.
--
--   OGP.Jobs.Get("police")        -- { id, name, description, color, models, weapons, salary, max, category, requires,
--                                 --   default, order, team, extensions = { my_addon = { ... } } } or nil
--   OGP.Jobs.GetAll()             -- every job, in the order of the menu
--   OGP.Jobs.GetField("police", "my_addon.vote")
--   OGP.Jobs.Of(ply)              -- the job id of a player entity, on either side
--   OGP.Jobs.Count("police")      -- how many players have it

OGP.Jobs = OGP.Jobs or {}
local Jobs = OGP.Jobs

Jobs.NETWORK_KEY = "OGP.Job"
Jobs._list = Jobs._list or {}   -- id -> definition (what this side knows)
Jobs._order = Jobs._order or {} -- ids in menu order

function Jobs.Get(id)
    return Jobs._list[id]
end

function Jobs.GetAll()
    local out = {}
    for _, id in ipairs(Jobs._order) do
        if Jobs._list[id] then out[#out + 1] = Jobs._list[id] end
    end
    return out
end

-- The value of a field of a job: a core field ("salary") or one an addon declared ("my_addon.vote").
function Jobs.GetField(id, key)
    local def = Jobs._list[id]
    if not def then return nil end
    local addon, field = string.match(key, "^([%w_]+)%.([%w_.]+)$")
    if not addon then return def[key] end
    local block = def.extensions and def.extensions[addon]
    return block and block[field]
end

function Jobs.Of(ply)
    if not IsValid(ply) or not ply.GetNW2String then return nil end
    local id = ply:GetNW2String(Jobs.NETWORK_KEY, "")
    if id == "" then return nil end
    return id
end

function Jobs.Count(id)
    local n = 0
    for _, ply in ipairs(player.GetAll()) do
        if Jobs.Of(ply) == id then n = n + 1 end
    end
    return n
end

-- Sorts ids by the jobs' order, then by name.
function Jobs._Sort()
    table.sort(Jobs._order, function(a, b)
        local x, y = Jobs._list[a], Jobs._list[b]
        if x.order ~= y.order then return x.order < y.order end
        return x.name < y.name
    end)
end

-- Gives each job its team of the game (the scoreboard and team.GetName / team.GetColor show the job).
function Jobs._SetUpTeams()
    if not team or not team.SetUp then return end
    for _, def in pairs(Jobs._list) do
        local c = def.color or {}
        team.SetUp(def.team, def.name, Color(c.r or 255, c.g or 255, c.b or 255, 255))
    end
end
