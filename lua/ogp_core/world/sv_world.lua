OGP.World = OGP.World or {}
local World = OGP.World

local MAX_GRAVITY = 10000

-- A summary of the server: map, gamemode, players, entities, gravity.
function World.GetInfo()
    local things = 0
    for _, ent in ipairs(ents.GetAll()) do
        if not ent:IsPlayer() then things = things + 1 end
    end
    return {
        map = game.GetMap(),
        gamemode = engine.ActiveGamemode(),
        players = #player.GetAll(),
        maxPlayers = game.MaxPlayers(),
        entities = things,
        gravity = World.GetGravity(),
    }
end

function World.GetGravity()
    local convar = GetConVar("sv_gravity")
    return convar and convar:GetFloat() or 600
end

function World.SetGravity(value)
    if type(value) ~= "number" or value ~= value or value < 0 or value > MAX_GRAVITY then
        error("gravity must be a number between 0 and " .. MAX_GRAVITY, 2)
    end
    RunConsoleCommand("sv_gravity", tostring(value))
end

-- Resets the map: removes everything that was created since it loaded.
function World.Cleanup()
    game.CleanUpMap()
end

-- Shows a message in every player's chat.
function World.Announce(message)
    PrintMessage(HUD_PRINTTALK, tostring(message))
end

local P = OGP.Permissions
P.Register("ogp.world.info", { description = "See server and map information", default = "admin" })
P.Register("ogp.world.manage", { description = "Change gravity, clean up the map, announce", default = "admin" })

OGP.Commands.Register("ogp_world", {
    help = "Inspect and manage the map",
    subcommands = {
        info = {
            help = "Show the map, gamemode, players and entity count", perm = "ogp.world.info",
            run = function(ctx)
                local info = World.GetInfo()
                ctx.Reply("Map %s, gamemode %s", info.map, info.gamemode)
                ctx.Reply("%d/%d players, %d entities, gravity %g", info.players, info.maxPlayers, info.entities, info.gravity)
            end,
        },
        gravity = {
            help = "Show or set the gravity", usage = "[value]", perm = "ogp.world.manage",
            run = function(ctx, args)
                if not args[1] then ctx.Reply("Gravity is %g.", World.GetGravity()) return end
                local value = tonumber(args[1])
                if not value then ctx.Reply("The gravity must be a number.") return end
                local ok, err = pcall(World.SetGravity, value)
                ctx.Reply(ok and "Gravity set to %g." or "%s", ok and value or string.gsub(tostring(err), "^.-:%d+: ", ""))
            end,
        },
        cleanup = {
            help = "Reset the map, removing everything created since it loaded", perm = "ogp.world.manage",
            run = function(ctx)
                World.Cleanup()
                ctx.Reply("Map cleaned up.")
            end,
        },
        say = {
            help = "Announce a message in every player's chat", usage = "<message>", perm = "ogp.world.manage",
            run = function(ctx, args)
                if not args[1] then ctx.Reply("Usage: ogp_world say <message>") return end
                World.Announce(table.concat(args, " "))
            end,
        },
    },
})
