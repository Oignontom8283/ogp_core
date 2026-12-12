-- Who may do what. OGP decides: ranks, with inheritance, give permissions; a player can also be given or refused one permission of
-- their own. An addon declares the permissions it needs and asks OGP:
--
--   OGP.Permissions.Register("my_addon.save_layout", { description = "Save the HUD layout for everyone" })
--   OGP.Permissions.Has(ply, "my_addon.save_layout")                                -- true or false, at once
--   OGP.Permissions.Check(ply, "my_addon.save_layout", function(allowed, why) end)  -- the same, as a callback
--   OGP.Permissions.CanTarget(actor, target)                                        -- may actor act on target (immunity)?
--
-- Who has what:
--   - The server console, and the owner of the game (the host of a game played alone or shared), have every permission, always.
--   - On a dedicated server nobody has any permission until they are given a rank or a permission. The groups of the game (admin,
--     superadmin) give nothing.
--   - The rank "everyone" is the rank of whoever has no other, and the bottom of every rank: what it allows, everybody has (like the
--     @everyone role of Discord). It always exists, cannot be deleted, and allows nothing until the server owner says so.
--   - A rank (garrysmod/data/ogp/ranks/<id>.json, see sv_ranks.lua) lists permissions. "a.b" is one permission, "a.*" every
--     permission under a (a.b, a.b.c...), "*" all of them, and "-a.b" refuses one. A rank has what it lists and what the rank it
--     inherits from has; what is closer wins (the player's own, then their rank, then the rank it inherits from...), and at the same
--     level a refusal wins over a permission.
--   - Immunity: a player can act on another (kick, demote...) only if their rank's immunity is at least the other's.
--
-- OGP answers CAMI too, the layer through which DarkRP and admin mods ask for rights: they get OGP's answer. A rank may list their
-- privileges by name ("DarkRP_AdminCommands"). With permissions_source = "cami" in garrysmod/data/ogp_core/config.txt, it is the other
-- way round: an admin mod decides through CAMI, and the groups of the game when there is none (each permission's `min`).

OGP.Permissions = OGP.Permissions or {}
local Permissions = OGP.Permissions

Permissions._defs = Permissions._defs or {}
Permissions._declared = Permissions._declared or {} -- the ids CAMI knows

local MINIMUMS = { user = true, admin = true, superadmin = true }
local RANK_KEY, OWN_KEY = "ogp_core.rank", "ogp_core.permissions"
Permissions.NETWORK_KEY = "OGP.Rank"

local Config = OGP.Config.File("ogp_core")
Config.Add("permissions_source", "ogp", "Who decides permissions: ogp (the ranks of OGP) or cami (an admin mod through CAMI, else the groups of the game)",
    { category = "permissions", enum = { "ogp", "cami" } })
Permissions.Config = Config

-- The name of the privilege in CAMI: "OGP_" and the id with its dots as underscores.
local function privilegeName(id)
    return "OGP_" .. string.gsub(id, "%.", "_")
end

local function declare(def)
    if Permissions._declared[def.id] or not (CAMI and CAMI.RegisterPrivilege) then return end
    Permissions._declared[def.id] = true
    CAMI.RegisterPrivilege({ Name = privilegeName(def.id), MinAccess = def.min, Description = def.description })
end

local function declareAll()
    for _, def in pairs(Permissions._defs) do declare(def) end
end

hook.Add("Initialize", "OGP.Permissions", declareAll)
hook.Add("InitPostEntity", "OGP.Permissions", declareAll)

-- Declares a permission. `min` only matters with permissions_source = "cami": the group that has it unless the admin mod says otherwise.
function Permissions.Register(id, def)
    if type(id) ~= "string" or not string.match(id, "^[a-z][a-z0-9_%.]*$") then
        error("OGP.Permissions.Register: invalid id '" .. tostring(id) .. "' (lowercase letters, digits, dots and underscores)", 2)
    end
    def = def or {}
    local min = def.min or "superadmin"
    if not MINIMUMS[min] then error("OGP.Permissions.Register('" .. id .. "'): min is user, admin or superadmin", 2) end
    local description = type(def.description) == "string" and def.description or id
    Permissions._defs[id] = { id = id, description = description, min = min }
    Permissions._declared[id] = nil
    declare(Permissions._defs[id])
end

function Permissions.List()
    local list = {}
    for _, def in pairs(Permissions._defs) do list[#list + 1] = { id = def.id, description = def.description, min = def.min } end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

-- The permissions of the core itself.
Permissions.Register("ogp_core.config", { description = "Change the configuration files from the console" })
Permissions.Register("ogp_core.profile", { description = "Profile the server (ogp_prof)" })
Permissions.Register("ogp_core.ranks", { description = "Manage ranks and give permissions (ogp_rank)" })
Permissions.Register("ogp_core.database", { description = "See the database and move the data to another one (ogp_db)" })
Permissions.Register("ogp_core.logs", { description = "Search the logs and choose what is recorded (ogp_logs)" })
Permissions.Register("ogp_core.world", { description = "Manage props, NPCs, entities and the world from the commands (ogp_world, ogp_prop...)" })
Permissions.Register("ogp_core.players", { description = "Act on players: heal, move, freeze, give weapons (ogp_player, /goto, /bring...)" })
Permissions.Register("ogp_core.economy", { description = "Give, take and set the money of players (/money)" })
Permissions.Register("ogp_core.jobs.assign", { description = "Put a player in a job (/setjob)" })
Permissions.Register("ogp_core.rules", { description = "Change the rules of the game: NPC thinking, god mode, noclip... (/rule)" })
Permissions.Register("ogp_core.announce", { description = "Make an announcement to everybody (/announce)" })

-- Matching ------------------------------------------------------------------------------------------------------------------

-- Does the entry ("a.b", "a.*", "*") cover the permission? Letter case is ignored.
function Permissions.Matches(entry, permission)
    entry, permission = string.lower(entry), string.lower(permission)
    if entry == "*" or entry == permission then return true end
    if string.sub(entry, -2) == ".*" then
        local prefix = string.sub(entry, 1, -2) -- "a."
        return string.sub(permission, 1, #prefix) == prefix
    end
    return false
end

-- What a list of entries says about a permission: true, false (refused), or nil (nothing).
local function decide(entries, permission)
    local allowed = nil
    for _, entry in ipairs(entries or {}) do
        if string.sub(entry, 1, 1) == "-" then
            if Permissions.Matches(string.sub(entry, 2), permission) then return false end
        elseif Permissions.Matches(entry, permission) then
            allowed = true
        end
    end
    return allowed
end
Permissions._decide = decide

-- Players --------------------------------------------------------------------------------------------------------------------

local function isOwner(ply)
    return ply == nil or not IsValid(ply) or (ply.IsListenServerHost ~= nil and ply:IsListenServerHost() == true)
end
Permissions.IsAbsolute = isOwner

local function playerOf(who)
    if type(who) == "table" and who.IsA and who:IsA(OGP.PlayerRecord) then return who end
    if type(who) == "string" then return OGP.Players.GetRecord(who) end
    if IsValid(who) and who.IsPlayer and who:IsPlayer() then return OGP.Players.GetByEntity(who) end
    return nil
end

local function onlineData(player, key, default)
    if player:IsOnline() then return player:GetData(key, default) end
    return default
end

-- The rank of a connected player (an entity or a Player): their rank, or "everyone" when they have none.
function Permissions.GetRank(who)
    local player = playerOf(who)
    local id = player and player:IsOnline() and player:GetData(RANK_KEY, nil)
    if id and OGP.Ranks.Get(id) then return id end
    return OGP.Ranks.EVERYONE
end

local function publish(player)
    if player:IsOnline() then player:GetEntity():SetNW2String(Permissions.NETWORK_KEY, Permissions.GetRank(player)) end
end

local function write(player, key, value, done)
    if player:IsOnline() then
        player:SetData(key, value)
        publish(player)
        if done then done(true) end
    else
        player:WriteData(key, value, done)
    end
end

-- Gives a player a rank (nil or "everyone": none). Works for players who are not connected too (`who` is then their id).
-- Returns true, or false and why.
function Permissions.SetRank(who, rankId, done)
    local player = playerOf(who)
    if not player then return false, "no such player" end
    if rankId == OGP.Ranks.EVERYONE then rankId = nil end
    if rankId ~= nil and not OGP.Ranks.Get(rankId) then return false, "no rank '" .. tostring(rankId) .. "'" end
    write(player, RANK_KEY, rankId, done)
    hook.Run("OGP.RankChanged", player, rankId)
    return true
end

-- The permissions given to (or refused to, "-perm") the player alone.
function Permissions.GetOwn(who)
    local player = playerOf(who)
    if not player then return {} end
    local list = onlineData(player, OWN_KEY, nil)
    local copy = {}
    for i, entry in ipairs(type(list) == "table" and list or {}) do copy[i] = entry end
    return copy
end

local function setOwn(who, permission, value)
    local player = playerOf(who)
    if not player then return false, "no such player" end
    if not player:IsOnline() then return false, "the player must be connected" end
    if type(permission) ~= "string" or not string.match(permission, "^[%w_%.%*]+$") then return false, "invalid permission '" .. tostring(permission) .. "'" end
    local list = {}
    for _, entry in ipairs(Permissions.GetOwn(player)) do
        if entry ~= permission and entry ~= "-" .. permission then list[#list + 1] = entry end
    end
    if value == true then list[#list + 1] = permission elseif value == false then list[#list + 1] = "-" .. permission end
    write(player, OWN_KEY, #list > 0 and list or nil)
    hook.Run("OGP.OwnPermissionsChanged", player)
    return true
end

function Permissions.Grant(who, permission) return setOwn(who, permission, true) end
function Permissions.Refuse(who, permission) return setOwn(who, permission, false) end
function Permissions.Unset(who, permission) return setOwn(who, permission, nil) end

-- What OGP's ranks say about a player and a permission: true or false.
function Permissions.Allows(ply, permission)
    if isOwner(ply) then return true end
    local player = playerOf(ply)
    if not player then return false end
    local own = decide(Permissions.GetOwn(player), permission)
    if own ~= nil then return own end
    for _, rank in ipairs(OGP.Ranks.Chain(Permissions.GetRank(player))) do
        local said = decide(rank.permissions, permission)
        if said ~= nil then return said end
    end
    return false
end

function Permissions.GetImmunity(ply)
    local rank = OGP.Ranks.Get(Permissions.GetRank(ply))
    return rank and rank.immunity or 0
end

-- May `actor` act on `target`? The console and the owner of the game may on anyone; nobody may on the owner of the game.
function Permissions.CanTarget(actor, target)
    if isOwner(actor) then return true end
    if target == nil or not IsValid(target) or isOwner(target) then return false end
    if actor == target then return true end
    return Permissions.GetImmunity(actor) >= Permissions.GetImmunity(target)
end

-- Asking ---------------------------------------------------------------------------------------------------------------------

local function byGroup(ply, min)
    if min == "user" then return true end
    if min == "admin" then return ply.IsAdmin ~= nil and ply:IsAdmin() == true end
    return ply.IsSuperAdmin ~= nil and ply:IsSuperAdmin() == true
end

local function throughCAMI(ply, def, callback)
    if not (CAMI and CAMI.PlayerHasAccess) then return callback(byGroup(ply, def.min), nil) end
    declare(def)
    local answered = false
    local ok, err = pcall(CAMI.PlayerHasAccess, ply, privilegeName(def.id), function(allowed, reason)
        if answered then return end
        answered = true
        callback(allowed == true, reason)
    end, nil, { Fallback = def.min })
    if not ok then
        OGP.Log.Error("CAMI could not answer for '%s': %s", def.id, tostring(err))
        if not answered then answered = true callback(false, "no answer") end
    end
end

-- Asks if `ply` may (nil is the server console). callback(allowed, reason) runs once.
function Permissions.Check(ply, id, callback)
    local def = Permissions._defs[id]
    if not def then error("OGP.Permissions.Check: the permission '" .. tostring(id) .. "' was not registered", 2) end
    if type(callback) ~= "function" then error("OGP.Permissions.Check: give a function to receive the answer", 2) end

    if ply == nil or not IsValid(ply) then return callback(true, "console") end
    if ply.IsListenServerHost and ply:IsListenServerHost() then return callback(true, "owner of the game") end
    if Config.permissions_source == "cami" then return throughCAMI(ply, def, callback) end
    local allowed = Permissions.Allows(ply, id)
    callback(allowed, allowed and "rank" or "no permission")
end

-- True if the player has the permission and the answer is immediate (always, unless an admin mod answers later through CAMI).
function Permissions.Has(ply, id)
    local result = false
    Permissions.Check(ply, id, function(allowed) result = allowed == true end)
    return result
end

-- OGP answers CAMI ----------------------------------------------------------------------------------------------------------

hook.Add("CAMI.PlayerHasAccess", "OGP.Permissions", function(ply, privilege, callback, target)
    if Config.permissions_source ~= "ogp" or type(privilege) ~= "string" then return end
    local name = privilege
    for id in pairs(Permissions._defs) do
        if privilegeName(id) == privilege then name = id break end
    end
    local allowed = Permissions.Allows(ply, name)
    if allowed and IsValid(target) and target ~= ply then allowed = Permissions.CanTarget(ply, target) end
    callback(allowed, "OGP")
    return true
end)

hook.Add("PlayerInitialSpawn", "OGP.Permissions", function(ply)
    local player = OGP.Players.GetByEntity(ply)
    if player then publish(player) end
end)
