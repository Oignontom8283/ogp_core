return function(T, Mock, root)
    local function boot(files, before)
        local world = Mock.NewWorld(root)
        local server = world:NewServer()
        for path, text in pairs(files or {}) do server.files[path] = text end
        if before then before(server.env, world) end
        server:Load()
        return world, server, server.env.OGP.DB
    end

    -- A mysqloo that answers from the world's SQLite, typed as mysqloo gives it (numbers as numbers, NULL left out).
    local function fakeMySQL(env, world, opts)
        opts = opts or {}
        local made = {}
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
                            local result, err = world.sqlite(text)
                            if result == false then return self:onError(err) end
                            local data = {}
                            for i, row in ipairs(result or {}) do
                                data[i] = {}
                                for k, v in pairs(row) do
                                    if v ~= "NULL" then data[i][k] = tonumber(v) or v end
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
end
