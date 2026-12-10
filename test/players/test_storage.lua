return function(T, Mock, root)
    T.test("the old JSON files of players go into the database at start, what they say wins, and they are kept in imported/", function()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        local alice = world:NewClient("alice")
        local id = alice.localPlayer:SteamID64()
        -- before: the database already knows alice; a file written while the server was off gives her a rank
        world.sqlite = world.sqlite or OGP_SQLITE_OPEN()
        world.sqlite("CREATE TABLE ogp_player_data (player VARCHAR(64) NOT NULL, name VARCHAR(128) NOT NULL, value TEXT NOT NULL, updated INTEGER NOT NULL, PRIMARY KEY (player, name))")
        world.sqlite("INSERT INTO ogp_player_data VALUES ('" .. id .. "', 'shop.coins', '[3]', 0)")
        world.sqlite("INSERT INTO ogp_player_data VALUES ('" .. id .. "', 'ogp_core.rank', '[\"vip\"]', 0)")
        local text = '{ "format": 1, "data": { "ogp_core.rank": "owner", "shop.title": "boss" } }'
        server.files["ogp/players/" .. id .. ".json"] = text
        server.files["ogp/players/" .. id .. "_backup.json"] = text
        server.files["ogp/players/broken.json"] = "{ not json"
        server:Boot()

        T.eq(server:Stored(id, "ogp_core.rank"), "owner", "the file wins")
        T.eq(server:Stored(id, "shop.title"), "boss")
        T.eq(server:Stored(id, "shop.coins"), 3, "what the file does not say stays")
        T.eq(server.files["ogp/players/" .. id .. ".json"], nil, "moved")
        T.eq(server.files["ogp/players/" .. id .. "_backup.json"], nil)
        T.eq(server.files["ogp/players/imported/" .. id .. ".json"], text, "kept, as it was")
        T.truthy(server.files["ogp/players/broken.json"], "a file that cannot be read stays")
        T.contains(server:Text(), "could not be read")
        T.contains(server:Text(), "The data of 1 player(s) moved")

        alice:Boot()
        local p = server.env.OGP.Players.GetByEntity(alice.localPlayer)
        T.eq(p:GetData("shop.title"), "boss")
        T.eq(p:GetData("ogp_core.rank"), "owner")
    end)

    T.test("what is waiting is written at shutdown, and the data is there on the next start", function()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        local alice = world:NewClient("alice")
        alice:Boot()
        local p = server.env.OGP.Players.GetByEntity(alice.localPlayer)
        p:SetData("shop.coins", 41)
        T.eq(server:Stored(p.id, "shop.coins"), nil)
        server:Run("ShutDown")
        T.eq(server:Stored(p.id, "shop.coins"), 41, "written before the server stops")

        local again = world:NewServer()
        again:Boot()
        T.eq(again:Stored(p.id, "shop.coins"), 41, "the database outlives the server")
        local record
        again.env.OGP.Players.GetRecord(p.id):ReadData("shop.coins", function(ok, v) record = v end)
        world:Flush()
        T.eq(record, 41)
    end)

    T.test("a connected player's data is read once, when they connect; GetData then asks nothing", function()
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        server:Boot()
        local alice = world:NewClient("alice")
        alice:Boot()
        server:Run("PlayerInitialSpawn", alice.localPlayer) -- as the engine does when the player spawns
        local p = server.env.OGP.Players.GetByEntity(alice.localPlayer)
        T.truthy(server.env.OGP.Players.Storage.IsLoaded(p.id), "read at spawn")
        local before = server:CountQueries("SELECT name, value FROM ogp_player_data")
        for _ = 1, 20 do p:GetData("shop.coins", 0) end
        T.eq(server:CountQueries("SELECT name, value FROM ogp_player_data"), before)
        T.truthy(server.env.OGP.Players.Storage.IsLoaded(p.id))
        world:Disconnect(alice)
        T.falsy(server.env.OGP.Players.Storage.IsLoaded(p.id), "and leaves the memory with them")
    end)
end
