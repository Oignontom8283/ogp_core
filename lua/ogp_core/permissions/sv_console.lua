-- The console command of ranks and permissions (suspended for now, like every new command: the functions are the way in).
--   ogp_rank list | show <rank> | create <rank> [name] | delete <rank> | inherit <rank> <rank|none> | immunity <rank> <n>
--   ogp_rank allow|refuse|unset <rank> <permission> | set <player> <rank|everyone> | grant|deny|forget <player> <permission>
--   ogp_rank check <player> <permission>

local Permissions, Ranks = OGP.Permissions, OGP.Ranks

local function result(ctx, ok, why, done)
    if ok then ctx.Reply(done) else ctx.Reply("Refused: %s", tostring(why)) end
end

-- Only whoever has ogp_core.ranks (the console and the owner of the game always do) manages ranks; `list` and `check` are open.
local function guard(run)
    return function(ctx, args)
        if ctx.ply and not Permissions.Has(ctx.ply, "ogp_core.ranks") then
            ctx.Reply("You need the permission ogp_core.ranks.")
            return
        end
        return run(ctx, args)
    end
end

local function onePlayer(ctx, query)
    local found = OGP.Players.Find(query or "", ctx.ply)
    if #found ~= 1 then ctx.Reply(#found == 0 and "No such player." or "Several players match.") return nil end
    return found[1]
end

OGP.Commands.Register("ogp_rank", {
    help = "Ranks and permissions",
    suspended = true,
    subcommands = {
        list = { help = "The ranks", run = function(ctx)
            for _, rank in ipairs(Ranks.GetAll()) do
                ctx.Reply("%s (%s) immunity %d%s: %s", rank.id, rank.name, rank.immunity, rank.inherits and (", inherits " .. rank.inherits) or "",
                    #rank.permissions > 0 and table.concat(rank.permissions, " ") or "-")
            end
        end },
        create = { help = "Create a rank", usage = "<rank> [name]", run = guard(function(ctx, args)
            result(ctx, Ranks.Create(args[1] or "", { name = args[2] }), nil, "Created.")
        end) },
        delete = { help = "Delete a rank", usage = "<rank>", run = guard(function(ctx, args)
            local ok, why = Ranks.Delete(args[1])
            result(ctx, ok, why, "Deleted.")
        end) },
        inherit = { help = "What a rank inherits from", usage = "<rank> <rank|none>", run = guard(function(ctx, args)
            local ok, why = Ranks.Edit(args[1], { inherits = (args[2] == "none" or not args[2]) and false or args[2] })
            result(ctx, ok, why, "Done.")
        end) },
        immunity = { help = "The immunity of a rank", usage = "<rank> <n>", run = guard(function(ctx, args)
            local ok, why = Ranks.Edit(args[1], { immunity = tonumber(args[2]) })
            result(ctx, ok, why, "Done.")
        end) },
        allow = { help = "A rank gets a permission", usage = "<rank> <permission>", run = guard(function(ctx, args)
            local ok, why = Ranks.Allow(args[1], args[2])
            result(ctx, ok, why, "Done.")
        end) },
        refuse = { help = "A rank is refused a permission", usage = "<rank> <permission>", run = guard(function(ctx, args)
            local ok, why = Ranks.Refuse(args[1], args[2])
            result(ctx, ok, why, "Done.")
        end) },
        unset = { help = "A rank no longer says anything about a permission", usage = "<rank> <permission>", run = guard(function(ctx, args)
            local ok, why = Ranks.Unset(args[1], args[2])
            result(ctx, ok, why, "Done.")
        end) },
        set = { help = "Give a player a rank", usage = "<player> <rank|everyone>", run = guard(function(ctx, args)
            local player = onePlayer(ctx, args[1])
            if not player then return end
            if not Permissions.CanTarget(ctx.ply, player:GetEntity()) then ctx.Reply("Refused: their immunity is above yours.") return end
            local ok, why = Permissions.SetRank(player, args[2])
            result(ctx, ok, why, "Done.")
        end) },
        grant = { help = "Give a player a permission", usage = "<player> <permission>", run = guard(function(ctx, args)
            local player = onePlayer(ctx, args[1])
            if not player then return end
            local ok, why = Permissions.Grant(player, args[2])
            result(ctx, ok, why, "Done.")
        end) },
        deny = { help = "Refuse a player a permission", usage = "<player> <permission>", run = guard(function(ctx, args)
            local player = onePlayer(ctx, args[1])
            if not player then return end
            local ok, why = Permissions.Refuse(player, args[2])
            result(ctx, ok, why, "Done.")
        end) },
        forget = { help = "Forget what was given or refused to a player", usage = "<player> <permission>", run = guard(function(ctx, args)
            local player = onePlayer(ctx, args[1])
            if not player then return end
            local ok, why = Permissions.Unset(player, args[2])
            result(ctx, ok, why, "Done.")
        end) },
        check = { help = "Does a player have a permission?", usage = "<player> <permission>", run = function(ctx, args)
            local player = onePlayer(ctx, args[1])
            if not player then return end
            ctx.Reply("%s (%s): %s", player:GetName(), Permissions.GetRank(player), Permissions.Allows(player:GetEntity(), args[2] or "") and "yes" or "no")
        end },
    },
})
