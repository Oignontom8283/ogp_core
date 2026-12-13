-- Parts of an addon that can be switched off.
--
-- An addon made of modules declares each one it can do without; the server owner turns one off in the addon's configuration file
-- (section [modules]) or with `ogp_config set <addon> <module> off`. What is switched off is not loaded at all (no command, no hook, no
-- permission, no network message), so it costs nothing and cannot get in the way. The change is made when the server starts: until then
-- the module stays as it was, and the server says that a restart is needed.
--
--   OGP.Modules.Declare("ogp_rp", "doors", { description = "Buy, lock and share doors", requires = { "money" } })
--   if OGP.Modules.Enabled("ogp_rp", "doors") then ... end   -- what is really loaded (the answer does not change until a restart)
--   OGP.Modules.List()                                          -- every module: addon, id, description, requires, loaded, setting, restart
--
-- `requires` names modules of the same addon ("money") or of another ("ogp_core/ownership"). A module whose requirement is off is
-- off too, and the log says so. Switching a module off never deletes its data: switching it on again finds everything as it was.
--
-- The loader of an addon asks `Enabled` for each module before it includes its files.

OGP.Modules = OGP.Modules or {}
local Modules = OGP.Modules

local NAME_PATTERN = "^[a-z][a-z0-9_]*$"

Modules._list = Modules._list or {}  -- "addon/id" -> module
Modules._order = Modules._order or {}

local function key(addon, id) return addon .. "/" .. id end

-- Declares a module. Call it before the first `Enabled` for this module, from the loader of the addon.
-- def: description (shown in the file and by ogp_addons), requires (list), default (false: off until someone turns it on).
function Modules.Declare(addon, id, def)
    if type(addon) ~= "string" or not string.match(addon, NAME_PATTERN) then error("OGP.Modules.Declare: invalid addon id '" .. tostring(addon) .. "'", 2) end
    if type(id) ~= "string" or not string.match(id, NAME_PATTERN) then error("OGP.Modules.Declare: invalid module name '" .. tostring(id) .. "'", 2) end
    def = def or {}
    if def.requires ~= nil and type(def.requires) ~= "table" then error("OGP.Modules.Declare: 'requires' must be a list", 2) end
    local requires = {}
    for _, name in ipairs(def.requires or {}) do
        if type(name) ~= "string" or not (string.match(name, NAME_PATTERN) or string.match(name, "^[a-z][a-z0-9_]*/[a-z][a-z0-9_]*$")) then
            error("OGP.Modules.Declare: invalid requirement '" .. tostring(name) .. "' for " .. id, 2)
        end
        requires[#requires + 1] = string.find(name, "/", 1, true) and name or key(addon, name)
    end

    local k = key(addon, id)
    local existing = Modules._list[k]
    if existing then
        existing.description, existing.requires = def.description or existing.description, requires
        return existing
    end

    local Config = OGP.Config.File(addon)
    Config.Add(id, def.default ~= false, def.description or ("The " .. id .. " module"), { category = "modules" })
    local module = { addon = addon, id = id, description = def.description or "", requires = requires, config = Config }
    Modules._list[k] = module
    Modules._order[#Modules._order + 1] = k

    -- The state is fixed at the first question; a later change of the setting waits for a restart.
    Config.OnChange(id, function(new)
        if module.on == nil then return end
        if new ~= module.setting then
            OGP.Log.Warn("%s: the module '%s' is now %s in the configuration; restart the server to apply it", addon, id, new and "on" or "off")
        end
    end)
    return module
end

-- Is the module loaded? (the setting at the start, and every module it requires). A module nobody declared counts as on.
function Modules.Enabled(addon, id, _seen)
    local module = Modules._list[key(addon, id)]
    if not module then return true end
    if module.on ~= nil then return module.on end

    _seen = _seen or {}
    if _seen[module] then return false end -- a requirement that loops back is never satisfied
    _seen[module] = true

    module.setting = module.config[id] == true
    local on = module.setting
    if on then
        for _, requirement in ipairs(module.requires) do
            local rAddon, rId = string.match(requirement, "^(.-)/(.+)$")
            local other = Modules._list[requirement]
            if other and not Modules.Enabled(rAddon, rId, _seen) then
                OGP.Log.Warn("%s: the module '%s' needs '%s', which is off: it is off too", addon, id, requirement)
                on = false
                break
            elseif not other and rAddon ~= addon and not OGP.Addon.Get(rAddon) then
                OGP.Log.Warn("%s: the module '%s' needs '%s', which is not installed: it is off", addon, id, requirement)
                on = false
                break
            end
        end
    end
    module.on = on
    return on
end

-- Every module, in the order they were declared.
function Modules.List()
    local out = {}
    for _, k in ipairs(Modules._order) do
        local m = Modules._list[k]
        local loaded = Modules.Enabled(m.addon, m.id)
        local setting = m.config[m.id] == true
        out[#out + 1] = { addon = m.addon, id = m.id, description = m.description, requires = m.requires, loaded = loaded, setting = setting,
            restart = setting ~= m.setting }
    end
    return out
end

-- Core's own modules ------------------------------------------------------------------------------------------

Modules.Declare("ogp_core", "ownership", { description = "Who owns what (props, doors, containers): owners, co-owners, who may touch it" })
