-- The commands about the server itself: /status (how it is doing), /addons (what is installed), /map (change the map).

local Commands, Permissions = OGP.Commands, OGP.Permissions
local Duration = OGP.Values.Duration

OGP.Log.Category("admin.map", { description = "The map was changed from a command" })
Permissions.Register("ogp_core.server", { description = "Change the map and see how the server is doing (/map, /status)" })

Commands.Register("ogp_status", {
    help = "How the server is doing", permission = "ogp_core.server",
    run = function(ctx)
        local s = OGP.Perf and OGP.Perf.GetStats() or {}
        ctx.Reply("OGP %s on %s, %d/%d players, %d entities, up %s.", OGP.Version, s.map or game.GetMap(), s.players or #player.GetAll(),
            s.maxPlayers or game.MaxPlayers(), s.entities or 0, tostring(Duration.New(math.floor(CurTime()))))
        if s.tickRate then
            ctx.Reply("Tick %.0f/s (%.0f measured), frame %.1f ms (worst %.1f), Lua memory %.1f MB.", s.tickRate, s.measuredRate, s.frameAvgMs, s.frameWorstMs, s.luaMemoryKB / 1024)
        end
        ctx.Reply("Database: %s.", OGP.DB.Driver())
        if OGP.Tickets then
            local t = OGP.Tickets.CountActive()
            ctx.Reply("Tickets waiting: %d, taken: %d. Bans: %d.", t.open, t.claimed, OGP.Mod and #OGP.Mod.ActiveBans() or 0)
        end
    end,
})

Commands.Register("ogp_addons", {
    help = "The addons of OGP that are installed", permission = "ogp_core.server",
    run = function(ctx)
        for _, a in ipairs(OGP.Addon.List()) do
            ctx.Reply("  %-18s %s%s", a.id, a.version or "?", a.name ~= a.id and ("  " .. a.name) or "")
            for _, m in ipairs(OGP.Modules.List()) do
                if m.addon == a.id then
                    ctx.Reply("      %-14s %s%s", m.id, m.loaded and "on" or "off", m.restart and (" (" .. (m.setting and "on" or "off") .. " after a restart)") or "")
                end
            end
        end
    end,
})

Commands.Register("ogp_map", {
    help = "Change the map (after a few seconds, everybody is told)", permission = "ogp_core.server",
    args = { { "map", "map" }, { "seconds", "int", optional = true, default = 5, min = 0, max = 300 } },
    confirm = function(ctx, a) return "The server will change to " .. a.map .. "." end,
    run = function(ctx, a)
        for _, ply in ipairs(player.GetAll()) do ply:ChatPrint(string.format("Changing the map to %s in %d second(s).", a.map, a.seconds)) end
        OGP.Log.Write("admin.map", { actor = ctx.ply, data = { map = a.map } })
        timer.Simple(a.seconds, function() RunConsoleCommand("changelevel", a.map) end)
    end,
})

Commands.Register("ogp_commands", {
    help = "The commands you may use (type a word to search them)",
    args = { { "search", "word", optional = true } },
    run = function(ctx, a)
        if not ctx.ply then ctx.Reply("From the console: ogp_help.") return end
        local prefix = OGP.Config.File("ogp_core").chat_prefix
        local list = {}
        for _, e in ipairs(Commands.ListFor(ctx.ply)) do if not e.x then list[#list + 1] = { id = e.n, help = e.h } end end
        if a.search then list = OGP.Fuzzy.Rank(a.search, list, function(c) return c.id end) end
        if #list == 0 then ctx.Reply("No command like that.") return end
        for i = 1, math.min(#list, 25) do
            local e = list[i].item or list[i]
            ctx.Reply("  %s%-14s %s", prefix, e.id, e.help)
        end
        if #list > 25 then ctx.Reply("... and %d more: type a word to search.", #list - 25) end
    end,
})
