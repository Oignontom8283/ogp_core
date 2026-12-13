return function(T, Mock, root)
    -- The entity, prop, NPC and world commands are suspended: they are run through Commands.Dispatch.
    local function setup()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        return world, server, server.env
    end

    local BARREL = "models/props_c17/oildrum001.mdl"

    T.test("the world-interaction commands are console commands, for those who have the permission", function()
        local world, server = setup()
        for _, name in ipairs({ "ogp_entity", "ogp_prop", "ogp_npc", "ogp_world", "ogp_player" }) do
            T.truthy(server.commands["!" .. string.sub(name, 5)], name)
            T.falsy(server.env.OGP.Commands.IsSuspended(name), name)
        end
        server:Command("!help")
        for _, name in ipairs({ "ogp_entity", "ogp_prop", "ogp_npc", "ogp_world", "ogp_player" }) do
            T.contains(server:Text(), "!" .. string.sub(name, 5), name .. " is listed for the console")
        end
        local alice = world:NewClient("alice")
        alice:Boot()
        alice:Command("!help")
        T.falsy(string.find(alice:Text(), "!prop", 1, true), "a player without the permission does not see it")
        alice:ClearOutput()
        alice:Command("!prop", "list")
        T.contains(alice:Text(), "You need the permission ogp_core.world.")
    end)

    T.test("the commands that stay available", function()
        local _, server = setup()
        for _, name in ipairs({ "ogp_help", "ogp_me", "ogp_perf" }) do
            T.truthy(server.commands["!" .. string.sub(name, 5)], name)
            T.falsy(server.env.OGP.Commands.IsSuspended(name), name)
        end
    end)

    T.test("entities are created and removed through the entity command", function()
        local _, server, env = setup()
        server:Dispatch("ogp_entity", "spawn", "item_healthkit", "5", "6", "7")
        T.contains(server:Text(), "item_healthkit")
        T.eq(env.OGP.Entities.Count(), 1)
        local index = env.OGP.Entities.Find()[1]:GetIndex()
        server:ClearOutput()
        server:Dispatch("ogp_entity", "info", tostring(index))
        T.contains(server:Text(), "created through OGP: yes (tag console)")
        server:Dispatch("ogp_entity", "remove", tostring(index))
        T.eq(env.OGP.Entities.Count(), 0)
        server:Dispatch("ogp_entity", "remove", tostring(index))
        T.contains(server:Text(), "No entity with index")
    end)

    T.test("from the server console a position is required, a player's aim is used otherwise", function()
        local world, server, env = setup()
        server:Dispatch("ogp_prop", "spawn", BARREL)
        T.contains(server:Text(), "give coordinates")

        local alice = world:NewClient("alice")
        alice:Boot()
        alice.localPlayer.eyeHit = env.Vector(100, 200, 0)
        env.OGP.Permissions.Grant(alice.localPlayer, "ogp_core.world")
        alice:ServerDispatch("ogp_prop", "spawn", BARREL, "freeze")
        local prop = env.OGP.Props.Find()[1]
        T.eq(tostring(prop:GetPosition()), "100 200 16")
        T.truthy(prop:IsFrozen())
        T.eq(prop:GetOwnerId(), alice.localPlayer:SteamID64())
    end)

    T.test("props can be listed, frozen and cleared", function()
        local _, server, env = setup()
        server:Dispatch("ogp_prop", "spawn", BARREL, "1", "2", "3")
        local prop = env.OGP.Props.Find()[1]
        server:Dispatch("ogp_prop", "freeze", tostring(prop:GetIndex()))
        T.truthy(prop:IsFrozen())
        server:Dispatch("ogp_prop", "unfreeze", tostring(prop:GetIndex()))
        T.falsy(prop:IsFrozen())
        server:ClearOutput()
        server:Dispatch("ogp_prop", "list")
        T.contains(server:Text(), "1 found.")
        server:Dispatch("ogp_prop", "clear")
        T.contains(server:Text(), "Removed 1 props.")
        server:Dispatch("ogp_prop", "spawn", "nonsense", "0", "0", "0")
        T.contains(server:Text(), "invalid model path")
    end)

    T.test("NPCs are spawned with a health from the console", function()
        local _, server, env = setup()
        server:Dispatch("ogp_npc", "spawn", "npc_zombie", "300", "0", "0", "0")
        T.eq(env.OGP.NPCs.Find()[1]:GetHealth(), 300)
        server:Dispatch("ogp_npc", "spawn", "npc_zombie", "1", "1", "1")
        T.eq(#env.OGP.NPCs.Find(), 2)
        server:Dispatch("ogp_npc", "remove", tostring(env.OGP.NPCs.Find()[1]:GetIndex()))
        T.eq(#env.OGP.NPCs.Find(), 1)
        server:Dispatch("ogp_npc", "clear")
        T.eq(#env.OGP.NPCs.Find(), 0)
    end)

    T.test("removing a prop or NPC with the wrong command is refused", function()
        local _, server, env = setup()
        env.OGP.Props.Spawn(BARREL, env.Vector(0, 0, 0))
        env.OGP.NPCs.Spawn("npc_zombie", env.Vector(0, 0, 0))
        local prop, npc = env.OGP.Props.Find()[1], env.OGP.NPCs.Find()[1]
        server:Dispatch("ogp_npc", "remove", tostring(prop:GetIndex()))
        server:Dispatch("ogp_prop", "remove", tostring(npc:GetIndex()))
        T.contains(server:Text(), "That is not an NPC.")
        T.contains(server:Text(), "That is not a prop.")
        T.eq(env.OGP.Entities.Count(), 2)
    end)

    T.test("listing is capped and can be limited to what OGP created", function()
        local _, server, env = setup()
        for _ = 1, 105 do env.OGP.Entities.Spawn("prop_physics", env.Vector(0, 0, 0)) end
        server:Dispatch("ogp_entity", "list")
        T.contains(server:Text(), "... and 5 more.")
        T.contains(server:Text(), "105 found.")
        server:ClearOutput()
        server:Dispatch("ogp_entity", "count", "npc_zombie")
        T.contains(server:Text(), "0 entities.")
        server:Dispatch("ogp_entity", "clear")
        T.eq(env.OGP.Entities.Count(), 0)
    end)
end
