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

hook.Add("InitPostEntity", "OGP.Keys", function()
    net.Start("ogp_keys_ready")
    net.SendToServer()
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
