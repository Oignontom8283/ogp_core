return function(T, Mock, root)
    local function setup()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        return world, server, server.env
    end

    local function origin(env) return env.Vector(0, 0, 0) end

    T.test("props are created from valid models and can be frozen", function()
        local _, _, env = setup()
        local Props = env.OGP.Props
        local prop = Props.Spawn("models/props_c17/oildrum001.mdl", env.Vector(0, 0, 0), nil, { freeze = true })
        T.truthy(prop)
        T.eq(prop:GetModel(), "models/props_c17/oildrum001.mdl")
        T.falsy(prop:GetPhysicsObject():IsMotionEnabled())
        T.truthy(Props.Freeze(prop, false))
        T.truthy(prop:GetPhysicsObject():IsMotionEnabled())
        T.eq(#Props.Find(), 1)
        T.eq(Props.Clear(), 1)
    end)

    T.test("prop models are validated", function()
        local _, _, env = setup()
        local Props = env.OGP.Props
        T.contains(select(2, Props.Spawn("../../x.mdl", origin(env))), "invalid model path")
        T.contains(select(2, Props.Spawn("models/invalid_thing.mdl", origin(env))), "unknown model")
        T.eq(select(1, Props.Spawn(42, origin(env))), nil)
        T.falsy(Props.Freeze(env.NULL, true))
    end)

    T.test("from the server console a position is required, a player's aim is used otherwise", function()
        local world, server, env = setup()
        server:Command("ogp_prop", "spawn", "models/props_c17/oildrum001.mdl")
        T.contains(server:Text(), "give coordinates")

        local alice = world:NewClient("alice")
        alice:Boot()
        alice.localPlayer.admin = true
        alice.localPlayer.eyeHit = env.Vector(100, 200, 0)
        alice:Command("ogp_prop", "spawn", "models/props_c17/oildrum001.mdl", "freeze")
        local prop = env.OGP.Props.Find()[1]
        T.eq(tostring(prop:GetPos()), "100 200 16")
        T.falsy(prop:GetPhysicsObject():IsMotionEnabled())
        T.eq(prop.OGPOwnerId, alice.localPlayer:SteamID64())
    end)

    T.test("props can be listed, frozen and cleared from the console", function()
        local _, server, env = setup()
        server:Command("ogp_prop", "spawn", "models/props_c17/oildrum001.mdl", "1", "2", "3")
        local index = env.OGP.Props.Find()[1]:EntIndex()
        server:Command("ogp_prop", "freeze", tostring(index))
        T.falsy(env.OGP.Props.Find()[1]:GetPhysicsObject():IsMotionEnabled())
        server:Command("ogp_prop", "unfreeze", tostring(index))
        T.truthy(env.OGP.Props.Find()[1]:GetPhysicsObject():IsMotionEnabled())
        server:ClearOutput()
        server:Command("ogp_prop", "list")
        T.contains(server:Text(), "1 found.")
        server:Command("ogp_prop", "clear")
        T.contains(server:Text(), "Removed 1 props.")
        server:Command("ogp_prop", "spawn", "nonsense", "0", "0", "0")
        T.contains(server:Text(), "invalid model path")
    end)
end
