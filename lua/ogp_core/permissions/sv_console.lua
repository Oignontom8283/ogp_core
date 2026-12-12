-- The command of ranks and permissions: ogp_rank in the console, /rank in the chat.
--   rank list | show <rank> | create <rank> [name] | delete <rank> | inherit <rank> <rank|none> | immunity <rank> <n>
--   rank allow|refuse|unset <rank> <permission> | set <player> <rank> | grant|deny|forget <player> <permission> | check <player> <permission>
-- Whoever has ogp_core.ranks manages ranks (the console and the owner of the game always do); `list`, `show` and `check` are open.

local Permissions, Ranks = OGP.Permissions, OGP.Ranks

local function result(ctx, ok, why, done)
    if ok then ctx.Reply("%s", done) else ctx.Reply("Refused: %s", tostring(why)) end
end

local function manage(spec)
    spec.permission = "ogp_core.ranks"
    return spec
end

local function rankLine(rank)
    return string.format("%s (%s) immunity %d%s: %s", rank.id, rank.name, rank.immunity, rank.inherits and (", inherits " .. rank.inherits) or "",
        #rank.permissions > 0 and table.concat(rank.permissions, " ") or "-")
end

local function told(ctx, text)
    if OGP.Commands.Staff then OGP.Commands.Staff((ctx.ply and ctx.ply:Nick() or "the console") .. " " .. text, ctx.ply) end
end

OGP.Commands.Register("ogp_rank", {
    help = "Ranks and permissions",
    subcommands = {
        list = { help = "The ranks", run = function(ctx)
            for _, rank in ipairs(Ranks.GetAll()) do ctx.Reply("%s", rankLine(rank)) end
        end },
        show = { help = "One rank and what it allows", args = { { "rank", "rank" } }, run = function(ctx, a)
            ctx.Reply("%s", rankLine(a.rank))
            local members = {}
            for _, p in ipairs(OGP.Players.GetAll()) do
                if Permissions.GetRank(p) == a.rank.id then members[#members + 1] = p:GetName() end
            end
            ctx.Reply("Connected members: %s", #members > 0 and table.concat(members, ", ") or "-")
        end },
        create = manage({ help = "Create a rank", args = { { "rank", "word", pattern = "^[a-z][a-z0-9_]*$", patternHelp = "lowercase letters, digits and underscores" },
                { "name", "text", optional = true } },
            run = function(ctx, a)
                local ok, why = Ranks.Create(a.rank, { name = a.name })
                result(ctx, ok, why, "Created.")
                if ok then told(ctx, "created the rank " .. a.rank) end
            end }),
        delete = manage({ help = "Delete a rank", args = { { "rank", "rank" } },
            confirm = function(ctx, a) return "The rank " .. a.rank.id .. " will be deleted; its members fall back to everyone." end,
            run = function(ctx, a)
                local ok, why = Ranks.Delete(a.rank.id)
                result(ctx, ok, why, "Deleted.")
                if ok then told(ctx, "deleted the rank " .. a.rank.id) end
            end }),
        inherit = manage({ help = "What a rank inherits from", args = { { "rank", "rank" }, { "from", "rank", optional = true } },
            run = function(ctx, a)
                local ok, why = Ranks.Edit(a.rank.id, { inherits = a.from and a.from.id or false })
                result(ctx, ok, why, "Done.")
            end }),
        immunity = manage({ help = "The immunity of a rank", args = { { "rank", "rank" }, { "n", "int", min = 0, max = 1000 } },
            run = function(ctx, a)
                local ok, why = Ranks.Edit(a.rank.id, { immunity = a.n })
                result(ctx, ok, why, "Done.")
            end }),
        allow = manage({ help = "A rank gets a permission (a.b, a.* or *)", args = { { "rank", "rank" }, { "permission", "word" } },
            run = function(ctx, a)
                local ok, why = Ranks.Allow(a.rank.id, a.permission)
                result(ctx, ok, why, "Done.")
                if ok then told(ctx, "gave " .. a.permission .. " to the rank " .. a.rank.id) end
            end }),
        refuse = manage({ help = "A rank is refused a permission", args = { { "rank", "rank" }, { "permission", "word" } },
            run = function(ctx, a)
                local ok, why = Ranks.Refuse(a.rank.id, a.permission)
                result(ctx, ok, why, "Done.")
            end }),
        unset = manage({ help = "A rank no longer says anything about a permission", args = { { "rank", "rank" }, { "permission", "word" } },
            run = function(ctx, a)
                local ok, why = Ranks.Unset(a.rank.id, a.permission)
                result(ctx, ok, why, "Done.")
            end }),
        set = manage({ help = "Give a player a rank (everyone: none)", args = { { "player", "offline" }, { "rank", "rank" } },
            run = function(ctx, a)
                local entity = a.player.GetEntity and a.player:IsOnline() and a.player:GetEntity() or nil
                if entity and not Permissions.CanTarget(ctx.ply, entity) then ctx.Reply("Refused: their immunity is above yours.") return end
                if ctx.ply and a.rank.immunity > Permissions.GetImmunity(ctx.ply) then ctx.Reply("Refused: that rank is above yours.") return end
                local ok, why = Permissions.SetRank(a.player, a.rank.id)
                result(ctx, ok, why, "Done.")
                if ok then told(ctx, "gave the rank " .. a.rank.id .. " to " .. (entity and entity:Nick() or a.player.id), ctx.ply) end
            end }),
        grant = manage({ help = "Give a player a permission", args = { { "player", "player" }, { "permission", "word" } },
            run = function(ctx, a)
                local ok, why = Permissions.Grant(a.player, a.permission)
                result(ctx, ok, why, "Done.")
            end }),
        deny = manage({ help = "Refuse a player a permission", args = { { "player", "player" }, { "permission", "word" } },
            run = function(ctx, a)
                local ok, why = Permissions.Refuse(a.player, a.permission)
                result(ctx, ok, why, "Done.")
            end }),
        forget = manage({ help = "Forget what was given or refused to a player", args = { { "player", "player" }, { "permission", "word" } },
            run = function(ctx, a)
                local ok, why = Permissions.Unset(a.player, a.permission)
                result(ctx, ok, why, "Done.")
            end }),
        check = { help = "Does a player have a permission?", args = { { "player", "player", immunity = false }, { "permission", "permission" } },
            run = function(ctx, a)
                ctx.Reply("%s (%s): %s", a.player:GetName(), Permissions.GetRank(a.player), Permissions.Allows(a.player:GetEntity(), a.permission) and "yes" or "no")
            end },
    },
})
