OGP.Net = OGP.Net or {}
local Net = OGP.Net

Net._listeners = Net._listeners or {} -- id -> function(ply)
Net._ready = Net._ready or {}         -- server: players whose client has finished loading

if SERVER then
    util.AddNetworkString("ogp_ready")

    local function notify(id, fn, ply)
        local ok, err = pcall(fn, ply)
        if not ok then OGP.Log.Error("ready listener '%s' failed: %s", id, tostring(err)) end
    end

    local function sortedIds()
        local ids = {}
        for id in pairs(Net._listeners) do ids[#ids + 1] = id end
        table.sort(ids)
        return ids
    end

    -- Runs fn(ply) for every client once it has loaded OGP, including clients that are already
    -- ready when the listener is added. Registering the same id again replaces the listener.
    function Net.OnReady(id, fn)
        Net._listeners[id] = fn
        for ply in pairs(Net._ready) do
            if IsValid(ply) then notify(id, fn, ply) end
        end
    end

    function Net.IsReady(ply)
        return Net._ready[ply] == true
    end

    net.Receive("ogp_ready", function(_, ply)
        if not IsValid(ply) or Net._ready[ply] then return end
        Net._ready[ply] = true
        for _, id in ipairs(sortedIds()) do notify(id, Net._listeners[id], ply) end
    end)

    hook.Add("PlayerDisconnected", "OGP.Net", function(ply)
        Net._ready[ply] = nil
    end)
else
    hook.Add("InitPostEntity", "OGP.Net", function()
        net.Start("ogp_ready")
        net.SendToServer()
    end)
end
