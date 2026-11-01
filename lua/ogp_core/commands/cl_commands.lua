local Commands = OGP.Commands

net.Receive("ogp_commands_sync", function()
    local info = { name = net.ReadString(), help = net.ReadString(), usage = net.ReadString(), perm = net.ReadString(), subs = {} }
    for _ = 1, net.ReadUInt(8) do
        info.subs[#info.subs + 1] = {
            name = net.ReadString(), help = net.ReadString(), usage = net.ReadString(), perm = net.ReadString(),
        }
    end
    Commands._remote[info.name] = info
end)
