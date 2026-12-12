-- The commands of the moderators: /kick /ban /unban /bans /warn /warnings /mute /unmute /gag /ungag /history /seen (ogp_kick... in the
-- console). Each is behind its own permission, and a player above the caller's immunity cannot be touched.

local Commands, Mod = OGP.Commands, OGP.Mod
local Duration = OGP.Values.Duration

local function reasonOf(a) return a.reason end

local function can(ctx, target)
    local ok, why = Mod.CanAct(ctx.ply, target)
    if not ok then ctx.Reply("Refused: %s.", why) end
    return ok
end

local function ago(t) return t and tostring(Duration.New(math.max(0, os.time() - t))) .. " ago" or "-" end

Commands.Register("ogp_kick", {
    help = "Kick a player", permission = "ogp_core.mod.kick",
    args = { { "who", "player", self = false }, { "reason", "text", optional = true } },
    run = function(ctx, a)
        if not can(ctx, a.who) then return end
        local ok, why = Mod.Kick(a.who, { actor = ctx.ply, reason = a.reason })
        if not ok then ctx.Reply("%s", why) end
    end,
})

Commands.Register("ogp_ban", {
    help = "Ban a player, here or away (a duration like 30m, 7d, perm)", permission = "ogp_core.mod.ban",
    args = { { "who", "offline" }, { "length", "duration", unit = "m" }, { "reason", "text", optional = true } },
    run = function(ctx, a)
        if not can(ctx, a.who) then return end
        local ok, why = Mod.Ban(a.who, { actor = ctx.ply, length = a.length, reason = a.reason })
        ctx.Reply(ok and "Banned %s %s." or "%s", ok and OGP.Players.Seen.Get(a.who.id) and OGP.Players.Seen.Get(a.who.id).name or a.who.id, ok and (a.length:IsPermanent() and "permanently" or ("for " .. tostring(a.length))) or why)
    end,
})

Commands.Register("ogp_unban", {
    help = "Lift a ban", permission = "ogp_core.mod.unban",
    args = { { "who", "offline" }, { "reason", "text", optional = true } },
    run = function(ctx, a)
        local ok, why = Mod.Unban(a.who, { actor = ctx.ply, reason = a.reason })
        ctx.Reply(ok and "Done." or "%s", why)
    end,
})

Commands.Register("ogp_bans", {
    help = "The bans that count now", permission = "ogp_core.mod.view",
    args = { { "page", "int", optional = true, default = 1, min = 1 } },
    run = function(ctx, a)
        local list = Mod.ActiveBans()
        local per = 12
        local pages = math.max(1, math.ceil(#list / per))
        if #list == 0 then ctx.Reply("Nobody is banned.") return end
        ctx.Reply("%d ban(s), page %d/%d:", #list, math.min(a.page, pages), pages)
        for i = (math.min(a.page, pages) - 1) * per + 1, math.min(#list, math.min(a.page, pages) * per) do
            local e = list[i]
            ctx.Reply("  %s (%s)  %s  by %s  %s", e.name or e.player, e.player,
                e.expires and ("until " .. os.date("%Y-%m-%d %H:%M", e.expires)) or "forever", e.actor_name or "-", e.reason or "")
        end
    end,
})

Commands.Register("ogp_warn", {
    help = "Warn a player; enough warnings kick, then ban", permission = "ogp_core.mod.warn",
    args = { { "who", "player", self = false }, { "reason", "text" } },
    run = function(ctx, a)
        if not can(ctx, a.who) then return end
        local _, _, count = Mod.Warn(a.who, { actor = ctx.ply, reason = a.reason })
        ctx.Reply("Warned %s (%d active).", a.who:GetName(), count or 0)
    end,
})

Commands.Register("ogp_warnings", {
    help = "How many warnings count against you, or against a player", args = { { "who", "offline", optional = true } },
    run = function(ctx, a)
        local who = a.who
        if who and (not ctx.ply or who.id ~= ctx.ply:SteamID64()) and ctx.ply and not OGP.Permissions.Has(ctx.ply, "ogp_core.mod.view") then
            ctx.Reply("You need the permission ogp_core.mod.view to see the warnings of others.")
            return
        end
        who = who or (ctx.ply and OGP.Players.GetByEntity(ctx.ply))
        if not who then ctx.Reply("Name a player.") return end
        ctx.Reply("%s has %d active warning(s).", who.id, Mod.CountWarnings(who))
    end,
})

local function sanction(name, help, fn, durations)
    Commands.Register("ogp_" .. name, {
        help = help, permission = "ogp_core.mod.mute",
        args = durations and { { "who", "players", self = false }, { "length", "duration", unit = "m", optional = true }, { "reason", "text", optional = true } }
            or { { "who", "players", self = false } },
        run = function(ctx, a)
            for _, p in ipairs(a.who) do
                local ok, why = fn(p, { actor = ctx.ply, length = a.length, reason = a.reason })
                ctx.Reply(ok and "%s: done." or "%s: %s", p:GetName(), why)
            end
        end,
    })
end
sanction("mute", "Take the chat away from players (a duration like 10m, 1h, perm)", Mod.Mute, true)
sanction("unmute", "Give the chat back", Mod.Unmute)
sanction("gag", "Take the voice away from players", Mod.Gag, true)
sanction("ungag", "Give the voice back", Mod.Ungag)

Commands.Register("ogp_history", {
    help = "Everything that was done to a player", permission = "ogp_core.mod.view",
    args = { { "who", "offline" } },
    run = function(ctx, a)
        Mod.History(a.who, function(rows, err)
            if not rows then ctx.Reply("Could not read: %s", tostring(err)) return end
            if #rows == 0 then ctx.Reply("Nothing was ever done to %s.", a.who.id) return end
            ctx.Reply("%d sanction(s) for %s:", #rows, a.who.id)
            for _, e in ipairs(rows) do
                ctx.Reply("  %-6s %s by %s%s  %s", e.kind, ago(e.created), e.actor_name or "-",
                    e.active and (e.expires and (" (until " .. os.date("%Y-%m-%d %H:%M", e.expires) .. ")") or " (active)") or "", e.reason or "")
            end
        end, 15)
    end,
})

Commands.Register("ogp_seen", {
    help = "When a player was last here, and how long they played", permission = "ogp_core.mod.view",
    args = { { "who", "offline" } },
    run = function(ctx, a)
        local s = OGP.Players.Seen.Get(a.who.id)
        if not s then ctx.Reply("%s was never seen here.", a.who.id) return end
        ctx.Reply("%s (%s): first %s, last %s, %s played over %d visit(s).", s.name, s.id, ago(s.first), ago(s.last), tostring(Duration.New(s.seconds)), s.connects)
    end,
})
