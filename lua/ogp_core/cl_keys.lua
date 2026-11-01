local Keys = OGP.Keys

local index = {}  -- button -> ids of the actions bound to it
local dirty = true
local held = {}   -- button -> ids pressed with it, released when it goes up

local function rebuild()
    index = {}
    for id, d in pairs(Keys._defs) do
        local code = Keys.GetBinding(id)
        if code ~= 0 and (d.OnPress or d.OnRelease or Keys._ServerHandled(d)) then
            index[code] = index[code] or {}
            table.insert(index[code], id)
        end
    end
    for _, ids in pairs(index) do table.sort(ids) end
    dirty = false
end

Keys._OnChanged = function() dirty = true end

-- The server sends the keys it registered; they become usable immediately.
function Keys._ApplyRemote(info)
    local d = Keys._defs[info.id]
    if not d then
        d = { id = info.id, remote = true, name = info.name, description = info.description,
              category = info.category, addon = info.addon, default = info.default }
        Keys._defs[info.id] = d
    end
    d.netId = info.netId
    d.serverHandled = info.handled
    dirty = true
end

net.Receive("ogp_keys_sync", function()
    for _ = 1, net.ReadUInt(8) do
        Keys._ApplyRemote({
            netId = net.ReadUInt(16),
            id = net.ReadString(),
            name = net.ReadString(),
            description = net.ReadString(),
            category = net.ReadString(),
            addon = net.ReadString(),
            default = net.ReadUInt(8),
            handled = net.ReadBool(),
        })
    end
end)

-- Keys must not fire while the player is typing or a menu has the keyboard.
local function canListen()
    if gui.IsGameUIVisible() or gui.IsConsoleVisible() then return false end
    if vgui.GetKeyboardFocus() ~= nil then return false end
    local ply = LocalPlayer()
    return not (IsValid(ply) and ply:IsTyping())
end

local function fire(d, down)
    local fn = down and d.OnPress or d.OnRelease
    if fn then Keys._Call(d, fn, LocalPlayer()) end

    if d.netId and Keys._ServerHandled(d) then
        net.Start("ogp_key")
        net.WriteUInt(d.netId, 16)
        net.WriteBool(down)
        net.SendToServer()
    end
end

hook.Add("PlayerButtonDown", "OGP.Keys", function(_, button)
    if not IsFirstTimePredicted() or held[button] then return end
    if dirty then rebuild() end

    local ids = index[button]
    if not ids or not canListen() then return end

    local pressed = {}
    for _, id in ipairs(ids) do
        local d = Keys._defs[id]
        if d then
            pressed[#pressed + 1] = id
            fire(d, true)
        end
    end
    held[button] = pressed
end)

hook.Add("PlayerButtonUp", "OGP.Keys", function(_, button)
    if not IsFirstTimePredicted() then return end

    local ids = held[button]
    if not ids then return end
    held[button] = nil
    for _, id in ipairs(ids) do
        local d = Keys._defs[id]
        if d then fire(d, false) end
    end
end)

-- Player bindings ----------------------------------------------------------------------------

local FORMAT = 1
local loaded = false

-- One file per server, so each server keeps its own bindings.
local function storageFile()
    local server = string.lower(string.gsub(game.GetIPAddress() or "", "[^%w]", "_"))
    if server == "" then server = "local" end
    return "ogp/keys_" .. server .. ".json"
end

local function backupFile(name)
    return (string.gsub(name, "%.json$", "_backup.json"))
end

local function parse(raw)
    local data = raw and raw ~= "" and util.JSONToTable(raw)
    if type(data) ~= "table" or data.format ~= FORMAT or type(data.binds) ~= "table" then return nil end

    local binds, rejected = {}, 0
    for id, code in pairs(data.binds) do
        if type(id) == "string" and Keys.IsValidCode(code) then binds[id] = code else rejected = rejected + 1 end
    end
    if rejected > 0 then OGP.Log.Warn("ignored %d invalid key binding(s) in the saved file", rejected) end
    return binds
end

-- Loads the player's bindings for this server. A damaged file falls back to the last backup.
function Keys.LoadBindings()
    local name = storageFile()
    local binds = parse(file.Read(name, "DATA"))
    if not binds and file.Exists(name, "DATA") then
        OGP.Log.Error("%s is damaged, trying the backup", name)
    end
    binds = binds or parse(file.Read(backupFile(name), "DATA"))

    Keys._binds = binds or {}
    loaded = true
    dirty = true
    return binds ~= nil
end

local function ensureLoaded()
    if not loaded then Keys.LoadBindings() end
end

local function save()
    local name = storageFile()
    file.CreateDir("ogp")

    local previous = file.Read(name, "DATA")
    if parse(previous) then file.Write(backupFile(name), previous) end

    file.Write(name, util.TableToJSON({ format = FORMAT, binds = Keys._binds }, true))
end

-- Assigns a button to an action. When another action already uses it, nothing changes and the
-- conflicting ids are returned, unless `force` is true (both actions then fire).
-- Returns: ok, ids of the actions sharing the button, and an error message if the call was invalid.
function Keys.Rebind(id, code, force)
    local d = Keys._defs[id]
    if not d then return false, {}, "unknown key '" .. tostring(id) .. "'" end
    if not Keys.IsValidCode(code) then return false, {}, "invalid button" end
    ensureLoaded()

    local others = Keys.FindUsers(code, id)
    if #others > 0 and not force then return false, others end

    -- Only choices that differ from the default are stored; 0 means "deliberately unbound".
    Keys._binds[id] = code ~= d.default and code or nil

    dirty = true
    save()
    hook.Run("OGP.KeyBindingChanged", id, code)
    return true, others
end

function Keys.Unbind(id) return Keys.Rebind(id, 0, true) end

function Keys.Reset(id)
    local d = Keys._defs[id]
    if not d then return false end
    ensureLoaded()
    Keys._binds[id] = nil
    dirty = true
    save()
    hook.Run("OGP.KeyBindingChanged", id, d.default)
    return true
end

-- The name of the button for display ("I", "F1"), or "None".
function Keys.GetBindingName(id)
    local code = Keys.GetBinding(id)
    if not code or code == 0 then return "None" end
    return string.upper(input.GetKeyName(code) or tostring(code))
end

hook.Add("InitPostEntity", "OGP.Keys.Load", ensureLoaded)

-- Console: usable as soon as a key exists, before any menu is built on top -----------------------

local function keyLabel(code)
    return string.upper(input.GetKeyName(code) or tostring(code))
end

OGP.Commands.Register("ogp_keys", {
    help = "List and change key bindings",
    subcommands = {
        list = {
            help = "List every key action, its button and any conflict",
            run = function(ctx)
                ensureLoaded()
                local list = Keys.List()
                if #list == 0 then ctx.Reply("No keys registered.") return end
                for _, key in ipairs(list) do
                    ctx.Reply("%-34s %-8s %s", key.id, Keys.GetBindingName(key.id), key.name)
                end
                for code, ids in pairs(Keys.GetConflicts()) do
                    ctx.Reply("Conflict on %s: %s", keyLabel(code), table.concat(ids, ", "))
                end
            end,
        },
        bind = {
            help = "Assign a key to an action",
            usage = "<id> <key> [force]",
            run = function(ctx, args)
                local id, keyName = args[1], args[2]
                if not id or not keyName then ctx.Reply("Usage: ogp_keys bind <id> <key> [force]") return end

                local code = input.GetKeyCode(keyName)
                if code == 0 then ctx.Reply("Unknown key '%s' (use 'ogp_keys unbind' to remove a binding).", keyName) return end

                local ok, others, err = Keys.Rebind(id, code, args[3] == "force")
                if ok then
                    ctx.Reply("%s is now %s.", id, Keys.GetBindingName(id))
                elseif err then
                    ctx.Reply("%s.", err)
                else
                    ctx.Reply("%s is already used by: %s (add 'force' to share it).", keyLabel(code), table.concat(others, ", "))
                end
            end,
        },
        unbind = {
            help = "Remove the key from an action",
            usage = "<id>",
            run = function(ctx, args)
                if not args[1] then ctx.Reply("Usage: ogp_keys unbind <id>") return end
                local ok, _, err = Keys.Unbind(args[1])
                ctx.Reply(ok and "%s is now unbound." or "%s.", ok and args[1] or (err or "failed"))
            end,
        },
        reset = {
            help = "Go back to the default key of an action",
            usage = "<id>",
            run = function(ctx, args)
                if not args[1] then ctx.Reply("Usage: ogp_keys reset <id>") return end
                if Keys.Reset(args[1]) then
                    ctx.Reply("%s is back to %s.", args[1], Keys.GetBindingName(args[1]))
                else
                    ctx.Reply("Unknown key '%s'.", args[1])
                end
            end,
        },
    },
})
