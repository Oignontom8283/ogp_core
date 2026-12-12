local Objects = OGP.Objects

-- The world is a single object, OGP.World, of the class OGP.WorldClass. Addons can give it sections and
-- properties like any other object:
--   OGP.World:RegisterFacet("weather", function(world) return {...} end)
--   OGP.World:SetProperty("my_addon.night", true)
local WorldClass = OGP.WorldClass or Objects.NewClass("World", OGP.Object)
OGP.WorldClass = WorldClass
OGP.World = OGP.World or WorldClass:New({ id = "world" })

local MAX_GRAVITY = 10000

-- World:RegisterFacet works on the object itself, since there is only one world.
function WorldClass:RegisterFacet(name, factory)
    return Objects.RegisterFacet(WorldClass, name, factory)
end

-- A summary of the server: map, gamemode, players, entities, gravity.
function WorldClass:GetInfo()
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
        gravity = self:GetGravity(),
    }
end

function WorldClass:GetGravity()
    local convar = GetConVar("sv_gravity")
    return convar and convar:GetFloat() or 600
end

function WorldClass:SetGravity(value)
    if type(value) ~= "number" or value ~= value or value < 0 or value > MAX_GRAVITY then
        error("gravity must be a number between 0 and " .. MAX_GRAVITY, 2)
    end
    RunConsoleCommand("sv_gravity", tostring(value))
end

-- Resets the map: removes everything that was created since it loaded.
function WorldClass:Cleanup()
    game.CleanUpMap()
end

-- Shows a message in every player's chat.
function WorldClass:Announce(message)
    PrintMessage(HUD_PRINTTALK, tostring(message))
end

-- Console (suspended for now) ----------------------------------------------------------------------

OGP.Commands.Register("ogp_world", {
    help = "Inspect and manage the map",
    permission = "ogp_core.world",
    subcommands = {
        info = {
            help = "Show the map, gamemode, players and entity count",
            run = function(ctx)
                local info = OGP.World:GetInfo()
                ctx.Reply("Map %s, gamemode %s", info.map, info.gamemode)
                ctx.Reply("%d/%d players, %d entities, gravity %g", info.players, info.maxPlayers, info.entities, info.gravity)
            end,
        },
        gravity = {
            help = "Show or set the gravity", usage = "[value]",
            run = function(ctx, args)
                if not args[1] then ctx.Reply("Gravity is %g.", OGP.World:GetGravity()) return end
                local value = tonumber(args[1])
                if not value then ctx.Reply("The gravity must be a number.") return end
                local ok, err = pcall(OGP.World.SetGravity, OGP.World, value)
                ctx.Reply(ok and "Gravity set to %g." or "%s", ok and value or string.gsub(tostring(err), "^.-:%d+: ", ""))
            end,
        },
        cleanup = {
            help = "Reset the map, removing everything created since it loaded",
            run = function(ctx)
                OGP.World:Cleanup()
                ctx.Reply("Map cleaned up.")
            end,
        },
        say = {
            help = "Announce a message in every player's chat", usage = "<message>",
            run = function(ctx, args)
                if not args[1] then ctx.Reply("Usage: ogp_world say <message>") return end
                OGP.World:Announce(table.concat(args, " "))
            end,
        },
    },
})
