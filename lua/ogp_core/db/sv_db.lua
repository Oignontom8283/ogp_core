-- The database of OGP: what the server writes often and reads by query (the data of players, the logs...). Ranks, jobs and settings
-- stay in files that people and programs edit, and that are read again without a restart.
--
-- By default it is the game's own SQLite (garrysmod/sv.db). With driver = "mysql" in garrysmod/data/ogp_core/database.txt and the
-- module mysqloo installed (garrysmod/lua/bin), it is a MySQL or MariaDB server, which several servers can share.
--
--   OGP.DB.Query("SELECT value FROM my_table WHERE id = ? AND n > ?", { id, 3 }, function(rows, err) end)
--   local rows, err = OGP.DB.QueryNow("SELECT ...", { ... })      -- waits for the answer: at start, or when it cannot wait
--   OGP.DB.Transaction({ { "INSERT ...", { a, b } }, { "UPDATE ...", { c } } }, function(ok, err) end)
--   OGP.DB.Migrate("my_addon", { function(T) return "CREATE TABLE ..." end, ... }, { my_table = "keyed" })   -- the tables of an addon
--   OGP.DB.Switch("mysql")                                          -- copies everything to the other database and uses it from now on
--
-- Values go in the text of a query only through `?`: they are escaped by the driver (a string, a number, true/false as 1/0, nil as
-- NULL). A row is a table column -> value; every value comes back as a string, and NULL as nil (with SQLite a text "NULL" too).
-- The callback of Query runs at once with SQLite, later with MySQL: code must not count on either.

OGP.DB = OGP.DB or {}
local DB = OGP.DB
local Log = OGP.Log

local Config = OGP.Config.File("database", { addon = "ogp_core" })
Config.Add("driver", "sqlite", "Where the data of players and the logs go: sqlite (the game's sv.db) or mysql (needs the module mysqloo)",
    { enum = { "sqlite", "mysql" } })
Config.Add("host", "127.0.0.1", "MySQL: the address of the server", { category = "mysql" })
Config.Add("port", 3306, "MySQL: the port", { category = "mysql", min = 1, max = 65535, integer = true })
Config.Add("database", "ogp", "MySQL: the name of the database", { category = "mysql" })
Config.Add("user", "ogp", "MySQL: the user", { category = "mysql" })
Config.Add("password", "", "MySQL: the password (never shown nor sent to players)", { category = "mysql", secret = true })
DB.Config = Config

-- Drivers -----------------------------------------------------------------------------------------------------------------------------

-- A value of a row as text. A whole number is written in full ("76561198000000001", never "7.6561198e+16").
local function textOf(value)
    if type(value) == "number" then
        if value % 1 == 0 and math.abs(value) < 2 ^ 63 then return string.format("%.0f", value) end
        return string.format("%.17g", value)
    end
    return tostring(value)
end

local function rowsOf(list, nullText)
    local rows = {}
    for i, row in ipairs(list or {}) do
        local out = {}
        for column, value in pairs(row) do
            if value ~= nil and not (nullText and value == "NULL") then out[column] = textOf(value) end
        end
        rows[i] = out
    end
    return rows
end

local SQLite = { name = "sqlite" }

function SQLite.escape(text) return sql.SQLStr(text) end

function SQLite.run(text)
    local result = sql.Query(text)
    if result == false then return nil, tostring(sql.LastError() or "unknown error") end
    return rowsOf(result, true)
end

function SQLite.query(text, callback) callback(SQLite.run(text)) end
function SQLite.queryNow(text) return SQLite.run(text) end

function SQLite.transaction(texts, callback)
    local _, beginErr = SQLite.run("BEGIN")
    if beginErr then return callback(false, beginErr) end
    for _, text in ipairs(texts) do
        local _, err = SQLite.run(text)
        if err then
            SQLite.run("ROLLBACK")
            return callback(false, err)
        end
    end
    local _, err = SQLite.run("COMMIT")
    callback(err == nil, err)
end

local MySQL = { name = "mysql" }

function MySQL.escape(text) return "'" .. MySQL.db:escape(tostring(text)) .. "'" end

function MySQL.query(text, callback)
    local q = MySQL.db:query(text)
    function q.onSuccess(_, data) callback(rowsOf(data)) end
    function q.onError(_, err) callback(nil, tostring(err)) end
    q:start()
    return q
end

function MySQL.queryNow(text)
    local rows, err, done
    local q = MySQL.query(text, function(r, e) rows, err, done = r, e, true end)
    if not done then q:wait() end
    if not done then return nil, "no answer from MySQL" end
    return rows, err
end

-- wait: the server stops until it is done (at shutdown, nothing must be lost).
function MySQL.transaction(texts, callback, wait)
    local db = MySQL.db
    if not db.createTransaction then -- an old mysqloo: one after another
        if wait then
            for _, text in ipairs(texts) do
                local _, err = MySQL.queryNow(text)
                if err then return callback(false, err) end
            end
            return callback(true)
        end
        local i = 0
        local function nextOne(_, err)
            if err then return callback(false, err) end
            i = i + 1
            if not texts[i] then return callback(true) end
            MySQL.query(texts[i], nextOne)
        end
        return nextOne()
    end
    local t = db:createTransaction()
    for _, text in ipairs(texts) do t:addQuery(db:query(text)) end
    local done = false
    function t.onSuccess() done = true callback(true) end
    function t.onError(_, err) done = true callback(false, tostring(err)) end
    t:start()
    if wait and not done and t.wait then t:wait() end
end

-- The file the game loads for the binary module `name` on this server: the game picks it by its own system and build, so this is
-- the one to put in garrysmod/lua/bin/ (".dll" on Linux too). Returns the file name and the system in words.
function DB.ModuleFile(name)
    local is64 = jit and (jit.arch == "x64" or jit.arch == "arm64")
    local suffix, words
    if system and system.IsLinux and system.IsLinux() then
        suffix, words = is64 and "linux64" or "linux", is64 and "Linux 64-bit" or "Linux 32-bit"
    elseif system and system.IsOSX and system.IsOSX() then
        suffix, words = is64 and "osx64" or "osx", is64 and "macOS 64-bit" or "macOS 32-bit"
    else
        suffix, words = is64 and "win64" or "win32", is64 and "Windows 64-bit" or "Windows 32-bit"
    end
    return "gmsv_" .. name .. "_" .. suffix .. ".dll", words
end

-- Connects to MySQL at once (the server waits: the tables must be there before anything is read). Returns true, or false and why.
local function connectMySQL()
    if util.IsBinaryModuleInstalled and not util.IsBinaryModuleInstalled("mysqloo") then
        local fileName, words = DB.ModuleFile("mysqloo")
        return false, "the module mysqloo is not installed: this server (" .. words .. ") needs garrysmod/lua/bin/" .. fileName ..
            " (from github.com/FredyH/MySQLOO, Releases)"
    end
    local ok, err = pcall(require, "mysqloo")
    if not ok or not mysqloo then return false, "the module mysqloo could not be loaded: " .. tostring(err) end
    local db = mysqloo.connect(Config.host, Config.user, Config.password, Config.database, Config.port)
    local failed
    function db.onConnectionFailed(_, why) failed = tostring(why) end
    db:connect()
    db:wait()
    if failed then return false, "could not connect to " .. Config.host .. ":" .. Config.port .. ": " .. failed end
    if db.setAutoReconnect then db:setAutoReconnect(true) end
    if db.setCharacterSet then db:setCharacterSet("utf8mb4") end
    MySQL.db = db
    return true
end

local driver = SQLite

-- Chooses the driver from the settings. With MySQL asked for and not reachable, the server says so loudly and uses SQLite: the data
-- written meanwhile stays in sv.db.
function DB.Connect()
    driver = SQLite
    if Config.driver == "mysql" then
        local ok, why = connectMySQL()
        if ok then
            driver = MySQL
            Log.Info("Database: MySQL %s:%d/%s", Config.host, Config.port, Config.database)
        else
            Log.Banner("OGP: MySQL IS NOT USED", {
                why,
                "The data of players and the logs go to the game's SQLite (sv.db) until this is fixed.",
                "Settings: garrysmod/data/ogp_core/database.txt",
            })
        end
    end
    hook.Run("OGP.DBConnected", driver.name)
    return driver.name
end

function DB.Driver() return driver.name end
function DB.IsMySQL() return driver == MySQL end

-- Queries ---------------------------------------------------------------------------------------------------------------------------

local function literal(value)
    local kind = type(value)
    if value == nil then return "NULL" end
    if kind == "boolean" then return value and "1" or "0" end
    if kind == "number" then
        if value ~= value or value == math.huge or value == -math.huge then error("OGP.DB: a number must be finite", 4) end
        -- "%.0f", not "%d": the game's LuaJIT loses a whole number above 32 bits with "%d"
        if value % 1 == 0 and math.abs(value) < 2 ^ 53 then return string.format("%.0f", value) end
        return string.format("%.17g", value)
    end
    if kind == "string" then return driver.escape(value) end
    error("OGP.DB: a value is a string, a number, true/false or nil, got " .. kind, 4)
end

-- The text of a query with its values in place of the `?`.
function DB.Bind(text, params)
    if type(text) ~= "string" then error("OGP.DB: the query must be text", 3) end
    params = params or {}
    local count = select(2, string.gsub(text, "%?", ""))
    local given = params.n or table.maxn(params)
    if count ~= given then error(string.format("OGP.DB: the query has %d '?' but %d values were given", count, given), 3) end
    local i = 0
    return (string.gsub(text, "%?", function()
        i = i + 1
        return literal(params[i])
    end))
end

local function report(text, err)
    Log.Error("Database error: %s\n    in: %s", tostring(err), string.sub(text, 1, 300))
end

-- Runs a query; callback(rows) or callback(nil, err). Without a callback an error is only logged.
function DB.Query(text, params, callback)
    local bound = DB.Bind(text, params)
    driver.query(bound, function(rows, err)
        if err then report(bound, err) end
        if callback then callback(rows, err) end
    end)
end

-- Runs a query and waits for the answer: rows, or nil and err. With MySQL the server stops until it comes: keep it for the start
-- and for what cannot wait.
function DB.QueryNow(text, params)
    local bound = DB.Bind(text, params)
    local rows, err = driver.queryNow(bound)
    if err then report(bound, err) end
    return rows, err
end

-- Runs queries as one: all of them or none. statements: list of { text, params }. callback(ok, err).
-- With wait = true the server waits for the end (with MySQL too): for the shutdown.
function DB.Transaction(statements, callback, wait)
    local texts = {}
    for i, statement in ipairs(statements) do
        texts[i] = DB.Bind(statement[1], statement[2])
    end
    if #texts == 0 then
        if callback then callback(true) end
        return
    end
    driver.transaction(texts, function(ok, err)
        if not ok then report(table.concat(texts, "; "), err) end
        if callback then callback(ok, err) end
    end, wait)
end

-- Tables ----------------------------------------------------------------------------------------------------------------------------

-- The types of a column, the same words for both drivers:
--   T.id          a whole number the database counts up (the key of a table)
--   T.key(n)      text of at most n characters that can be a key or indexed (n up to 190)
--   T.text        long text (JSON...)
--   T.int, T.real a whole number (64 bits), a decimal number
function DB.Types()
    if driver == MySQL then
        return { id = "BIGINT PRIMARY KEY AUTO_INCREMENT", text = "MEDIUMTEXT", int = "BIGINT", real = "DOUBLE",
            key = function(n) return "VARCHAR(" .. math.floor(n) .. ")" end }
    end
    return { id = "INTEGER PRIMARY KEY AUTOINCREMENT", text = "TEXT", int = "INTEGER", real = "REAL",
        key = function(n) return "VARCHAR(" .. math.floor(n) .. ")" end }
end

local SCHEMA = "ogp_schema"
DB._migrations = DB._migrations or {} -- owner -> { steps = ..., tables = { name -> "keyed" | "append" } }

local function schemaVersion(owner)
    local rows = DB.QueryNow("SELECT version FROM " .. SCHEMA .. " WHERE owner = ?", { owner })
    return rows and rows[1] and tonumber(rows[1].version) or 0
end

-- Brings the tables of `owner` (an addon id) up to date: steps[i] is a function(T) that returns the SQL of step i (a text, or a list
-- of texts), run once, in order, at once. Never change a step that was published: add one. Returns true, or false and why.
-- tables names the tables the steps make, for DB.Switch to copy them:
--   "keyed"   rows with a key of their own (a player and a name...): copied over the rows with the same key
--   "append"  rows that only add up (logs, with an id the database counts): added with new ids, nothing overwritten
-- (several servers can share one MySQL database: a switch never empties the other side)
function DB.Migrate(owner, steps, tables)
    if type(owner) ~= "string" or owner == "" then error("OGP.DB.Migrate: give the id of the addon", 2) end
    for name, kind in pairs(tables or {}) do
        if type(name) ~= "string" or (kind ~= "keyed" and kind ~= "append") then
            error("OGP.DB.Migrate('" .. owner .. "'): tables are { name = \"keyed\" or \"append\" }", 2)
        end
    end
    DB._migrations[owner] = { steps = steps, tables = tables or {} }
    local T = DB.Types()
    local _, err = DB.QueryNow("CREATE TABLE IF NOT EXISTS " .. SCHEMA .. " (owner " .. T.key(64) .. " PRIMARY KEY, version " .. T.int .. " NOT NULL)")
    if err then return false, err end
    local version = schemaVersion(owner)
    for i = version + 1, #steps do
        local texts = steps[i](T)
        if type(texts) == "string" then texts = { texts } end
        for _, text in ipairs(texts) do
            local _, stepErr = DB.QueryNow(text)
            if stepErr then
                Log.Error("Database: step %d of '%s' failed: %s", i, owner, stepErr)
                return false, stepErr
            end
        end
        DB.QueryNow("REPLACE INTO " .. SCHEMA .. " (owner, version) VALUES (?, ?)", { owner, i })
    end
    return true
end

-- Switching ------------------------------------------------------------------------------------------------------------------------

-- Runs fn with `drv` as the driver in use, then puts the driver back. Everything in fn must wait for its answers.
local function using(drv, fn)
    local before = driver
    driver = drv
    local results = { pcall(fn) }
    driver = before
    if not results[1] then error(results[2], 0) end
    return unpack(results, 2, table.maxn(results))
end

local PAGE, CHUNK = 1000, 100

local function copyTable(from, to, name, kind)
    local copied, offset = 0, 0
    while true do
        local rows, err = using(from, function()
            return DB.QueryNow("SELECT * FROM " .. name .. " LIMIT ? OFFSET ?", { PAGE, offset })
        end)
        if err then return nil, err end
        if #rows == 0 then return copied end
        local columns, seen = {}, {}
        for _, row in ipairs(rows) do
            for column in pairs(row) do
                if not seen[column] and not (kind == "append" and column == "id") then
                    seen[column] = true
                    columns[#columns + 1] = column
                end
            end
        end
        table.sort(columns)
        local verb = kind == "keyed" and "REPLACE" or "INSERT"
        local statements = {}
        for first = 1, #rows, CHUNK do
            local groups, params = {}, { n = 0 }
            for i = first, math.min(first + CHUNK - 1, #rows) do
                local marks = {}
                for _, column in ipairs(columns) do
                    marks[#marks + 1] = "?"
                    params.n = params.n + 1
                    params[params.n] = rows[i][column]
                end
                groups[#groups + 1] = "(" .. table.concat(marks, ", ") .. ")"
            end
            statements[#statements + 1] = { verb .. " INTO " .. name .. " (" .. table.concat(columns, ", ") .. ") VALUES " .. table.concat(groups, ", "), params }
        end
        local ok, why = using(to, function()
            local done, failure
            DB.Transaction(statements, function(success, e) done, failure = success, e end, true)
            return done, failure
        end)
        if not ok then return nil, why end
        copied = copied + #rows
        offset = offset + PAGE
    end
end

-- Copies every table of OGP and of the addons (those given to DB.Migrate) from the database in use to `target` ("sqlite" or
-- "mysql"), then uses it from now on and writes it in database.txt. The server waits until it is done. Returns true and
-- { tables = n, rows = n }, or false and why (the server then keeps the database it had).
function DB.Switch(target)
    if target ~= "sqlite" and target ~= "mysql" then return false, "the database is sqlite or mysql" end
    if target == driver.name then return false, "the server already uses " .. target end
    local from, to = driver, SQLite
    if target == "mysql" then
        local ok, why = connectMySQL()
        if not ok then return false, why end
        to = MySQL
    end
    hook.Run("OGP.DBBeforeSwitch", target) -- what waits in memory is written first

    local owners = {}
    for owner in pairs(DB._migrations) do owners[#owners + 1] = owner end
    table.sort(owners)
    for _, owner in ipairs(owners) do
        local m = DB._migrations[owner]
        local ok, why = using(to, function() return DB.Migrate(owner, m.steps, m.tables) end)
        if not ok then return false, "the tables of " .. owner .. " could not be made: " .. tostring(why) end
    end

    local summary = { tables = 0, rows = 0 }
    for _, owner in ipairs(owners) do
        local names = {}
        for name in pairs(DB._migrations[owner].tables) do names[#names + 1] = name end
        table.sort(names)
        for _, name in ipairs(names) do
            local count, why = copyTable(from, to, name, DB._migrations[owner].tables[name])
            if not count then return false, "the table " .. name .. " could not be copied: " .. tostring(why) end
            summary.tables, summary.rows = summary.tables + 1, summary.rows + count
        end
    end

    driver = to
    Config.driver = target
    Config.Save() -- now: a server that stops right after must start on the new database
    Log.Info("Database: now %s (%d tables, %d rows copied)", target, summary.tables, summary.rows)
    hook.Run("OGP.DBConnected", driver.name)
    return true, summary
end

DB.Connect()
