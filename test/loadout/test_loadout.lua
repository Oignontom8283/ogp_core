return function(T, Mock, root)
    local function setup()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        local client = world:NewClient("alice")
        client:Boot()
        local player = server.env.OGP.Players.GetByEntity(client.localPlayer)
        return world, server, client, player, server.env.OGP.Loadout
    end

    local function classes(ply)
        local out = {}
        for _, w in ipairs(ply.weapons) do out[#out + 1] = w:GetClass() end
        return table.concat(out, ",")
    end

    T.test("the built-in step gives the weapons of the context", function()
        local _, _, client, player, Loadout = setup()
        Loadout.Give(player, { weapons = { "weapon_pistol", "weapon_crowbar" } })
        T.eq(classes(client.localPlayer), "weapon_pistol,weapon_crowbar")
    end)

    T.test("steps run by order, then by id, and a step returning false stops the chain", function()
        local _, _, _, player, Loadout = setup()
        local seen = {}
        Loadout.AddStep("test.b", function() seen[#seen + 1] = "b" end, { order = 50 })
        Loadout.AddStep("test.a", function() seen[#seen + 1] = "a" end, { order = 50 })
        Loadout.AddStep("test.stop", function() seen[#seen + 1] = "stop" return false end, { order = 60 })
        Loadout.AddStep("test.late", function() seen[#seen + 1] = "late" end, { order = 200 })
        Loadout.Give(player, {})
        T.eq(table.concat(seen, ","), "a,b,stop")
    end)

    T.test("a step can be replaced or removed", function()
        local _, _, client, player, Loadout = setup()
        Loadout.Replace("ogp_core.weapons", function(p, ctx) p:Give("weapon_stunstick") end)
        Loadout.Give(player, { weapons = { "weapon_pistol" } })
        T.eq(classes(client.localPlayer), "weapon_stunstick")
        T.truthy(Loadout.Remove("ogp_core.weapons"))
        client.localPlayer:StripWeapons()
        Loadout.Give(player, { weapons = { "weapon_pistol" } })
        T.eq(classes(client.localPlayer), "")
    end)

    T.test("a step that errors is reported and the others still run", function()
        local _, server, client, player, Loadout = setup()
        Loadout.AddStep("test.broken", function() error("boom") end, { order = 10 })
        Loadout.Give(player, { weapons = { "weapon_pistol" } })
        T.eq(classes(client.localPlayer), "weapon_pistol")
        T.contains(server:Text(), "test.broken")
    end)

    T.test("ids are checked", function()
        local _, _, _, _, Loadout = setup()
        T.falsy(pcall(Loadout.AddStep, "nodot", function() end))
        T.falsy(pcall(Loadout.AddStep, "Test.x", function() end))
        T.falsy(pcall(Loadout.AddStep, "test.dup2", "not a function"))
        T.falsy(pcall(Loadout.AddStep, "test.x", function() end, { order = "early" }))
        T.falsy(Loadout.Replace("test.missing", function() end), "replacing a step that does not exist")
    end)
end
