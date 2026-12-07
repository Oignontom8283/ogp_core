-- Ranks: named sets of permissions, one file each in garrysmod/data/ogp/ranks/<id>.json (edit it while the server is off, or with
-- the functions below, which write it):
--   { "format": 1, "name": "Moderator", "inherits": "helper", "immunity": 20, "color": { "r": 0, "g": 150, "b": 255 },
--     "permissions": [ "ogp_rp.admin", "ogp_core.*", "-ogp_core.touch_anything" ] }
-- "everyone" is always there: the rank of whoever has no other, and the bottom of every rank. Only its permissions change, and it
-- cannot be deleted. There is no other rank at first.
--
--   OGP.Ranks.Create(id, { name, inherits, immunity, color, permissions })   Edit(id, changes)   Delete(id)
--   OGP.Ranks.Allow(id, permission)   Refuse(id, permission)   Unset(id, permission)
--   OGP.Ranks.Get(id)   GetAll()   Chain(id) -- the rank, the ranks it inherits from, then "everyone"
--   OGP.Ranks.Reload()  -- after an edit by hand
-- Each change returns true, or false and why.

OGP.Ranks = OGP.Ranks or {}
local Ranks = OGP.Ranks

Ranks.EVERYONE = "everyone"
local FORMAT = 1
local FOLDER = "ogp/ranks/"
local ID_PATTERN = "^[a-z][a-z0-9_]*$"
local ENTRY_PATTERN = "^%-?[%w_%.%*]+$"

Ranks._list = Ranks._list or {}

local function copy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for k, v in pairs(value) do out[k] = copy(v) end
    return out
end

local function isWhole(v) return type(v) == "number" and v % 1 == 0 end

-- Checks a rank and fills its defaults. Returns it, or nil and why.
local function validate(id, def)
    if type(def) ~= "table" then return nil, "a rank is a table of fields" end
    local out = { id = id }
    out.name = def.name == nil and id or def.name
    if type(out.name) ~= "string" or out.name == "" then return nil, "'name' must be a text" end
    if def.inherits ~= nil and (type(def.inherits) ~= "string" or not string.match(def.inherits, ID_PATTERN)) then return nil, "'inherits' must be a rank id" end
    out.inherits = def.inherits ~= Ranks.EVERYONE and def.inherits or nil
    out.immunity = def.immunity == nil and 0 or def.immunity
    if not isWhole(out.immunity) or out.immunity < 0 then return nil, "'immunity' must be a whole number, 0 or more" end
    if def.color ~= nil then
        local c = def.color
        if type(c) ~= "table" or not isWhole(c.r) or not isWhole(c.g) or not isWhole(c.b) then return nil, "'color' must be { r, g, b }" end
        out.color = { r = c.r, g = c.g, b = c.b }
    end
    out.permissions = {}
    for _, entry in ipairs(def.permissions or {}) do
        if type(entry) ~= "string" or not string.match(entry, ENTRY_PATTERN) then return nil, "invalid permission '" .. tostring(entry) .. "'" end
        out.permissions[#out.permissions + 1] = entry
    end
    if id == Ranks.EVERYONE then out.name, out.inherits, out.immunity = "Everyone", nil, 0 end
    return out
end

local function fileOf(id) return FOLDER .. id .. ".json" end

local function save(rank)
    local data = { format = FORMAT, name = rank.name, inherits = rank.inherits, immunity = rank.immunity, color = rank.color, permissions = rank.permissions }
    if rank.id == Ranks.EVERYONE then data = { format = FORMAT, permissions = rank.permissions } end
    OGP.Files.WriteJSON(fileOf(rank.id), data)
end

-- Would `id` inheriting from `parent` make a loop?
local function loops(id, parent, list)
    local seen = { [id] = true }
    while parent do
        if seen[parent] then return true end
        seen[parent] = true
        local rank = list[parent]
        parent = rank and rank.inherits
    end
    return false
end

function Ranks.Reload()
    local list = { [Ranks.EVERYONE] = validate(Ranks.EVERYONE, {}) }
    for _, name in ipairs((file.Find(FOLDER .. "*.json", "DATA"))) do
        local id = string.match(name, "^(.-)%.json$")
        if id and string.match(id, ID_PATTERN) then
            local data = OGP.Files.ReadJSON(FOLDER .. name, FORMAT)
            local rank, why
            if data then rank, why = validate(id, data) else why = "it must be JSON with \"format\": " .. FORMAT end
            if rank then list[id] = rank else OGP.Log.Error("rank %s%s is ignored: %s", FOLDER, name, why) end
        end
    end
    for id, rank in pairs(list) do
        if rank.inherits and (not list[rank.inherits] or loops(id, rank.inherits, list)) then
            OGP.Log.Error("rank '%s' inherits from '%s', which does not exist or inherits from it: it inherits from nothing", id, rank.inherits)
            rank.inherits = nil
        end
    end
    Ranks._list = list
    hook.Run("OGP.RanksChanged")
end

function Ranks.Get(id) return Ranks._list[id] end

-- Every rank, by immunity (highest first) then id; "everyone" last.
function Ranks.GetAll()
    local list = {}
    for _, rank in pairs(Ranks._list) do list[#list + 1] = rank end
    table.sort(list, function(a, b)
        if (a.id == Ranks.EVERYONE) ~= (b.id == Ranks.EVERYONE) then return b.id == Ranks.EVERYONE end
        if a.immunity ~= b.immunity then return a.immunity > b.immunity end
        return a.id < b.id
    end)
    return list
end

function Ranks.Chain(id)
    local chain, seen = {}, {}
    local rank = Ranks._list[id or ""]
    while rank and not seen[rank.id] do
        seen[rank.id] = true
        chain[#chain + 1] = rank
        rank = Ranks._list[rank.inherits or ""]
    end
    if not seen[Ranks.EVERYONE] then chain[#chain + 1] = Ranks._list[Ranks.EVERYONE] end
    return chain
end

local function store(id, def)
    local rank, why = validate(id, def)
    if not rank then return false, why end
    if rank.inherits and not Ranks._list[rank.inherits] then return false, "no rank '" .. rank.inherits .. "' to inherit from" end
    if rank.inherits and loops(id, rank.inherits, Ranks._list) then return false, "'" .. id .. "' would inherit from itself" end
    Ranks._list[id] = rank
    save(rank)
    hook.Run("OGP.RanksChanged")
    return true
end

function Ranks.Create(id, def)
    if type(id) ~= "string" or not string.match(id, ID_PATTERN) then return false, "a rank id is lowercase letters, digits and underscores" end
    if Ranks._list[id] then return false, "the rank '" .. id .. "' already exists" end
    return store(id, def or {})
end

function Ranks.Edit(id, changes)
    local rank = Ranks._list[id]
    if not rank then return false, "no rank '" .. tostring(id) .. "'" end
    if id == Ranks.EVERYONE then
        for key in pairs(changes) do
            if key ~= "permissions" then return false, "only the permissions of 'everyone' change" end
        end
    end
    local def = copy(rank)
    for key, value in pairs(changes) do
        if value == false and (key == "inherits" or key == "color") then def[key] = nil else def[key] = copy(value) end
    end
    return store(id, def)
end

function Ranks.Delete(id)
    if id == Ranks.EVERYONE then return false, "'everyone' is not a rank of its own: it cannot be deleted" end
    if not Ranks._list[id] then return false, "no rank '" .. tostring(id) .. "'" end
    for other, rank in pairs(Ranks._list) do
        if rank.inherits == id then return false, "the rank '" .. other .. "' inherits from it" end
    end
    Ranks._list[id] = nil
    file.Delete(fileOf(id))
    hook.Run("OGP.RanksChanged")
    return true
end

local function setEntry(id, permission, value)
    local rank = Ranks._list[id]
    if not rank then return false, "no rank '" .. tostring(id) .. "'" end
    if type(permission) ~= "string" or not string.match(permission, "^[%w_%.%*]+$") then return false, "invalid permission '" .. tostring(permission) .. "'" end
    local list = {}
    for _, entry in ipairs(rank.permissions) do
        if entry ~= permission and entry ~= "-" .. permission then list[#list + 1] = entry end
    end
    if value == true then list[#list + 1] = permission elseif value == false then list[#list + 1] = "-" .. permission end
    return Ranks.Edit(id, { permissions = list })
end

function Ranks.Allow(id, permission) return setEntry(id, permission, true) end
function Ranks.Refuse(id, permission) return setEntry(id, permission, false) end
function Ranks.Unset(id, permission) return setEntry(id, permission, nil) end

Ranks.Reload()
