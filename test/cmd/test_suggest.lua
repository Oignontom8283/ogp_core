return function(T, Mock, root)
    local function setup()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        local OGP = server.env.OGP
        OGP.Permissions.Register("test.ban", {})
        OGP.Commands.Register("ogp_ban", { help = "Ban a player", permission = "test.ban", aliases = { "b" },
            args = { { "who", "player" }, { "length", "duration" }, { "reason", "text", optional = true } }, run = function() end })
        OGP.Commands.Register("ogp_unban", { help = "Lift a ban", permission = "test.ban", args = { { "who", "word" } }, run = function() end })
        OGP.Commands.Register("ogp_note", { help = "Write a note", args = { { "text", "text" } }, run = function() end })
        OGP.Commands.Register("ogp_rank2", { help = "Ranks", subcommands = {
            set = { help = "Give a rank", args = { { "who", "player" }, { "rank", "rank" } }, run = function() end },
            list = { help = "List ranks", run = function() end },
        } })
        local function join(name)
            local client = world:NewClient(name)
            client:Boot()
            world:Flush()
            return client
        end
        return world, server, join, OGP
    end

    T.test("a client is told the commands it may use, and only those", function()
        local _, server, join, OGP = setup()
        local alice = join("alice")
        local names = {}
        for _, e in ipairs(alice.env.OGP.Suggest.list) do names[e.n] = true end
        T.truthy(names.note) T.falsy(names.ban, "no permission, not offered")
        OGP.Permissions.Grant(alice.localPlayer, "test.ban")
        server.world:RunTimers()
        server.world:Flush()
        names = {}
        for _, e in ipairs(alice.env.OGP.Suggest.list) do names[e.n] = true end
        T.truthy(names.ban) T.truthy(names.unban)
    end)

    T.test("typing the start of a command lists the matching ones, found by scattered letters too", function()
        local _, server, join, OGP = setup()
        local alice = join("alice")
        OGP.Permissions.Grant(alice.localPlayer, "test.ban")
        server.world:RunTimers() server.world:Flush()
        local S = alice.env.OGP.Suggest
        local state = S.Compute("/ba")
        T.eq(state.mode, "commands")
        T.eq(state.rows[1].text, "ban")
        state = S.Compute("/bn")
        T.eq(state.rows[1].text, "ban", "letters that follow each other")
        state = S.Compute("/r2s")
        local found = false
        for _, row in ipairs(S.Compute("/rs").rows) do if row.text == "rank2 set" then found = true end end
        T.truthy(found, "the start of each word")
        T.eq(S.Compute("hello"), nil, "an ordinary message")
        T.eq(S.Compute("/ban bob 7d").mode, "arguments")
        T.eq(S.Tab("/ba"), "/ban ")
    end)

    T.test("typing the arguments shows the usage with the current one and what can come", function()
        local _, server, join, OGP = setup()
        local alice = join("alice")
        join("bob")
        OGP.Permissions.Grant(alice.localPlayer, "test.ban")
        server.world:RunTimers() server.world:Flush()
        local S = alice.env.OGP.Suggest
        local state = S.Compute("/ban bo")
        T.eq(state.mode, "arguments")
        T.eq(state.index, 1)
        T.truthy(state.usage[1].current)
        T.eq(state.values[1], "bob")
        T.eq(S.Tab("/ban bo"), "/ban bob")
        state = S.Compute("/ban bob ")
        T.eq(state.index, 2)
        T.eq(state.values[1], "30m", "durations offer common values")
        state = S.Compute("/rank2 set bob ")
        T.eq(state.mode, "arguments")
        T.eq(state.sub.n, "set")
        T.eq(state.index, 2)
    end)

    T.test("a value only the server knows is asked of the server, then shown", function()
        local world, server, join, OGP = setup()
        local alice = join("alice")
        OGP.Ranks.Create("moderator", { name = "Moderator" })
        OGP.Permissions.Grant(alice.localPlayer, "test.ban")
        world:RunTimers() world:Flush()
        local S = alice.env.OGP.Suggest
        local state = S.Compute("/rank2 set alice mod")
        T.eq(#state.values, 0, "not there yet")
        world:Flush()
        state = S.Compute("/rank2 set alice mod")
        T.eq(state.values[1], "moderator")
    end)
end
