OGP.Keys = OGP.Keys or {}
local Keys = OGP.Keys

Keys._defs = Keys._defs or {}       -- id -> definition
Keys._byNetId = Keys._byNetId or {} -- server: network id -> definition
Keys._nextNetId = Keys._nextNetId or 1
Keys._binds = Keys._binds or {}     -- client: id -> button chosen by the player

local ID_PATTERN = "^[a-z][a-z0-9_]*%.[a-z][a-z0-9_.]*$"
local MAX_LENGTH = { id = 64, name = 64, description = 200, category = 48 }
local MAX_NET_ID = 65535

-- Buttons are the engine's BUTTON_CODE values (KEY_*, MOUSE_*...); 0 means "not bound".
function Keys.IsValidCode(code)
    if type(code) ~= "number" or code % 1 ~= 0 or code < 0 or code > 255 then return false end
    if BUTTON_CODE_LAST and code > BUTTON_CODE_LAST then return false end
    return true
end

local function text(value, field, default, id)
    if value == nil then return default end
    if type(value) ~= "string" or #value > MAX_LENGTH[field] then
        error(string.format("OGP.Keys.Register('%s'): '%s' must be a string of at most %d characters", id, field, MAX_LENGTH[field]), 3)
    end
    return value
end

-- Does the server run code when this key is pressed?
function Keys._ServerHandled(def)
    if SERVER then return def.OnPress ~= nil or def.OnRelease ~= nil end
    return def.serverHandled == true
end

function Keys._Call(def, fn, ply)
    local ok, err = pcall(fn, ply)
    if not ok then OGP.Log.Error("key '%s' handler failed: %s", def.id, tostring(err)) end
end

-- Registers an action that players can trigger with a key.
--   OGP.Keys.Register("my_addon.open_menu", {
--       name = "Open the menu",            -- required
--       description = "...",               -- optional
--       category = "My Addon",             -- optional, groups keys in lists
--       default = KEY_M,                   -- optional, the key used until the player rebinds it
--       OnPress = function(ply) end,       -- optional; runs in the realm that registered the key
--       OnRelease = function(ply) end,     -- optional
--       CanUse = function(ply) return true end, -- optional, server: may this player use the key?
--   })
-- A key registered on the server is sent to every client by itself: it works at once, with no
-- client code to write. A key registered on the client stays local to that client.
function Keys.Register(id, def)
    if type(id) ~= "string" or #id > MAX_LENGTH.id or not string.match(id, ID_PATTERN) then
        error("OGP.Keys.Register: invalid id '" .. tostring(id) .. "' (expected '<addon>.<action>', lowercase)", 2)
    end
    if type(def) ~= "table" then
        error("OGP.Keys.Register('" .. id .. "'): expected a definition table", 2)
    end
    if type(def.name) ~= "string" or def.name == "" or #def.name > MAX_LENGTH.name then
        error("OGP.Keys.Register('" .. id .. "'): 'name' is required (a string of at most " .. MAX_LENGTH.name .. " characters)", 2)
    end
    local default = def.default or 0
    if not Keys.IsValidCode(default) then
        error("OGP.Keys.Register('" .. id .. "'): invalid default button " .. tostring(def.default), 2)
    end
    for _, field in ipairs({ "OnPress", "OnRelease", "CanUse" }) do
        if def[field] ~= nil and type(def[field]) ~= "function" then
            error("OGP.Keys.Register('" .. id .. "'): '" .. field .. "' must be a function", 2)
        end
    end

    local d = Keys._defs[id]
    if not d then
        d = { id = id }
        Keys._defs[id] = d
    end
    d.name = def.name
    d.description = text(def.description, "description", "", id)
    d.category = text(def.category, "category", "General", id)
    d.addon = text(def.addon, "id", string.match(id, "^([^.]+)"), id)
    d.default = default
    d.OnPress, d.OnRelease, d.CanUse = def.OnPress, def.OnRelease, def.CanUse
    d.remote = nil

    if SERVER and not d.netId then
        if Keys._nextNetId > MAX_NET_ID then error("OGP.Keys.Register: too many keys", 2) end
        d.netId = Keys._nextNetId
        Keys._nextNetId = d.netId + 1
        Keys._byNetId[d.netId] = d
    end

    local code = Keys.GetBinding(id)
    if code ~= 0 then
        local others = Keys.FindUsers(code, id)
        if #others > 0 then
            OGP.Log.Warn("key '%s' uses the same button as: %s", id, table.concat(others, ", "))
        end
    end

    if Keys._OnChanged then Keys._OnChanged(d) end
    hook.Run("OGP.KeyRegistered", id)
    return true
end

-- The button currently assigned to the action: the player's choice on a client, else the default.
function Keys.GetBinding(id)
    local d = Keys._defs[id]
    if not d then return nil end
    local chosen = Keys._binds[id]
    if chosen ~= nil then return chosen end
    return d.default
end

-- Ids of the actions currently assigned to `code`, other than `exceptId`.
function Keys.FindUsers(code, exceptId)
    local ids = {}
    if code == 0 then return ids end
    for id in pairs(Keys._defs) do
        if id ~= exceptId and Keys.GetBinding(id) == code then ids[#ids + 1] = id end
    end
    table.sort(ids)
    return ids
end

-- Every button shared by two or more actions: { [code] = { id, id, ... } }
function Keys.GetConflicts()
    local byCode, conflicts = {}, {}
    for id in pairs(Keys._defs) do
        local code = Keys.GetBinding(id)
        if code ~= 0 then
            byCode[code] = byCode[code] or {}
            table.insert(byCode[code], id)
        end
    end
    for code, ids in pairs(byCode) do
        if #ids > 1 then
            table.sort(ids)
            conflicts[code] = ids
        end
    end
    return conflicts
end

local function snapshot(d)
    return {
        id = d.id,
        name = d.name,
        description = d.description,
        category = d.category,
        addon = d.addon,
        default = d.default,
        binding = Keys.GetBinding(d.id),
        serverHandled = Keys._ServerHandled(d),
        remote = d.remote == true,
    }
end

-- A copy of the action's public information, or nil.
function Keys.Get(id)
    local d = Keys._defs[id]
    return d and snapshot(d) or nil
end

-- All actions, sorted by category then name.
function Keys.List()
    local list = {}
    for _, d in pairs(Keys._defs) do list[#list + 1] = snapshot(d) end
    table.sort(list, function(a, b)
        if a.category ~= b.category then return a.category < b.category end
        if a.name ~= b.name then return a.name < b.name end
        return a.id < b.id
    end)
    return list
end
