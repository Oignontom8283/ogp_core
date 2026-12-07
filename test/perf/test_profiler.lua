return function(T, Mock, root)
    local function setup()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        return world, server, server.env.OGP.Profiler
    end

    local function tick(world, server, ticks, step)
        for _ = 1, ticks do
            world.time = world.time + step
            server:Run("Think")
        end
    end

    T.test("the frames give the average, the percentiles, the worst and the hitches", function()
        local world, server, P = setup()
        P.StartFrames()
        tick(world, server, 1, 0.01) -- the first tick only starts the clock
        tick(world, server, 97, 0.01)
        tick(world, server, 1, 0.2)
        tick(world, server, 1, 0.08)
        local r = P.StopFrames()
        T.eq(r.count, 99)
        T.truthy(math.abs(r.medianMs - 10) < 0.01, "median " .. r.medianMs)
        T.truthy(math.abs(r.worstMs - 200) < 0.01)
        T.eq(r.hitches, 2, "two frames over 50 ms")
        T.eq(r.spikes, 2)
        T.truthy(r.p99Ms >= 80 and r.p95Ms < 20)
        T.falsy(P.IsRecordingFrames(), "stopped")
        T.eq(server.env.hook.GetTable().Think["OGP.Profiler.Frames"], nil, "and its hook is gone")
    end)

    T.test("a probe counts the calls, the time and the memory of a function, and leaves its results alone", function()
        local world, server, P = setup()
        local env = server.env
        env.Subject = { work = function(a, b) world.time = world.time + 0.002; local t = { a, b }; return a + b, #t end }
        local original = env.Subject.work
        T.eq(P.ProbePath("Subject.work"), "Subject.work")
        T.truthy(env.Subject.work ~= original)
        local sum, n = env.Subject.work(2, 3)
        env.Subject.work(1, 1)
        T.eq(sum, 5)
        T.eq(n, 2, "every result is passed on")
        local report = P.ProbeReport()
        T.eq(#report, 1)
        T.eq(report[1].calls, 2)
        T.truthy(math.abs(report[1].totalMs - 4) < 0.01, "total " .. report[1].totalMs)
        T.truthy(math.abs(report[1].worstMs - 2) < 0.01)
        T.truthy(report[1].allocKB > 0, "the table made inside is counted")
        T.truthy(P.Unprobe("Subject.work"))
        T.eq(env.Subject.work, original, "the original comes back")
        local label, problem = P.ProbePath("Subject.nothing")
        T.eq(label, nil)
        T.contains(problem, "no function")
    end)

    T.test("a function that calls itself is counted once, by the outer call", function()
        local world, server, P = setup()
        local env = server.env
        env.Subject = {}
        function env.Subject.down(n) world.time = world.time + 0.001; if n > 0 then return env.Subject.down(n - 1) end return "done" end
        P.ProbePath("Subject.down")
        T.eq(env.Subject.down(3), "done")
        local r = P.ProbeReport()[1]
        T.eq(r.calls, 1)
        T.truthy(math.abs(r.totalMs - 4) < 0.01)
    end)

    T.test("an error in a probed function passes through, and the probe still works afterwards", function()
        local _, server, P = setup()
        local env = server.env
        env.Subject = { bad = function(x) if x then error("boom") end return 1 end }
        P.ProbePath("Subject.bad")
        T.falsy(pcall(env.Subject.bad, true))
        T.eq(env.Subject.bad(false), 1)
        T.eq(P.ProbeReport()[1].calls, 1, "only the call that returned is counted")
    end)

    T.test("the hooks are timed one by one, with their results, and put back as they were", function()
        local world, server, P = setup()
        local env = server.env
        local function slow() world.time = world.time + 0.003; return nil end
        env.hook.Add("Demo", "alpha", slow)
        env.hook.Add("Answer", "gamma", function() return "answer" end)
        P.ProfileHooks()
        env.hook.Run("Demo")
        T.eq(env.hook.Run("Answer"), "answer", "the result of a hook is kept")
        local found
        for _, h in ipairs(P.HookReport()) do if h.label == "Demo/alpha" then found = h end end
        T.truthy(found and found.calls == 1 and math.abs(found.totalMs - 3) < 0.01)
        P.StopHooks()
        T.eq(env.hook.GetTable().Demo.alpha, slow, "the hook is the one that was added")
        T.eq(#P.HookReport(), 0)
    end)

    T.test("the net messages sent are counted with their size, and sending works as before", function()
        local world, server, P = setup()
        local env = server.env
        env.util.AddNetworkString("prof_demo")
        local client = world:NewClient("bob")
        client:Boot()
        P.StartNet()
        for _ = 1, 3 do
            env.net.Start("prof_demo")
            env.net.WriteString("hello")
            env.net.WriteUInt(7, 8)
            env.net.Send(client.player)
        end
        local r = P.NetReport()
        T.eq(r.messages, 3)
        T.eq(r.list[1].name, "prof_demo")
        T.eq(r.list[1].bytes, 3 * 7, "6 bytes of the text and 1 of the number, three times")
        P.StopNet()
        T.falsy(P.IsRecordingNet())
        env.net.Start("prof_demo")
        env.net.WriteString("x")
        env.net.Send(client.player)
        T.eq(P.NetReport().messages, 3, "stopped: no more counting")
    end)

    T.test("sections measure a piece of code, by hand or around a function", function()
        local world, _, P = setup()
        P.Begin("load")
        world.time = world.time + 0.05
        P.End("load")
        local a, b = P.Measure("calc", function(x) world.time = world.time + 0.01; return x, x * 2 end, 4)
        T.eq(a, 4)
        T.eq(b, 8)
        local report = P.SectionReport()
        T.eq(#report, 2)
        T.eq(report[1].label, "load")
        T.truthy(math.abs(report[1].totalMs - 50) < 0.01)
        P.End("never begun")
        P.ResetSections()
        T.eq(#P.SectionReport(), 0)
    end)

    T.test("a bench gives the time and the memory of one call, from the median of several runs", function()
        local world, _, P = setup()
        local r = P.Bench(function() world.time = world.time + 0.001; local t = { 1, 2, 3 } return t end, { iterations = 100, runs = 5, warmup = 10 })
        T.eq(r.runs, 5)
        T.truthy(math.abs(r.msPerCall - 1) < 0.01, "ms " .. r.msPerCall)
        T.truthy(r.kbPerCall > 0, "the table is allocated by the call")
        local quiet = P.Bench(function() end, { iterations = 100, runs = 3, warmup = 0 })
        T.truthy(quiet.kbPerCall < 0.01, "a function that allocates nothing shows nothing")
    end)

    T.test("the census counts what a table holds, once, even with loops", function()
        local _, _, P = setup()
        local root = { a = { 1, 2, "x" }, f = function() end }
        root.self = root
        root.a.up = root
        local c = P.Census(root)
        T.eq(c.tables, 2)
        T.eq(c.functions, 1)
        T.truthy(c.strings >= 1 and c.numbers >= 2)
    end)

    T.test("a session starts everything asked for, ends by itself, and the report reads well", function()
        local world, server, P = setup()
        local env = server.env
        env.Subject = { f = function() world.time = world.time + 0.001 end }
        local finished
        P.Start({ seconds = 5, hooks = true, net = true, probes = { "Subject.f", "Subject.missing" }, onFinish = function(r) finished = r end })
        T.truthy(P.IsRunning())
        tick(world, server, 20, 0.01)
        env.Subject.f()
        world:RunTimers() -- the end of the five seconds
        T.truthy(finished, "it ended by itself")
        T.falsy(P.IsRunning())
        T.eq(#P.ProbeLabels(), 0, "and put everything back")
        local text = table.concat(P.Format(finished), "\n")
        T.contains(text, "Profile of the server")
        T.contains(text, "Frames: 19")
        T.contains(text, "Subject.f")
        T.contains(text, "Problem: no function at Subject.missing")
        T.contains(text, "Net: 0 messages")
    end)

    T.test("a report is kept in the data folder", function()
        local _, server, P = setup()
        local path = P.Save(P.Report(), "my run/1")
        T.eq(path, "ogp/perf/server_my_run_1.txt")
        T.contains(server.files[path], "Profile of the server")
    end)

    T.test("ogp_prof drives it all from the console, and refuses a player without the permission ogp_core.profile", function()
        local world, server, P = setup()
        local env = server.env
        env.Subject = { f = function() world.time = world.time + 0.001 end }
        server:Dispatch("ogp_prof", "start", "30", "hooks", "net", "Subject.f")
        T.contains(server:Text(), "Measuring the server for 30 s")
        env.Subject.f()
        tick(world, server, 5, 0.01)
        server:ClearOutput()
        server:Dispatch("ogp_prof", "report")
        T.contains(server:Text(), "Subject.f")
        T.contains(server:Text(), "Frames:")
        server:ClearOutput()
        server:Dispatch("ogp_prof", "status")
        T.contains(server:Text(), "Functions timed: Subject.f")
        server:ClearOutput()
        server:Dispatch("ogp_prof", "bench", "Subject.f", "50", "3")
        T.contains(server:Text(), "ms per call")
        server:ClearOutput()
        server:Dispatch("ogp_prof", "memory", "OGP.Profiler")
        T.contains(server:Text(), "OGP.Profiler holds")
        server:ClearOutput()
        server:Dispatch("ogp_prof", "stop")
        T.contains(server:Text(), "Profile of the server")
        T.falsy(P.IsRunning())
        server:ClearOutput()
        server:Dispatch("ogp_prof", "stop")
        T.contains(server:Text(), "Nothing is being measured")

        local alice = world:NewClient("alice")
        alice:Boot()
        server.env.OGP.Commands.Dispatch("ogp_prof", alice.localPlayer, { "start" })
        alice.localPlayer.group = "superadmin"
        server.env.OGP.Commands.Dispatch("ogp_prof", alice.localPlayer, { "start" })
        T.falsy(P.IsRunning(), "a player without ogp_core.profile cannot start it, whatever their group")
        server.env.OGP.Permissions.Grant(alice.localPlayer, "ogp_core.profile")
        server.env.OGP.Commands.Dispatch("ogp_prof", alice.localPlayer, { "start" })
        T.truthy(P.IsRunning(), "given the permission")
        server:Dispatch("ogp_prof", "stop")
    end)

    T.test("the profiler commands are suspended: not console commands, not listed, for anyone", function()
        local world, server = setup()
        T.eq(server.commands["ogp_prof"], nil, "not a command of the server's console")
        T.truthy(server.env.OGP.Commands.IsSuspended("ogp_prof"))
        local lines = table.concat(server.env.OGP.Commands.ListLines(), "|")
        T.falsy(lines:find("ogp_prof", 1, true), "and not in the list")
        local alice = world:NewClient("alice")
        alice:Boot()
        T.eq(alice.commands["ogp_cprof"], nil)
        T.truthy(alice.env.OGP.Commands.IsSuspended("ogp_cprof"))
    end)

    T.test("the client has its own command and measures its own frames", function()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        local alice = world:NewClient("alice")
        alice:Boot()
        alice:Dispatch("ogp_cprof", "start", "frames")
        T.contains(alice:Text(), "Measuring the client")
        T.truthy(alice.env.OGP.Profiler.IsRunning())
        alice:Dispatch("ogp_cprof", "stop")
        T.contains(alice:Text(), "Profile of the client")
    end)
end
