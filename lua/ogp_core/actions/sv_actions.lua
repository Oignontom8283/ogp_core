-- Console (suspended for now) ----------------------------------------------------------------------

OGP.Commands.Register("ogp_actions", {
    help = "List and run the actions that addons offer",
    suspended = true,
    subcommands = {
        list = {
            help = "List the actions and the key that triggers each", usage = "[addon]",
            run = function(ctx, args)
                local list = OGP.Actions.List(args[1])
                for _, a in ipairs(list) do ctx.Reply("%-28s %s", a.id, a.help) end
                ctx.Reply("%d actions.", #list)
            end,
        },
        run = {
            help = "Run an action as yourself", usage = "<addon.action>",
            run = function(ctx, args)
                if not args[1] or not OGP.Actions.Get(args[1]) then ctx.Reply("Unknown action. Try: ogp_actions list") return end
                if not ctx.ply then ctx.Reply("Actions run as a player: use this from a player's console.") return end
                local message = OGP.Actions.Run(args[1], OGP.Players.GetByEntity(ctx.ply))
                if message then ctx.Reply("%s", message) end
            end,
        },
    },
})
