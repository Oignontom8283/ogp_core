OGP.Permissions = OGP.Permissions or {}
local Permissions = OGP.Permissions

Permissions._defs = Permissions._defs or {}

local NAME_PATTERN = "^[a-z][a-z0-9_]*%.[a-z0-9_.]+$"
local LEVELS = { user = true, admin = true, superadmin = true }

-- Declares a permission.
--   OGP.Permissions.Register("my_addon.use", { description = "Use my addon", default = "admin" })
-- `default` is the lowest group that has it: "user", "admin" or "superadmin" (the default).
function Permissions.Register(name, def)
    if type(name) ~= "string" or not string.match(name, NAME_PATTERN) then
        error("OGP.Permissions.Register: invalid name '" .. tostring(name) .. "' (expected '<addon>.<permission>')", 2)
    end
    def = def or {}
    local level = def.default or "superadmin"
    if not LEVELS[level] then
        error("OGP.Permissions.Register('" .. name .. "'): default must be user, admin or superadmin", 2)
    end
    Permissions._defs[name] = {
        name = name,
        description = type(def.description) == "string" and def.description or "",
        default = level,
    }
end

function Permissions.Get(name)
    local def = Permissions._defs[name]
    return def and { name = def.name, description = def.description, default = def.default } or nil
end

function Permissions.List()
    local list = {}
    for _, def in pairs(Permissions._defs) do list[#list + 1] = Permissions.Get(def.name) end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

-- Does the player have the permission? The server console always does. The hook
-- "OGP.PermissionCheck"(ply, name) can answer true or false to override the default rule, which
-- is the player's admin group. An unknown permission requires superadmin.
function Permissions.Has(ply, name)
    if not IsValid(ply) then return true end

    local override = hook.Run("OGP.PermissionCheck", ply, name)
    if override ~= nil then return override == true end

    local def = Permissions._defs[name]
    local level = def and def.default or "superadmin"
    if level == "user" then return true end
    if level == "admin" then return ply:IsAdmin() end
    return ply:IsSuperAdmin()
end
