return function(T, Mock, root)
    local function setup(files)
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        for path, text in pairs(files or {}) do server.files[path] = text end
        server:Boot()
        local env = server.env
        return world, server, env, env.OGP.Log
    end

    local function join(world, name)
        local client = world:NewClient(name)
        client:Boot()
        return client.localPlayer
    end

    local function find(Log, filter)
        local got
        Log.Find(filter, function(events) got = events end)
        return got
    end

    T.test("a category is declared, switched on or off in logs.txt, and an event of an unknown category is an error", function()
        local world, server, env, Log = setup()
        Log.Category("shop.buy", { description = "A player buys something" })
        Log.Category("shop.look", { description = "A player looks at the shop", enabled = false })
        T.truthy(Log.IsEnabled("shop.buy"))
        T.falsy(Log.IsEnabled("shop.look"))
        T.truthy(Log.Write("shop.buy", { data = { item = "pistol" } }))
        T.falsy(Log.Write("shop.look", {}), "off: nothing is kept")
        T.raises(function() Log.Write("shop.nothing", {}) end, "was not declared")
        T.raises(function() Log.Category("nodot", {}) end, "area.what")
        world:Flush()
        T.contains(server.files["ogp_core/logs.txt"], "shop_buy = true")
        T.contains(server.files["ogp_core/logs.txt"], "shop_look = false")

        T.truthy(Log.SetEnabled("shop.buy", false))
        T.falsy(Log.IsEnabled("shop.buy"))
        server:EditFile("ogp_core/logs.txt", string.gsub(server.files["ogp_core/logs.txt"], "shop_look = false", "shop_look = true"))
        env.OGP.Config.Get("ogp_core/logs").Reload()
        T.truthy(Log.IsEnabled("shop.look"), "a change by hand is followed")
        env.OGP.Config.Get("ogp_core/logs").Set("enabled", false)
        T.falsy(Log.IsEnabled("shop.look"), "the main switch stops everything")
    end)

    T.test("events wait in memory and go to the database together, in one transaction, in chunks", function()
        local world, server, env, Log = setup()
        Log.Category("demo.tick", {})
        local before = server:CountQueries("BEGIN")
        for i = 1, 250 do Log.Write("demo.tick", { data = { i = i } }) end
        T.eq(Log.Pending(), 250)
        T.eq(server:CountQueries("INSERT INTO ogp_log"), 0, "nothing written yet")
        Log.Flush()
        T.eq(Log.Pending(), 0)
        T.eq(server:CountQueries("BEGIN") - before, 1, "one transaction")
        T.eq(server:CountQueries("INSERT INTO ogp_log"), 3, "100 rows a statement")
        local n
        Log.Count({ category = "demo.tick" }, function(c) n = c end)
        T.eq(n, 250)
        Log.Write("demo.tick", {})
        server:Run("ShutDown")
        Log.Count({ category = "demo.tick" }, function(c) n = c end)
        T.eq(n, 251, "what waits is written at shutdown")
    end)

    T.test("searching: by category or family, player, time, place, text; newest first, with paging", function()
        local world, server, env, Log = setup()
        local alice, bob = join(world, "alice"), join(world, "bob")
        local aliceId = env.OGP.Players.IdOf(alice)
        Log.Category("combat.damage", {})
        Log.Category("combat.death", {})
        Log.Category("chat.say", {})
        local V = env.Vector
        Log.Write("combat.damage", { actor = alice, target = bob, pos = V(100, 0, 0), data = { weapon = "weapon_pistol", amount = 20 } })
        world.time = world.time + 1
        Log.Write("combat.death", { actor = alice, target = bob, pos = V(110, 0, 0), data = { weapon = "weapon_pistol" } })
        world.time = world.time + 1
        Log.Write("chat.say", { actor = bob, pos = V(5000, 0, 0), data = { text = "ouch" } })
        Log.Flush()

        local all = find(Log, {})
        T.eq(#all, 3)
        T.eq(all[1].category, "chat.say", "newest first")
        T.eq(all[3].category, "combat.damage")
        T.eq(all[3].actor, aliceId)
        T.eq(all[3].data.amount, 20)
        T.eq(all[3].pos.x, 100)
        T.eq(all[3].map, "gm_test")
        T.eq(all[3].server, "main")
        T.truthy(all[1].time > all[3].time, "to the millisecond")

        T.eq(#find(Log, { category = "combat.*" }), 2, "a family")
        T.eq(#find(Log, { category = { "combat.death", "chat.say" } }), 2, "a list")
        T.eq(#find(Log, { category = "combat" }), 0, "an exact name is exact")
        T.eq(#find(Log, { player = bob }), 3, "as actor or target")
        T.eq(#find(Log, { actor = bob }), 1)
        T.eq(#find(Log, { target = env.OGP.Players.IdOf(bob) }), 2)
        T.eq(#find(Log, { near = { pos = V(105, 0, 0), radius = 50 } }), 2, "close to a place")
        T.eq(#find(Log, { text = "ouch" }), 1, "a word in the details")
        T.eq(#find(Log, { text = "%" }), 3, "% is not a wildcard there")
        T.eq(#find(Log, { from = all[2].time }), 2)
        T.eq(#find(Log, { to = all[3].time }), 1)

        local page = find(Log, { limit = 2 })
        T.eq(#page, 2)
        local rest = find(Log, { limit = 2, before = page[2].id })
        T.eq(#rest, 1)
        T.eq(rest[1].category, "combat.damage")
        local oldest = find(Log, { order = "asc", limit = 1 })
        T.eq(oldest[1].category, "combat.damage")

        local groups
        Log.Group({}, "category", function(g) groups = g end)
        T.eq(#groups, 3)
        T.eq(groups[1].key, "chat.say")
        T.eq(groups[1].count, 1)
        Log.Group({ category = "combat.*" }, "minute", function(g) groups = g end)
        T.eq(#groups, 1)
        T.eq(groups[1].count, 2)
        T.eq(groups[1].key % 60000, 0, "the start of the minute")
        T.raises(function() Log.Group({}, "color", function() end) end, "group by")
    end)

    T.test("an entity that is not a player is written as its class and index", function()
        local world, server, env, Log = setup()
        Log.Category("demo.spawn", {})
        local prop = env.ents.Create("prop_physics")
        prop:Spawn()
        Log.Write("demo.spawn", { actor = "console", target = prop })
        Log.Flush()
        local e = find(Log, {})[1]
        T.eq(e.actor, "console")
        T.eq(e.target, "prop_physics#" .. prop:EntIndex())
        T.eq(e.pos, nil)
        T.eq(e.data, nil)
    end)

    T.test("events older than retention_days are removed", function()
        local world, server, env, Log = setup()
        Log.Category("demo.tick", {})
        Log.Write("demo.tick", {})
        Log.Flush()
        env.OGP.DB.QueryNow("UPDATE ogp_log SET time = ?", { Log.Now() - 31 * 86400000 })
        Log.Write("demo.tick", {})
        Log.Flush()
        T.eq(Log.Purge(), 1)
        T.eq(#find(Log, {}), 1)
        env.OGP.Config.Get("ogp_core/logs").Set("retention_days", 0)
        env.OGP.DB.QueryNow("UPDATE ogp_log SET time = 0")
        T.eq(Log.Purge(), 0, "0: kept forever")
    end)

    T.test("the core records deaths, damage, shots, chat, spawns, money, jobs and ranks, with where it happened", function()
        local world, server, env, Log = setup()
        local alice, bob = join(world, "alice"), join(world, "bob")
        local Players = env.OGP.Players
        local aliceId, bobId = Players.IdOf(alice), Players.IdOf(bob)
        local V = env.Vector
        alice:SetPos(V(0, 0, 0))
        bob:SetPos(V(300, 40, 0))

        local dmg = {}
        function dmg:GetAttacker() return alice end
        function dmg:GetInflictor() return alice end
        function dmg:GetDamage() return 12.345 end
        function dmg:GetDamageType() return 2 end
        server:Run("PostEntityTakeDamage", bob, dmg, true)
        server:Run("PostEntityTakeDamage", bob, dmg, false) -- blocked: not counted
        server:Run("PlayerDeath", bob, alice, alice)
        local traced
        env.util.TraceLine = function(t) traced = t return { HitPos = env.Vector(t.start.x + 500, t.start.y, t.start.z), Entity = env.NULL } end
        server:Run("EntityFireBullets", alice, { Src = V(0, 0, 64), Dir = V(1, 0, 0), Num = 1, Damage = 0 })
        server:Run("PlayerSay", alice, "hello", false)
        local prop = env.ents.Create("prop_physics")
        prop:SetModel("models/props_c17/oildrum001.mdl")
        prop:Spawn()
        server:Run("PlayerSpawnedProp", alice, "models/props_c17/oildrum001.mdl", prop)
        local player = Players.GetByEntity(alice)
        player.money.Add(50, "found")
        env.OGP.Ranks.Create("vip", { name = "VIP" })
        env.OGP.Permissions.SetRank(player, "vip")
        Log.Flush()

        local damage = find(Log, { category = "combat.damage" })
        T.eq(#damage, 1)
        T.eq(damage[1].actor, aliceId)
        T.eq(damage[1].target, bobId)
        T.eq(damage[1].data.amount, 12.35)
        T.eq(damage[1].data.from[1], 0, "where the attacker stood")
        T.eq(damage[1].pos.x, 300, "where the victim was")

        local death = find(Log, { category = "player.death" })[1]
        T.eq(death.actor, aliceId)
        T.eq(death.target, bobId)

        local shot = find(Log, { category = "combat.shot" })[1]
        T.eq(shot.actor, aliceId)
        T.eq(shot.pos.z, 64, "from the gun")
        T.eq(shot.data.to[1], 500, "to where the bullet went")
        T.eq(traced.filter, alice, "the shooter is not what the bullet hits")

        T.eq(find(Log, { category = "chat.say" })[1].data.text, "hello")
        local spawned = find(Log, { category = "spawn.prop" })[1]
        T.eq(spawned.data.model, "models/props_c17/oildrum001.mdl")
        T.eq(spawned.target, "prop_physics#" .. prop:EntIndex())
        local money = find(Log, { category = "economy.money" })[1]
        T.eq(money.data.delta, 50)
        T.eq(money.data.reason, "found")
        T.eq(find(Log, { category = "admin.rank" })[1].data.rank, "vip")
        T.eq(#find(Log, { player = bob, category = "combat.*" }), 1, "bob was hurt once")

        Log.SetEnabled("combat.shot", false)
        server:Run("EntityFireBullets", alice, { Src = V(0, 0, 64), Dir = V(1, 0, 0) })
        T.eq(Log.Pending(), 0, "a category switched off costs nothing")
    end)

    T.test("positions are taken for the living players who moved or turned, and a scene brings events and positions together", function()
        local world, server, env, Log = setup()
        local alice, bob = join(world, "alice"), join(world, "bob")
        local V = env.Vector
        for _, ply in ipairs({ alice, bob }) do
            ply.alive, ply.health, ply.eye = true, 100, { p = 0, y = 0, r = 0 }
            function ply:EyeAngles() return self.eye end
        end
        alice:SetPos(V(0, 0, 0))
        bob:SetPos(V(1000, 0, 0))
        T.eq(Log.SamplePositions(), 2, "the first time, everyone")
        world.time = world.time + 1
        T.eq(Log.SamplePositions(), 0, "nobody moved")
        alice:SetPos(V(4, 0, 0))
        T.eq(Log.SamplePositions(), 0, "a few units are not a move")
        alice:SetPos(V(100, 0, 0))
        bob.eye = { p = 0, y = 90, r = 0 }
        world.time = world.time + 1
        T.eq(Log.SamplePositions(), 2, "one walked, the other turned")
        bob.alive = false
        world.time = world.time + 1
        T.eq(Log.SamplePositions(), 0, "the dead are not followed")

        Log.Category("demo.boom", {})
        Log.Write("demo.boom", { actor = alice, pos = V(100, 0, 0) })
        Log.Flush()
        Log.FlushPositions()

        local positions
        Log.Positions({}, function(p) positions = p end)
        local aliceId = env.OGP.Players.IdOf(alice)
        T.eq(#positions[aliceId], 2)
        T.eq(positions[aliceId][2].pos.x, 100)
        T.eq(positions[aliceId][1].health, 100)
        T.truthy(positions[aliceId][1].time < positions[aliceId][2].time, "oldest first")

        local scene
        Log.Scene({ time = Log.Now(), before = 5000 }, function(s) scene = s end)
        T.eq(#scene.events, 1)
        T.eq(scene.events[1].category, "demo.boom")
        T.eq(#scene.positions[env.OGP.Players.IdOf(bob)], 2)

        env.OGP.DB.QueryNow("UPDATE ogp_log_pos SET time = 0")
        T.eq(Log.PurgePositions(), 4)
    end)

    T.test("ogp_logs is suspended; it lists, switches and searches", function()
        local world, server, env, Log = setup()
        T.eq(server.commands.ogp_logs, nil)
        Log.Category("demo.tick", { description = "A tick" })
        server:Dispatch("ogp_logs", "categories")
        T.contains(server:Text(), "demo.tick")
        server:Dispatch("ogp_logs", "off", "demo.tick")
        T.falsy(Log.IsEnabled("demo.tick"))
        server:Dispatch("ogp_logs", "on", "demo.tick")
        T.truthy(Log.IsEnabled("demo.tick"))
        Log.Write("demo.tick", { actor = "someone", data = { word = "needle" } })
        server:ClearOutput()
        server:Dispatch("ogp_logs", "find", "category=demo.*", "text=needle")
        T.contains(server:Text(), "someone")
        T.contains(server:Text(), "needle")
        server:Dispatch("ogp_logs", "count", "category=demo.tick")
        T.contains(server:Text(), "1 events.")
    end)
end
