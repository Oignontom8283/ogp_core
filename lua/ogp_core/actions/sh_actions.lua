-- Actions: something a player does with a key, defined in one line by the addon that offers it.
--
--   local Actions = OGP.Actions.For("my_addon")
--   local Key = OGP.Key
--
--   Actions.Add("heal", "Heal yourself", Key.Pad3, function(player)
--       player:Heal()
--       return "Healed."                     -- a message for the player, optional
--   end)
--
-- OGP does the rest: the key is registered with its default and sent to every player, who can rebind it; the
-- right player object is passed in; the returned message is shown to them. An action written on the server
-- (in an sv_ file) receives the OGP Player; one written on the client (a cl_ file) receives the local player.
-- A last function runs when the key is released: Add(id, help, key, onPress, onRelease).
-- To answer later, use the second argument: function(player, reply) ... reply("Done.") ... end

OGP.Actions = OGP.Actions or {}
local Actions = OGP.Actions

Actions._list = Actions._list or {} -- full id -> action

local ADDON_PATTERN = "^[a-z][a-z0-9_]*$"
local ID_PATTERN = "^[a-z][a-z0-9_]*$"
local MAX_HELP = 64

local function messageFor(action, text)
    return "[" .. action.category .. "] " .. tostring(text)
end

-- Runs one side of an action for a player and shows the message it returns. On the server `who` is the OGP
-- Player (or a GMod player entity); on the client it is the local player. The function also receives `reply`,
-- to answer later (after a timer, or once saved data is read): it shows the message the same way, and does
-- nothing if the player has left.
local function fire(action, who, released)
    local fn = released and action.release or action.run
    if not fn then return nil end

    local message
    if SERVER then
        local player = (type(who) == "table" and who.IsA) and who or OGP.Players.GetByEntity(who)
        local function reply(text)
            if player:IsOnline() then player:Notify(messageFor(action, text)) end
        end
        message = fn(player, reply)
        if message ~= nil then reply(message) end
    else
        local function reply(text)
            chat.AddText(Color(120, 200, 255), messageFor(action, text))
        end
        message = fn(who, reply)
        if message ~= nil then reply(message) end
    end
    return message
end

-- Defines an action under its full id, "<addon>.<id>". Most addons use Actions.For(addon).Add instead.
-- `def`: help (required), key (optional default key), run (required), release (optional).
function Actions.Add(fullId, def)
    if type(fullId) ~= "string" or not string.match(fullId, "^[a-z][a-z0-9_]*%.[a-z][a-z0-9_]*$") then
        error("OGP.Actions.Add: invalid id '" .. tostring(fullId) .. "' (expected '<addon>.<action>', lowercase)", 3)
    end
    if type(def) ~= "table" then error("OGP.Actions.Add('" .. fullId .. "'): expected a definition", 3) end
    if type(def.help) ~= "string" or def.help == "" or #def.help > MAX_HELP then
        error("OGP.Actions.Add('" .. fullId .. "'): the help text is required, at most " .. MAX_HELP .. " characters", 3)
    end
    if def.key ~= nil and not OGP.Keys.IsValidCode(def.key) then
        error("OGP.Actions.Add('" .. fullId .. "'): invalid key " .. tostring(def.key) .. " (use OGP.Key.<Name>)", 3)
    end
    if type(def.run) ~= "function" then
        error("OGP.Actions.Add('" .. fullId .. "'): the action needs a function to run", 3)
    end
    if def.release ~= nil and type(def.release) ~= "function" then
        error("OGP.Actions.Add('" .. fullId .. "'): the release action must be a function", 3)
    end

    local addonId = string.match(fullId, "^([^.]+)")
    local record = OGP.Addon.Get(addonId)
    local action = {
        id = fullId,
        addon = addonId,
        help = def.help,
        key = def.key or 0,
        run = def.run,
        release = def.release,
        category = record and record.name or addonId,
    }
    Actions._list[fullId] = action

    OGP.Keys.Register(fullId, {
        name = action.help,
        category = action.category,
        default = action.key,
        OnPress = function(ply) fire(action, ply, false) end,
        OnRelease = action.release and function(ply) fire(action, ply, true) end or nil,
    })
    return true
end

-- A scoped definer for one addon: its ids are prefixed with the addon's.
--   local Actions = OGP.Actions.For("my_addon")
--   Actions.Add("heal", "Heal yourself", OGP.Key.Pad3, function(player) end, function(player) end)
function Actions.For(addonId)
    if type(addonId) ~= "string" or not string.match(addonId, ADDON_PATTERN) then
        error("OGP.Actions.For: invalid addon id '" .. tostring(addonId) .. "'", 2)
    end
    local scoped = { addon = addonId }
    function scoped.Add(id, help, key, run, release)
        if type(id) ~= "string" or not string.match(id, ID_PATTERN) then
            error("OGP.Actions.Add: invalid id '" .. tostring(id) .. "' (lowercase letters, digits, underscores)", 2)
        end
        return Actions.Add(addonId .. "." .. id, { help = help, key = key, run = run, release = release })
    end
    return scoped
end

-- A copy of the action's public information, or nil: id, addon, help, key (default), category.
function Actions.Get(fullId)
    local a = Actions._list[fullId]
    if not a then return nil end
    return { id = a.id, addon = a.addon, help = a.help, key = a.key, category = a.category, hasRelease = a.release ~= nil }
end

-- The actions, sorted by id; only one addon's when `addonId` is given.
function Actions.List(addonId)
    local list = {}
    for _, a in pairs(Actions._list) do
        if not addonId or a.addon == addonId then list[#list + 1] = Actions.Get(a.id) end
    end
    table.sort(list, function(x, y) return x.id < y.id end)
    return list
end

-- Runs an action by hand for a player, as if they had pressed its key (or released it), and returns the
-- message it produced. The message is shown to the player as for a real press.
function Actions.Run(fullId, who, released)
    local a = Actions._list[fullId]
    if not a then error("OGP.Actions.Run: unknown action '" .. tostring(fullId) .. "'", 2) end
    return fire(a, who, released == true)
end
