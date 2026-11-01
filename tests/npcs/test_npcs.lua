return function(T, Mock, root)
    local function setup()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        return world, server, server.env
    end

    local function origin(env) return env.Vector(0, 0, 0) end

    T.test("NPCs get health and a weapon", function()
        local _, _, env = setup()
        local NPCs = env.OGP.NPCs
        local npc = NPCs.Spawn("npc_citizen", origin(env), nil, { health = 250, weapon = "weapon_smg1" })
        T.eq(npc:Health(), 250)
        T.eq(npc:GetMaxHealth(), 250)
        T.eq(npc.weapons[1], "weapon_smg1")
        env.OGP.Props.Spawn("models/props_c17/oildrum001.mdl", origin(env))
        T.eq(#NPCs.Find(), 1)
        T.eq(NPCs.Clear(), 1)
        T.eq(env.OGP.Entities.Count(), 1, "props are left alone")
        T.contains(select(2, NPCs.Spawn("prop_physics", origin(env))), "start with npc_")
    end)

    -- Console --------------------------------------------------------------------------------

    T.test("NPCs are spawned with a health from the console", function()
        local _, server, env = setup()
        server:Command("ogp_npc", "spawn", "npc_zombie", "300", "0", "0", "0")
        T.eq(env.OGP.NPCs.Find()[1]:Health(), 300)
        server:Command("ogp_npc", "spawn", "npc_zombie", "1", "1", "1")
        T.eq(#env.OGP.NPCs.Find(), 2)
        local index = env.OGP.NPCs.Find()[1]:EntIndex()
        server:Command("ogp_npc", "remove", tostring(index))
        T.eq(#env.OGP.NPCs.Find(), 1)
        server:Command("ogp_npc", "clear")
        T.eq(#env.OGP.NPCs.Find(), 0)
    end)

    T.test("removing a prop or NPC with the wrong command is refused", function()
        local _, server, env = setup()
        env.OGP.Props.Spawn("models/props_c17/oildrum001.mdl", origin(env))
        env.OGP.NPCs.Spawn("npc_zombie", origin(env))
        local prop, npc = env.OGP.Props.Find()[1], env.OGP.NPCs.Find()[1]
        server:Command("ogp_npc", "remove", tostring(prop:EntIndex()))
        server:Command("ogp_prop", "remove", tostring(npc:EntIndex()))
        T.contains(server:Text(), "That is not an NPC.")
        T.contains(server:Text(), "That is not a prop.")
        T.eq(env.OGP.Entities.Count(), 2)
    end)
end
