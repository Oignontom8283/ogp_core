return function(T, Mock, root)
    local function boot(files, before)
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        for path, text in pairs(files or {}) do server.files[path] = text end
        if before then before(server.env, world) end
        server:Load()
        return world, server, server.env.OGP.DB
    end

    -- A mysqloo that answers from a SQLite of its own (the MySQL server), typed as mysqloo gives it (numbers as numbers, NULL left
    -- out). MySQL's AUTO_INCREMENT is read as SQLite's.
    local function fakeMySQL(env, world, opts)
        opts = opts or {}
        local made = { store = OGP_SQLITE_OPEN() }
        env.util.IsBinaryModuleInstalled = function(name) return name == "mysqloo" end
        env.require = function(name)
            if name ~= "mysqloo" then return require(name) end
            env.mysqloo = {
                connect = function(host, user, password, database, port)
                    local db = { host = host, user = user, password = password, database = database, port = port }
                    made.db = db
                    function db:connect() if opts.fail then self:onConnectionFailed(opts.fail) end end
                    function db:wait() end
                    function db:escape(text) return (string.gsub(text, "'", "''")) end
                    function db:query(text)
                        local q = { text = text }
                        function q:start()
                            made.queries = (made.queries or 0) + 1
                            local sqliteText = string.gsub(text, "BIGINT PRIMARY KEY AUTO_INCREMENT", "INTEGER PRIMARY KEY AUTOINCREMENT")
                            local result, err = made.store(sqliteText)
                            if result == false then return self:onError(err) end
                            local data = {}
                            for i, row in ipairs(result or {}) do
                                data[i] = {}
                                for k, v in pairs(row) do
                                    -- mysqloo gives a number for a number column, a string for a text one: a SteamID64 in a VARCHAR
                                    -- stays text; here, text that a double holds exactly is read as a number column would be
                                    local n = tonumber(v)
                                    local exact = n and (#v <= 15 or string.format("%.0f", n) == v)
                                    if v ~= "NULL" then data[i][k] = exact and n or v end
                                end
                            end
                            self:onSuccess(data)
                        end
                        function q:wait() end
                        return q
                    end
                    return db
                end,
            }
        end
        return made
    end

    T.test("values go in a query through ?, escaped; rows come back as strings, NULL as nil", function()
        local world, server, DB = boot()
        T.eq(DB.Driver(), "sqlite")
        T.eq(DB.Bind("SELECT ?, ?, ?, ?, ?", { "it's", 3, 2.5, true, nil, n = 5 }), "SELECT 'it''s', 3, 2.5, 1, NULL")
        T.falsy(pcall(DB.Bind, "SELECT ?", {}), "a missing value is an error")
        T.falsy(pcall(DB.Bind, "SELECT ?", { 0 / 0 }), "not a number neither")
        T.falsy(pcall(DB.Bind, "SELECT ?", { {} }), "nor a table")

        T.eq(select(2, DB.QueryNow("CREATE TABLE t (name TEXT, n INTEGER, x REAL, maybe TEXT)")), nil)
        DB.Query("INSERT INTO t VALUES (?, ?, ?, ?)", { "Robert'); DROP TABLE t;--", 7, 0.5, nil, n = 4 })
        local got
        DB.Query("SELECT * FROM t WHERE n = ?", { 7 }, function(rows) got = rows end)
        T.eq(#got, 1, "the callback ran at once with SQLite")
        T.eq(got[1].name, "Robert'); DROP TABLE t;--", "the text is stored as it is")
        T.eq(got[1].n, "7")
        T.eq(got[1].x, "0.5")
        T.eq(got[1].maybe, nil)
        local none = DB.QueryNow("SELECT * FROM t WHERE n = ?", { 8 })
        T.eq(#none, 0, "no row: an empty list")
        local rows, err = DB.QueryNow("SELECT * FROM nowhere")
        T.eq(rows, nil)
        T.contains(err, "no such table")
        T.contains(server:Text(), "Database error")
    end)

    T.test("a transaction is all or nothing", function()
        local world, server, DB = boot()
        DB.QueryNow("CREATE TABLE t (n INTEGER PRIMARY KEY)")
        local result
        DB.Transaction({ { "INSERT INTO t VALUES (?)", { 1 } }, { "INSERT INTO t VALUES (?)", { 2 } } }, function(ok) result = ok end)
        T.eq(result, true)
        DB.Transaction({ { "INSERT INTO t VALUES (?)", { 3 } }, { "INSERT INTO t VALUES (?)", { 1 } } }, function(ok) result = ok end)
        T.eq(result, false, "the second breaks the key")
        T.eq(#DB.QueryNow("SELECT n FROM t"), 2, "and the first is undone")
    end)

    T.test("the tables of an addon are made step by step, each step once, and a new step runs alone later", function()
        local world, server, DB = boot()
        local runs = 0
        local steps = {
            function(Ty) runs = runs + 1 return "CREATE TABLE shop_items (id " .. Ty.id .. ", name " .. Ty.key(64) .. " NOT NULL)" end,
            function() runs = runs + 1 return { "CREATE INDEX shop_items_name ON shop_items (name)", "INSERT INTO shop_items (name) VALUES ('a')" } end,
        }
        T.truthy(DB.Migrate("shop", steps))
        T.eq(runs, 2)
        T.truthy(DB.Migrate("shop", steps))
        T.eq(runs, 2, "nothing runs again")
        steps[3] = function() runs = runs + 1 return "ALTER TABLE shop_items ADD COLUMN price INTEGER NOT NULL DEFAULT 0" end
        T.truthy(DB.Migrate("shop", steps))
        T.eq(runs, 3)
        T.eq(DB.QueryNow("SELECT version FROM ogp_schema WHERE owner = 'shop'")[1].version, "3")
        steps[4] = function() return "NOT SQL" end
        local ok, err = DB.Migrate("shop", steps)
        T.falsy(ok)
        T.truthy(err)
        T.eq(DB.QueryNow("SELECT version FROM ogp_schema WHERE owner = 'shop'")[1].version, "3", "a failed step is not counted")
    end)

    T.test("with MySQL asked for and no module, the server says so loudly, names the file it needs, and uses SQLite", function()
        local world, server, DB = boot({ ["ogp_core/database.txt"] = 'driver = "mysql"\n' }, function(env)
            env.util.IsBinaryModuleInstalled = function() return false end
            env.system = { IsLinux = function() return true end, IsOSX = function() return false end }
            env.jit = { arch = "x64" }
        end)
        T.eq(DB.Driver(), "sqlite")
        T.contains(server:Text(), "MySQL IS NOT USED")
        T.contains(server:Text(), "Linux 64-bit")
        T.contains(server:Text(), "garrysmod/lua/bin/gmsv_mysqloo_linux64.dll")
        local env = server.env
        env.system = { IsLinux = function() return false end, IsOSX = function() return false end }
        env.jit = { arch = "x86" }
        T.eq(DB.ModuleFile("mysqloo"), "gmsv_mysqloo_win32.dll")
    end)

    T.test("with mysqloo, queries go to MySQL with its settings; its typed values come back as strings", function()
        local made
        local world, server, DB = boot({
            ["ogp_core/database.txt"] = 'driver = "mysql"\n[mysql]\nhost = "db.example"\nport = 3307\ndatabase = "game"\nuser = "srv"\npassword = "s3cret"\n',
        }, function(env, w) made = fakeMySQL(env, w) end)
        T.eq(DB.Driver(), "mysql")
        T.eq(made.db.host, "db.example")
        T.eq(made.db.port, 3307)
        T.eq(made.db.password, "s3cret")
        T.eq(DB.Types().id, "BIGINT PRIMARY KEY AUTO_INCREMENT")
        DB.QueryNow("CREATE TABLE t (n INTEGER, maybe TEXT)")
        DB.QueryNow("INSERT INTO t VALUES (?, ?)", { 5, nil, n = 2 })
        local rows = DB.QueryNow("SELECT * FROM t")
        T.eq(rows[1].n, "5")
        T.eq(rows[1].maybe, nil)
        DB.QueryNow("INSERT INTO t VALUES (?, ?)", { 2 ^ 52 + 1, "x", n = 2 })
        T.eq(DB.QueryNow("SELECT n FROM t WHERE maybe = 'x'")[1].n, "4503599627370497", "a big whole number keeps its digits")
        T.truthy(made.queries >= 3)

        -- the password is in the file, never in what is listed (OGP Admin, ogp_config)
        for _, s in ipairs(server.env.OGP.Config.Get("ogp_core/database").List()) do
            if s.key == "password" then
                T.eq(s.value, nil)
                T.eq(s.shown, "(hidden)")
            end
        end
        T.falsy(string.find(server:Text(), "s3cret", 1, true), "nor in the log")
    end)

    T.test("MySQL that cannot be reached: SQLite, and why", function()
        local world, server, DB = boot({ ["ogp_core/database.txt"] = 'driver = "mysql"\n' },
            function(env, w) fakeMySQL(env, w, { fail = "Access denied" }) end)
        T.eq(DB.Driver(), "sqlite")
        T.contains(server:Text(), "Access denied")
    end)

    T.test("a switch copies every table both ways, writes what waits first, never empties the other side, and is kept in the file", function()
        local made
        local world, server, DB = boot(nil, function(env, w) made = fakeMySQL(env, w) end)
        local env = server.env
        T.eq(DB.Driver(), "sqlite")
        T.truthy(DB.Migrate("demo", { function(Ty) return "CREATE TABLE demo_log (id " .. Ty.id .. ", text " .. Ty.text .. " NOT NULL)" end },
            { demo_log = "append" }))
        for i = 1, 250 do DB.QueryNow("INSERT INTO demo_log (text) VALUES (?)", { "line " .. i }) end
        local alice = world:NewClient("alice")
        alice:Boot()
        local p = env.OGP.Players.GetByEntity(alice.localPlayer)
        p:SetData("shop.coins", 77) -- not written yet: the switch writes it first

        local ok, summary = DB.Switch("mysql")
        T.truthy(ok, tostring(summary))
        T.eq(DB.Driver(), "mysql")
        T.eq(summary.tables, 8, "the players, who was seen, the logs, the positions, the sanctions, the tickets with their messages and the demo")
        T.eq(summary.rows, 251)
        T.eq(made.store("SELECT COUNT(*) AS n FROM demo_log")[1].n, "250")
        T.eq(made.store("SELECT value FROM ogp_player_data WHERE name = 'shop.coins'")[1].value, "[77]")
        T.contains(server.files["ogp_core/database.txt"], "\ndriver = mysql", "kept for the next start")
        T.eq(p:GetData("shop.coins"), 77, "the player notices nothing")
        p:SetData("shop.coins", 78)
        world:Flush()
        T.eq(made.store("SELECT value FROM ogp_player_data WHERE name = 'shop.coins'")[1].value, "[78]", "writes go to MySQL now")

        -- another server shares the MySQL database: its rows stay, and come along on the way back
        made.store("INSERT INTO demo_log (text) VALUES ('from the other server')")
        local back, summary2 = DB.Switch("sqlite")
        T.truthy(back, tostring(summary2))
        T.eq(DB.Driver(), "sqlite")
        T.eq(made.store("SELECT COUNT(*) AS n FROM demo_log")[1].n, "251", "MySQL is not emptied")
        T.eq(DB.QueryNow("SELECT COUNT(*) AS n FROM demo_log")[1].n, "501", "the log rows are added, with new ids")
        T.eq(server:Stored(p.id, "shop.coins"), 78, "a keyed row is replaced by the newer one")
        T.contains(server.files["ogp_core/database.txt"], "\ndriver = sqlite")

        local same, why = DB.Switch("sqlite")
        T.falsy(same)
        T.contains(why, "already uses")
        T.falsy(DB.Switch("postgres"))
    end)

    T.test("a switch to a MySQL that cannot be reached changes nothing", function()
        local world, server, DB = boot(nil, function(env, w) fakeMySQL(env, w, { fail = "Access denied" }) end)
        local ok, why = DB.Switch("mysql")
        T.falsy(ok)
        T.contains(why, "Access denied")
        T.eq(DB.Driver(), "sqlite")
    end)

    T.test("ogp_db shows the database; switching is for the console, and asks for a code", function()
        local made
        local world, server, DB = boot(nil, function(env, w) made = fakeMySQL(env, w) end)
        T.truthy(server.commands.ogp_db)
        server:Dispatch("ogp_db", "status")
        T.contains(server:Text(), "Database: sqlite")
        T.contains(server:Text(), "ogp_player_data")
        server:Dispatch("ogp_db", "switch", "mysql")
        T.eq(DB.Driver(), "sqlite", "nothing moves before the confirmation")
        local code = string.match(server:Text(), "ogp_confirm (%d%d%d%d)")
        T.truthy(code)
        server:Dispatch("ogp_confirm", code)
        T.contains(server:Text(), "Now using mysql")
        T.eq(DB.Driver(), "mysql")
    end)
end
