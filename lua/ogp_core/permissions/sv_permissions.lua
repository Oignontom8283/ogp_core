-- Who may do what. An addon declares the things that need a right, and asks OGP whether a player has it; OGP answers with what the server
-- already has: CAMI, the permission layer that DarkRP ships and that admin mods (FAdmin, ULX, ServerGuard...) plug into, so the owner of
-- a server gives a right the way they give the others. Without CAMI the groups of the game decide.
--
--   OGP.Permissions.Register("my_addon.save_layout", { description = "Save the HUD layout for everyone", min = "superadmin" })
--   OGP.Permissions.Check(ply, "my_addon.save_layout", function(allowed) ... end)   -- the answer may come a moment later
--   OGP.Permissions.Has(ply, "my_addon.save_layout")                                -- true only if the answer is immediate and yes
--
-- The server console and the owner of the game (the host of a game that is played alone or shared) always have every right.
-- `min` is the group that has the right unless an admin mod says otherwise: "user", "admin" or "superadmin" (the default).

OGP.Permissions = OGP.Permissions or {}
local Permissions = OGP.Permissions

Permissions._defs = Permissions._defs or {}
Permissions._declared = Permissions._declared or {} -- the ids CAMI knows

local MINIMUMS = { user = true, admin = true, superadmin = true }

-- The name of the privilege in CAMI: "OGP_" and the id with its dots as underscores.
local function privilegeName(id)
    return "OGP_" .. string.gsub(id, "%.", "_")
end

-- Tells CAMI about a right. CAMI comes with the gamemode (DarkRP), which loads after the addons: a right declared before it exists is
-- declared to it later, when the game has started or at the latest when somebody asks. A right CAMI does not know is refused to everyone.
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

-- What the groups of the game say, when there is no CAMI.
local function byGroup(ply, min)
    if min == "user" then return true end
    if min == "admin" then return ply.IsAdmin ~= nil and ply:IsAdmin() == true end
    return ply.IsSuperAdmin ~= nil and ply:IsSuperAdmin() == true
end

-- Asks if `ply` may (nil is the server console). callback(allowed, reason) runs once, at once or a moment later (an admin mod may need to
-- look the answer up).
function Permissions.Check(ply, id, callback)
    local def = Permissions._defs[id]
    if not def then error("OGP.Permissions.Check: the right '" .. tostring(id) .. "' was not registered", 2) end
    if type(callback) ~= "function" then error("OGP.Permissions.Check: give a function to receive the answer", 2) end

    if ply == nil or not IsValid(ply) then return callback(true, "console") end
    if ply.IsListenServerHost and ply:IsListenServerHost() then return callback(true, "owner of the game") end

    if CAMI and CAMI.PlayerHasAccess then
        declare(def)
        local answered = false
        -- `Fallback` is what CAMI uses if the admin mod does not know the right
        local ok, err = pcall(CAMI.PlayerHasAccess, ply, privilegeName(id), function(allowed, reason)
            if answered then return end
            answered = true
            callback(allowed == true, reason)
        end, nil, { Fallback = def.min })
        if not ok then
            OGP.Log.Error("CAMI could not answer for '%s': %s", id, tostring(err))
            if not answered then answered = true callback(false, "no answer") end
        end
        return
    end
    callback(byGroup(ply, def.min), nil)
end

-- True if the player has the right and the answer is immediate (the console, the owner, the groups, CAMI with an admin mod that
-- answers at once). An answer that comes later counts as no: use Check for it.
function Permissions.Has(ply, id)
    local result = false
    Permissions.Check(ply, id, function(allowed) result = allowed == true end)
    return result
end
