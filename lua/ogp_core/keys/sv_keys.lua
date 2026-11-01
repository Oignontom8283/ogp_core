local Keys = OGP.Keys

util.AddNetworkString("ogp_keys_sync")
util.AddNetworkString("ogp_key")

local BATCH_SIZE = 32
local BUCKET_SIZE = 40       -- key events a player can burst
local BUCKET_REFILL = 20     -- key events per second a player can sustain

Keys._held = Keys._held or {}   -- player -> { [netId] = true } for keys currently held
local buckets = {}

local function writeDef(d)
    net.WriteUInt(d.netId, 16)
    net.WriteString(d.id)
    net.WriteString(d.name)
    net.WriteString(d.description)
    net.WriteString(d.category)
    net.WriteString(d.addon)
    net.WriteUInt(d.default, 8)
    net.WriteBool(Keys._ServerHandled(d))
end

local function sendDefs(target, defs)
    for first = 1, #defs, BATCH_SIZE do
        local count = math.min(BATCH_SIZE, #defs - first + 1)
        net.Start("ogp_keys_sync")
        net.WriteUInt(count, 8)
        for i = first, first + count - 1 do writeDef(defs[i]) end
        net.Send(target)
    end
end

local function sortedDefs()
    local defs = {}
    for _, d in pairs(Keys._defs) do defs[#defs + 1] = d end
    table.sort(defs, function(a, b) return a.netId < b.netId end)
    return defs
end

-- New or updated keys reach the players that already have the list; the others get everything
-- when their client asks.
Keys._OnChanged = function(d)
    local targets = {}
    for _, ply in ipairs(player.GetAll()) do
        if OGP.Net.IsReady(ply) then targets[#targets + 1] = ply end
    end
    if #targets > 0 then sendDefs(targets, { d }) end
end

OGP.Net.OnReady("ogp_keys", function(ply)
    sendDefs(ply, sortedDefs())
end)

local function allow(ply)
    local now = SysTime()
    local bucket = buckets[ply]
    if not bucket then
        bucket = { tokens = BUCKET_SIZE, time = now }
        buckets[ply] = bucket
    end
    bucket.tokens = math.min(BUCKET_SIZE, bucket.tokens + (now - bucket.time) * BUCKET_REFILL)
    bucket.time = now
    if bucket.tokens < 1 then return false end
    bucket.tokens = bucket.tokens - 1
    return true
end

-- Runs the server side of a key as if `ply` had pressed it (down = true) or released it (down = false).
-- This is what a player's key press does once it reaches the server; code can call it too, for a bot or
-- a test. Returns false when the key does not exist, has nothing to run on the server, or CanUse refuses.
function Keys.Trigger(ply, id, down)
    local d = Keys._defs[id]
    if not IsValid(ply) or not d or not Keys._ServerHandled(d) then return false end

    local held = Keys._held[ply]
    if not held then
        held = {}
        Keys._held[ply] = held
    end

    if down then
        if held[d.netId] then return false end
        if d.CanUse then
            local ok, allowed = pcall(d.CanUse, ply)
            if not ok then
                OGP.Log.Error("key '%s' CanUse failed: %s", d.id, tostring(allowed))
                return false
            end
            if not allowed then return false end
        end
        held[d.netId] = true
        if d.OnPress then Keys._Call(d, d.OnPress, ply) end
    else
        if not held[d.netId] then return false end
        held[d.netId] = nil
        if d.OnRelease then Keys._Call(d, d.OnRelease, ply) end
    end
    return true
end

net.Receive("ogp_key", function(_, ply)
    if not IsValid(ply) or not allow(ply) then return end

    local d = Keys._byNetId[net.ReadUInt(16)]
    local down = net.ReadBool()
    if d then Keys.Trigger(ply, d.id, down) end
end)

-- A player who leaves while holding a key releases it, so handlers never stay "held".
hook.Add("PlayerDisconnected", "OGP.Keys", function(ply)
    for netId in pairs(Keys._held[ply] or {}) do
        local d = Keys._byNetId[netId]
        if d and d.OnRelease then Keys._Call(d, d.OnRelease, ply) end
    end
    Keys._held[ply] = nil
    buckets[ply] = nil
end)
