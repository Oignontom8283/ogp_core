-- The logs of OGP: what happens on the server, kept in the database (OGP.DB) to be searched, counted and replayed. This is the engine;
-- OGP Admin is the window that shows it. Everything is raw data: a category, when, where, who did it, to whom, and the details.
--
-- Recording (cheap: an event is kept in memory, and every second all of them go to the database in one transaction):
--   OGP.Log.Category("shop.buy", { description = "A player buys something", enabled = true })
--   OGP.Log.Write("shop.buy", { actor = ply, target = otherPly, pos = ply:GetPos(), data = { item = "pistol", price = 200 } })
--
-- Searching (every filter is optional; the callback runs at once with SQLite, later with MySQL):
--   OGP.Log.Find({ category = "combat.*", player = id, from = ms, to = ms, near = { pos = vec, radius = 500 }, text = "pistol",
--                  map = "gm_construct", limit = 200, order = "desc", before = id }, function(events, err) end)
--   OGP.Log.Count(filter, function(n) end)
--   OGP.Log.Group(filter, "category" | "actor" | "target" | "map" | "minute" | "hour" | "day", function(groups) end)
--
-- An event read back: { id, time (ms since 1970), server, map, category, actor, target, pos = Vector or nil, data = table }.
-- actor and target are ids of players (OGP.Players.IdOf) or, for anything else, "<class>#<index>".
--
-- Each category is switched on or off in garrysmod/data/ogp_core/logs.txt (section [categories]); events older than
-- retention_days are removed now and then. Several servers can share one MySQL database: server_id tells them apart.

OGP.Log = OGP.Log or {}
local Log = OGP.Log
local DB = OGP.DB

local TABLE = "ogp_log"

local Config = OGP.Config.File("logs", { addon = "ogp_core" })
Config.Add("enabled", true, "Keep logs at all (each category is also switched on or off below)")
Config.Add("retention_days", 30, "Days an event is kept (0: forever)", { min = 0, max = 3650, integer = true })
Config.Add("flush_seconds", 1, "Seconds between two writes of the events to the database", { min = 0.1, max = 60 })
Config.Add("server_id", "main", "The name of this server in the logs (servers that share a MySQL database need different names)",
    { maxLength = 32 })
Log.Config = Config

DB.Migrate("ogp_core.logs", {
    function(T)
        return {
            "CREATE TABLE IF NOT EXISTS " .. TABLE .. " (id " .. T.id .. ", time " .. T.int .. " NOT NULL, server " .. T.key(32) ..
                " NOT NULL, map " .. T.key(64) .. " NOT NULL, category " .. T.key(64) .. " NOT NULL, actor " .. T.key(64) ..
                ", target " .. T.key(64) .. ", x " .. T.real .. ", y " .. T.real .. ", z " .. T.real .. ", data " .. T.text .. ")",
            "CREATE INDEX ogp_log_time ON " .. TABLE .. " (time)",
            "CREATE INDEX ogp_log_category ON " .. TABLE .. " (category, time)",
            "CREATE INDEX ogp_log_actor ON " .. TABLE .. " (actor, time)",
            "CREATE INDEX ogp_log_target ON " .. TABLE .. " (target, time)",
        }
    end,
}, { [TABLE] = "append" })

-- Time ---------------------------------------------------------------------------------------------------------------------------

-- Milliseconds since 1970, to the millisecond: the clock of the computer at start, then the game's precise counter.
local startClock, startSys = os.time(), SysTime()
function Log.Now()
    return startClock * 1000 + math.floor((SysTime() - startSys) * 1000)
end

-- Categories ---------------------------------------------------------------------------------------------------------------------

Log._categories = Log._categories or {} -- id -> { id, description, enabled }
local enabled = {}                       -- id -> true when it is recorded (kept in step with the settings)

local CATEGORY_PATTERN = "^[a-z][a-z0-9_]*%.[a-z0-9_.]+$"

local function settingOf(id) return (string.gsub(id, "%.", "_")) end

local function refresh(id)
    enabled[id] = Config.enabled and Config.Get(settingOf(id)) == true or nil
end

-- Declares a category of events: "<addon or area>.<what>" ("combat.damage", "shop.buy"). enabled: recorded unless switched off.
function Log.Category(id, def)
    if type(id) ~= "string" or not string.match(id, CATEGORY_PATTERN) then
        error("OGP.Log.Category: the id looks like 'area.what', got '" .. tostring(id) .. "'", 2)
    end
    def = def or {}
    local description = type(def.description) == "string" and def.description or id
    Log._categories[id] = { id = id, description = description, enabled = def.enabled ~= false }
    Config.Add(settingOf(id), def.enabled ~= false, description, { category = "categories" })
    Config.OnChange(settingOf(id), function() refresh(id) end)
    refresh(id)
end

-- Every category, sorted, with whether it is recorded now.
function Log.Categories()
    local list = {}
    for id, def in pairs(Log._categories) do list[#list + 1] = { id = id, description = def.description, enabled = enabled[id] == true } end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

-- Switches a category on or off (and writes it in logs.txt).
function Log.SetEnabled(id, on)
    if not Log._categories[id] then return false, "no log category '" .. tostring(id) .. "'" end
    return Config.Set(settingOf(id), on == true)
end

function Log.IsEnabled(id) return enabled[id] == true end

Config.OnChange("enabled", function()
    for id in pairs(Log._categories) do refresh(id) end
end)

-- Recording ----------------------------------------------------------------------------------------------------------------------

local buffer, count = {}, 0
local MAX_BUFFER = 50000 -- when the database cannot keep up (or is down), the oldest events go

-- Who: a player's id, "<class>#<index>" for another entity, the text given, or nil.
function Log.Who(value)
    if value == nil then return nil end
    if type(value) == "string" then return value end
    if type(value) == "table" and value.id and value.GetEntity then return value.id end -- an OGP player
    if IsValid(value) then
        if value:IsPlayer() then return OGP.Players.IdOf(value) end
        return value:GetClass() .. "#" .. value:EntIndex()
    end
    return nil
end

local map = game.GetMap and game.GetMap() or "unknown"

-- Records an event of a category (nothing happens when the category is off). fields: actor, target, pos, data (a table).
function Log.Write(category, fields)
    if not enabled[category] then
        if not Log._categories[category] then error("OGP.Log.Write: the category '" .. tostring(category) .. "' was not declared", 2) end
        return false
    end
    fields = fields or {}
    local pos = fields.pos
    count = count + 1
    buffer[count] = { Log.Now(), category, Log.Who(fields.actor), Log.Who(fields.target), pos and pos.x, pos and pos.y, pos and pos.z, fields.data }
    if count >= MAX_BUFFER then
        table.remove(buffer, 1)
        count = count - 1
        if not Log._overflowWarned then
            Log._overflowWarned = true
            Log.Warn("Logs: the database does not keep up; the oldest events waiting are dropped")
        end
    end
    return true
end

local CHUNK = 100
local COLUMNS = " (time, server, map, category, actor, target, x, y, z, data) VALUES "
local ROW = "(?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"

-- Writes the events waiting, in one transaction. wait = true: the server waits for the end (shutdown).
function Log.Flush(wait)
    if count == 0 then return end
    local events = buffer
    buffer, count = {}, 0
    local server = Config.server_id
    local statements = {}
    for first = 1, #events, CHUNK do
        local last = math.min(first + CHUNK - 1, #events)
        local params, rows = { n = 0 }, {}
        for i = first, last do
            local e = events[i]
            local data = e[8] ~= nil and util.TableToJSON(type(e[8]) == "table" and e[8] or { value = e[8] }) or nil
            local values = { e[1], server, map, e[2], e[3], e[4], e[5], e[6], e[7], data }
            for k = 1, 10 do params[params.n + k] = values[k] end
            params.n = params.n + 10
            rows[#rows + 1] = ROW
        end
        statements[#statements + 1] = { "INSERT INTO " .. TABLE .. COLUMNS .. table.concat(rows, ", "), params }
    end
    DB.Transaction(statements, function(ok)
        if not ok then -- kept for the next try, in front of what came meanwhile
            for i = #events, 1, -1 do table.insert(buffer, 1, events[i]) end
            count = #buffer
        end
    end, wait)
end

-- How many events wait in memory.
function Log.Pending() return count end

if timer.Create then
    timer.Create("OGP.Log.Flush", Config.flush_seconds, 0, function() Log.Flush() end)
    Config.OnChange("flush_seconds", function(v) timer.Adjust("OGP.Log.Flush", v, 0) end)
end

hook.Add("ShutDown", "OGP.Log", function() Log.Flush(true) end)
hook.Add("OGP.DBBeforeSwitch", "OGP.Log", function() Log.Flush(true) end)

-- Keeping ------------------------------------------------------------------------------------------------------------------------

-- Removes the events older than retention_days, a few thousand at a time (the server never stops long). Returns how many.
function Log.Purge()
    if Config.retention_days <= 0 then return 0 end
    local limit = Log.Now() - Config.retention_days * 86400000
    local removed = 0
    for _ = 1, 20 do
        local rows = DB.QueryNow("SELECT id FROM " .. TABLE .. " WHERE time < ? ORDER BY time LIMIT 5000", { limit })
        if not rows or #rows == 0 then break end
        local ids = {}
        for i, row in ipairs(rows) do ids[i] = tonumber(row.id) end
        DB.QueryNow("DELETE FROM " .. TABLE .. " WHERE id IN (" .. table.concat(ids, ",") .. ")")
        removed = removed + #rows
        if #rows < 5000 then break end
    end
    return removed
end

if timer.Create then timer.Create("OGP.Log.Purge", 3600, 0, function() Log.Purge() end) end
hook.Add("InitPostEntity", "OGP.Log.Purge", function() timer.Simple(30, function() Log.Purge() end) end)

-- Searching ----------------------------------------------------------------------------------------------------------------------

local MAX_LIMIT = 10000

-- The WHERE of a filter, and its values.
local function whereOf(filter)
    filter = filter or {}
    local parts, params = {}, { n = 0 }
    local function add(text, ...)
        parts[#parts + 1] = text
        for i = 1, select("#", ...) do
            params.n = params.n + 1
            params[params.n] = select(i, ...)
        end
    end
    local function category(value)
        if string.sub(value, -2) == ".*" then return "category LIKE ?", (string.gsub(string.sub(value, 1, -2), "[%%_]", "")) .. "%" end
        return "category = ?", value
    end
    if type(filter.category) == "string" then
        add(category(filter.category))
    elseif type(filter.category) == "table" and #filter.category > 0 then
        local any = {}
        local values = {}
        for _, value in ipairs(filter.category) do
            local text, v = category(tostring(value))
            any[#any + 1] = text
            values[#values + 1] = v
        end
        add("(" .. table.concat(any, " OR ") .. ")", unpack(values))
    end
    if filter.actor then add("actor = ?", Log.Who(filter.actor)) end
    if filter.target then add("target = ?", Log.Who(filter.target)) end
    if filter.player then
        local who = Log.Who(filter.player)
        add("(actor = ? OR target = ?)", who, who)
    end
    if filter.from then add("time >= ?", tonumber(filter.from)) end
    if filter.to then add("time <= ?", tonumber(filter.to)) end
    if filter.map then add("map = ?", tostring(filter.map)) end
    if filter.server then add("server = ?", tostring(filter.server)) end
    if filter.before then add("id < ?", tonumber(filter.before)) end
    if filter.after then add("id > ?", tonumber(filter.after)) end
    if type(filter.near) == "table" and filter.near.pos then
        local p, r = filter.near.pos, tonumber(filter.near.radius) or 500
        add("x BETWEEN ? AND ? AND y BETWEEN ? AND ? AND z BETWEEN ? AND ?", p.x - r, p.x + r, p.y - r, p.y + r, p.z - r, p.z + r)
    end
    if type(filter.text) == "string" and filter.text ~= "" then
        add("data LIKE ?", "%" .. string.gsub(filter.text, "[%%_]", "") .. "%")
    end
    return #parts > 0 and (" WHERE " .. table.concat(parts, " AND ")) or "", params
end
Log.WhereOf = whereOf

local function eventOf(row)
    local x, y, z = tonumber(row.x), tonumber(row.y), tonumber(row.z)
    return {
        id = tonumber(row.id), time = tonumber(row.time), server = row.server, map = row.map, category = row.category,
        actor = row.actor, target = row.target, pos = x and Vector(x, y, z) or nil,
        data = row.data and util.JSONToTable(row.data) or nil,
    }
end

-- The events that match a filter, newest first unless order = "asc". callback(events) or callback(nil, err).
-- Paging: pass the id of the last event seen as `before` (newest first) or `after` (order = "asc").
function Log.Find(filter, callback)
    filter = filter or {}
    local where, params = whereOf(filter)
    local limit = math.min(math.max(math.floor(tonumber(filter.limit) or 100), 1), MAX_LIMIT)
    local order = filter.order == "asc" and "ASC" or "DESC"
    params.n = params.n + 1
    params[params.n] = limit
    DB.Query("SELECT * FROM " .. TABLE .. where .. " ORDER BY time " .. order .. ", id " .. order .. " LIMIT ?", params, function(rows, err)
        if err then return callback(nil, err) end
        local events = {}
        for i, row in ipairs(rows) do events[i] = eventOf(row) end
        callback(events)
    end)
end

-- How many events match a filter. callback(n) or callback(nil, err).
function Log.Count(filter, callback)
    local where, params = whereOf(filter)
    DB.Query("SELECT COUNT(*) AS n FROM " .. TABLE .. where, params, function(rows, err)
        if err then return callback(nil, err) end
        callback(tonumber(rows[1] and rows[1].n) or 0)
    end)
end

local PERIODS = { minute = 60000, hour = 3600000, day = 86400000 }
local COLUMNS_BY = { category = "category", actor = "actor", target = "target", map = "map", server = "server" }

-- The events that match a filter, counted by a column or by period of time (minute, hour, day: the key is the start of the period,
-- in ms). callback({ { key = ..., count = n }, ... }) sorted by key, or callback(nil, err).
function Log.Group(filter, by, callback)
    local where, params = whereOf(filter)
    local key
    if COLUMNS_BY[by] then
        key = COLUMNS_BY[by]
    elseif PERIODS[by] then
        key = "(time - (time % " .. PERIODS[by] .. "))"
    else
        error("OGP.Log.Group: group by category, actor, target, map, server, minute, hour or day", 2)
    end
    DB.Query("SELECT " .. key .. " AS k, COUNT(*) AS n FROM " .. TABLE .. where .. " GROUP BY " .. key .. " ORDER BY k", params, function(rows, err)
        if err then return callback(nil, err) end
        local groups = {}
        for i, row in ipairs(rows) do groups[i] = { key = PERIODS[by] and tonumber(row.k) or row.k, count = tonumber(row.n) } end
        callback(groups)
    end)
end
