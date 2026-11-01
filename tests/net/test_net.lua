return function(T, Mock, root)
    local function setup()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        return world, server
    end

    T.test("ready listeners run once per client when it has loaded", function()
        local world, server = setup()
        local seen = {}
        server.env.OGP.Net.OnReady("test", function(ply) seen[#seen + 1] = ply:Nick() end)
        local alice = world:NewClient("alice")
        T.eq(#seen, 0)
        alice:Boot()
        T.eq(table.concat(seen, ","), "alice")
        T.truthy(server.env.OGP.Net.IsReady(alice.localPlayer))
        alice:Run("InitPostEntity")
        world:Flush()
        T.eq(#seen, 1, "a second ready message is ignored")
    end)

    T.test("a listener added late is run for clients that are already ready", function()
        local world, server = setup()
        local alice = world:NewClient("alice")
        alice:Boot()
        local seen = 0
        server.env.OGP.Net.OnReady("late", function() seen = seen + 1 end)
        T.eq(seen, 1)
    end)

    T.test("a failing ready listener is reported and does not stop the others", function()
        local world, server = setup()
        local ok = false
        server.env.OGP.Net.OnReady("a_bad", function() error("boom") end)
        server.env.OGP.Net.OnReady("b_good", function() ok = true end)
        world:NewClient("alice"):Boot()
        T.truthy(ok)
        T.contains(server:Text(), "ready listener 'a_bad' failed")
    end)

    T.test("a disconnected player is no longer ready", function()
        local world, server = setup()
        local alice = world:NewClient("alice")
        alice:Boot()
        world:Disconnect(alice)
        T.falsy(server.env.OGP.Net.IsReady(alice.localPlayer))
    end)
end
