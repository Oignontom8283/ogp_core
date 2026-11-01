OGP.Permissions = OGP.Permissions or {}
local Permissions = OGP.Permissions

Permissions._defs = Permissions._defs or {}

local NAME_PATTERN = "^[a-z][a-z0-9_]*%.[a-z0-9_.]+$"

-- Declares a permission so that tools can list it.
--   OGP.Permissions.Register("my_addon.use", { description = "Use my addon" })
-- Declaring a permission grants it to nobody: see Permissions.Has.
function Permissions.Register(name, def)
    if type(name) ~= "string" or not string.match(name, NAME_PATTERN) then
        error("OGP.Permissions.Register: invalid name '" .. tostring(name) .. "' (expected '<addon>.<permission>')", 2)
    end
    def = def or {}
    Permissions._defs[name] = {
        name = name,
        description = type(def.description) == "string" and def.description or "",
    }
end

function Permissions.Get(name)
    local def = Permissions._defs[name]
    return def and { name = def.name, description = def.description } or nil
end

function Permissions.List()
    local list = {}
    for _, def in pairs(Permissions._defs) do list[#list + 1] = Permissions.Get(def.name) end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

-- Does the player have the permission? Nobody does by default. Only:
--   * the server console, always;
--   * the owner of the game (the host of a single-player or shared game), always, and this can not be
--     taken away;
--   * a player who was granted it (see OGP.Permissions.Grant), directly or with a wildcard such as
--     "ogp.player.*";
--   * a player the hook "OGP.PermissionCheck"(ply, name) answers for, with true or false.
function Permissions.Has(ply, name)
    if not IsValid(ply) then return true end
    if Permissions.IsOwner(ply) then return true end

    local override = hook.Run("OGP.PermissionCheck", ply, name)
    if override ~= nil then return override == true end

    return Permissions._Granted ~= nil and Permissions._Granted(ply, name) == true
end

-- Is this player the owner of the game: the host of a single-player or shared game? A dedicated
-- server has no owner, only its console.
function Permissions.IsOwner(ply)
    return SERVER and IsValid(ply) and ply:IsListenServerHost() == true
end
