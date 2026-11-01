local Commands = OGP.Commands

util.AddNetworkString("ogp_commands_sync")

local function send(target, name)
    local info = Commands.Describe(name)
    if not info then return end

    net.Start("ogp_commands_sync")
    net.WriteString(info.name)
    net.WriteString(info.help)
    net.WriteString(info.usage)
    net.WriteUInt(#info.subs, 8)
    for _, sub in ipairs(info.subs) do
        net.WriteString(sub.name)
        net.WriteString(sub.help)
        net.WriteString(sub.usage)
    end
    net.Send(target)
end

-- Clients learn the server's commands so their ogp_help is complete.
OGP.Net.OnReady("ogp_commands", function(ply)
    local list = {}
    for name, def in pairs(Commands._defs) do
        if not def.suspended then list[#list + 1] = name end
    end
    table.sort(list)
    for _, name in ipairs(list) do send(ply, name) end
end)

Commands._OnRegistered = function(name)
    local targets = {}
    for _, ply in ipairs(player.GetAll()) do
        if OGP.Net.IsReady(ply) then targets[#targets + 1] = ply end
    end
    if #targets > 0 then send(targets, name) end
end

-- There is no permission system for now: anyone who can reach the console can run every command.
hook.Add("OGP.Ready", "OGP.Commands.Warning", function()
    OGP.Log.Warn("OGP has no permission system yet: every player can run OGP commands. Only use it on a server you trust.")
end)
