return function(T, Mock, root)
    local function setup()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        local OGP = server.env.OGP
        server.env.net.Receive("test_flood", function() server.hits = (server.hits or 0) + 1 end)
        local function join(name, perms)
            local client = world:NewClient(name)
            client:Boot()
            server:Run("PlayerInitialSpawn", client.localPlayer)
            for _, p in ipairs(perms or {}) do OGP.Permissions.Grant(client.localPlayer, p) end
            world:Flush()
            return client
        end
        local function flood(client, n)
            for _ = 1, n do
                client.env.net.Start("test_flood")
                client.env.net.SendToServer()
            end
            world:Flush()
        end
        return world, server, join, OGP, flood
    end
    local function say(server, client, text) return server:Run("PlayerSay", client.localPlayer, text) end

    T.test("a client that floods the network is dropped, then kicked at the fifth strike", function()
        local world, server, join, OGP, flood = setup()
        local staff = join("staff", { "ogp_core.staff" })
        local bob = join("bob")
        flood(bob, 100)
        T.eq(server.hits, 100, "a normal burst passes")
        server.hits = 0
        for round = 1, 4 do
            world.time = world.time + 2
            flood(bob, 400)
            T.eq(OGP.Spam.Strikes(bob.localPlayer), round)
        end
        T.truthy(server.hits < 4 * 200, "the rest was dropped: " .. server.hits)
        T.falsy(bob.localPlayer.kicked)
        T.contains(staff:Text(), "Spam (network) by bob: strike 1/5")
        world.time = world.time + 2
        flood(bob, 400)
        T.contains(bob.localPlayer.kicked, "Spam (network)")
    end)

    T.test("strikes grow old: a flood now and then is not punished", function()
        local world, server, join, OGP, flood = setup()
        local bob = join("bob")
        for _ = 1, 8 do
            world.time = world.time + 40
            flood(bob, 400)
        end
        T.eq(OGP.Spam.Strikes(bob.localPlayer), 1)
        T.falsy(bob.localPlayer.kicked)
    end)

    T.test("the owner, the exempt and the bots are never touched", function()
        local world, server, join, OGP, flood = setup()
        local exempt = join("exempt", { "ogp_core.spam.exempt" })
        local boss = join("boss", { "*" })
        for _, c in ipairs({ exempt, boss }) do
            world.time = world.time + 2
            flood(c, 400)
            T.eq(OGP.Spam.Strikes(c.localPlayer), 0)
        end
        T.eq(server.hits, 800)
    end)

    T.test("a chat flood and a repeated message are held back, the others pass", function()
        local world, server, join, OGP = setup()
        local bob = join("bob")
        for i = 1, 6 do T.eq(say(server, bob, "message " .. i), nil) end
        T.eq(say(server, bob, "message 7"), "")
        T.contains(bob:Text(), "Too many messages")
        T.eq(OGP.Spam.Strikes(bob.localPlayer), 1)
        world.time = world.time + 10
        T.eq(say(server, bob, "again"), nil)
        T.eq(say(server, bob, "Again"), nil)
        T.eq(say(server, bob, "AGAIN"), "")
        T.contains(bob:Text(), "Do not repeat yourself")
        T.eq(say(server, bob, "/who"), "", "a command is not the chat")
    end)

    T.test("a command flood is dropped, and the commands count only once the limit is passed", function()
        local world, server, join, OGP = setup()
        local bob = join("bob")
        for _ = 1, 20 do say(server, bob, "/who") end
        bob:ClearOutput()
        say(server, bob, "/who")
        T.contains(bob:Text(), "Too many commands")
        T.falsy(string.find(bob:Text(), "player(s)", 1, true))
        T.eq(OGP.Spam.Strikes(bob.localPlayer), 1)
        world.time = world.time + 11
        bob:ClearOutput()
        say(server, bob, "/who")
        T.contains(bob:Text(), "player(s)")
    end)

    T.test("the action can be a preventive ban, or nothing", function()
        local world, server, join, OGP = setup()
        local bob = join("bob")
        OGP.Spam.Config.Set("action", "ban")
        OGP.Spam.Config.Set("strikes", 1)
        for i = 1, 7 do say(server, bob, "m" .. i) end
        local ban = OGP.Mod.GetBan(bob.localPlayer:SteamID64())
        T.truthy(ban) T.contains(ban.reason, "Spam (chat)")
        T.truthy(ban.expires)
        local alice = join("alice")
        OGP.Spam.Config.Set("action", "none")
        for i = 1, 7 do say(server, alice, "m" .. i) end
        T.falsy(alice.localPlayer.kicked)
        T.eq(OGP.Mod.GetBan(alice.localPlayer:SteamID64()), nil)
    end)

    T.test("the staff sees who was stopped, forgives them, and it is all in the logs", function()
        local world, server, join, OGP = setup()
        local staff = join("staff", { "ogp_core.spam" })
        local bob = join("bob")
        for i = 1, 7 do say(server, bob, "m" .. i) end
        say(server, staff, "/spam")
        T.contains(staff:Text(), "bob: 1 now, 1 in all (chat x1)")
        staff:ClearOutput() say(server, staff, "/spamreset bob") T.contains(staff:Text(), "Forgiven: 1", staff:Text())
        T.eq(OGP.Spam.Strikes(bob.localPlayer), 0)
        OGP.Log.Flush(true)
        local rows
        OGP.Log.Find({ category = "spam.flood" }, function(r) rows = r end)
        world:Flush()
        T.eq(#rows, 1)
        T.eq(rows[1].data.kind, "chat")
    end)

    T.test("the anti-spam can be switched off", function()
        local world, server, join, OGP, flood = setup()
        local bob = join("bob")
        OGP.Spam.Config.Set("enabled", false)
        flood(bob, 400)
        T.eq(server.hits, 400)
        for i = 1, 10 do T.eq(say(server, bob, "m" .. i), nil) end
    end)
end
