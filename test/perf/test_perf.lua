return function(T, Mock, root)
    local function setup()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        return world, server, server.env.OGP.Perf
    end

    -- Runs `ticks` server ticks, each `step` seconds long.
    local function tick(world, server, ticks, step)
        for _ = 1, ticks do
            world.time = world.time + step
            server:Run("Think")
        end
    end

    T.test("a server that keeps up measures its tick rate", function()
        local world, server, Perf = setup()
        tick(world, server, 400, 1 / 66)
        local s = Perf.GetStats()
        T.truthy(math.abs(s.measuredRate - 66) < 2, "measured " .. s.measuredRate)
        T.truthy(math.abs(s.frameAvgMs - 1000 / 66) < 0.5, "average " .. s.frameAvgMs)
        T.truthy(math.abs(s.frameWorstMs - 1000 / 66) < 0.5)
        T.truthy(math.abs(s.tickRate - 66.67) < 0.1)
    end)

    T.test("a struggling server shows a lower rate and a long worst tick", function()
        local world, server, Perf = setup()
        tick(world, server, 100, 1 / 66)
        tick(world, server, 1, 0.25)
        tick(world, server, 150, 1 / 20)
        local s = Perf.GetStats()
        T.truthy(s.measuredRate < 30, "measured " .. s.measuredRate)
        T.truthy(s.frameWorstMs >= 249 and s.frameWorstMs <= 251, "worst " .. s.frameWorstMs)
    end)

    T.test("old measures leave the window", function()
        local world, server, Perf = setup()
        tick(world, server, 1, 0.5)
        tick(world, server, 600, 1 / 30)
        T.truthy(Perf.GetStats().frameWorstMs < 100, "the half second tick is long gone")
    end)

    T.test("the stats include memory, entities and players", function()
        local world, server, Perf = setup()
        world:NewClient("alice"):Boot()
        server.env.OGP.Entities.Spawn("prop_physics", server.env.Vector(0, 0, 0))
        local s = Perf.GetStats()
        T.truthy(s.luaMemoryKB > 0)
        T.eq(s.entities, 1)
        T.eq(s.players, 1)
        T.eq(s.maxPlayers, 16)
        T.eq(s.map, "gm_test")
    end)

    T.test("durations are formatted", function()
        local _, _, Perf = setup()
        T.eq(Perf.FormatDuration(0), "00:00:00")
        T.eq(Perf.FormatDuration(3725.9), "01:02:05")
    end)

    T.test("ogp_perf prints the figures, from the console or a player's console", function()
        local world, server = setup()
        tick(world, server, 200, 1 / 66)
        server:Command("ogp_perf")
        T.contains(server:Text(), "Map gm_test, running for")
        T.contains(server:Text(), "Tick rate 66.7/s")
        T.contains(server:Text(), "Time between ticks: average")
        T.contains(server:Text(), "Lua memory")

        local alice = world:NewClient("alice")
        alice:Boot()
        alice:Command("ogp_perf")
        T.contains(alice:Text(), "Tick rate 66.7/s")
    end)
end
