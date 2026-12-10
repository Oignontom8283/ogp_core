-- Where the players were, for replaying a moment: every positions_seconds, each living player who moved or turned since the last
-- time gets a row (position, where they look, health, weapon). A player who stands still writes nothing: they are where the last
-- row says. Table ogp_log_pos, kept positions_days (it is the biggest one).
--
--   OGP.Log.Positions({ from = ms, to = ms, player = id, map = "gm_construct" }, function(byPlayer) end)
--       byPlayer: id -> list of { time, pos = Vector, pitch, yaw, health, weapon }, oldest first
--   OGP.Log.Scene({ time = ms, before = 10000, after = 2000, near = { pos = vec, radius = 2000 } }, function(scene) end)
--       scene: { from, to, events = (as Find gives them, oldest first), positions = (as Positions gives them) }

local Log, DB = OGP.Log, OGP.DB
local Config = Log.Config

local TABLE = "ogp_log_pos"

Config.Add("positions", true, "Keep where the players are, for replaying a moment", { category = "positions" })
Config.Add("positions_seconds", 1, "Seconds between two positions of a player", { category = "positions", min = 0.1, max = 60 })
Config.Add("positions_days", 7, "Days the positions are kept (0: forever)", { category = "positions", min = 0, max = 3650, integer = true })

DB.Migrate("ogp_core.logs_positions", {
    function(T)
        return {
            "CREATE TABLE IF NOT EXISTS " .. TABLE .. " (id " .. T.id .. ", time " .. T.int .. " NOT NULL, server " .. T.key(32) ..
                " NOT NULL, map " .. T.key(64) .. " NOT NULL, player " .. T.key(64) .. " NOT NULL, x " .. T.real .. " NOT NULL, y " ..
                T.real .. " NOT NULL, z " .. T.real .. " NOT NULL, pitch " .. T.real .. ", yaw " .. T.real .. ", health " .. T.int ..
                ", weapon " .. T.key(64) .. ")",
            "CREATE INDEX ogp_log_pos_time ON " .. TABLE .. " (time)",
            "CREATE INDEX ogp_log_pos_player ON " .. TABLE .. " (player, time)",
        }
    end,
}, { [TABLE] = "append" })

local map = game.GetMap and game.GetMap() or "unknown"
local buffer, count = {}, 0
local last = setmetatable({}, { __mode = "k" }) -- player entity -> { x, y, z, pitch, yaw, health }

local MOVE, TURN = 8, 10 -- units, degrees: less is "did not move"

local function changed(before, x, y, z, pitch, yaw, health)
    if not before then return true end
    if math.abs(before[1] - x) > MOVE or math.abs(before[2] - y) > MOVE or math.abs(before[3] - z) > MOVE then return true end
    if math.abs(before[4] - pitch) > TURN or math.abs(math.AngleDifference and math.AngleDifference(before[5], yaw) or (before[5] - yaw)) > TURN then
        return true
    end
    return before[6] ~= health
end

local function round(v) return math.floor(v * 10 + 0.5) / 10 end

-- Takes the positions of the living players that moved (called every positions_seconds).
function Log.SamplePositions()
    if not (Config.enabled and Config.positions) then return 0 end
    local now, taken = Log.Now(), 0
    for _, ply in ipairs(player.GetAll()) do
        if IsValid(ply) and ply:Alive() then
            local pos, ang = ply:GetPos(), ply:EyeAngles()
            local x, y, z, pitch, yaw, health = round(pos.x), round(pos.y), round(pos.z), round(ang.p), round(ang.y), ply:Health()
            if changed(last[ply], x, y, z, pitch, yaw, health) then
                last[ply] = { x, y, z, pitch, yaw, health }
                local weapon = ply:GetActiveWeapon()
                count = count + 1
                buffer[count] = { now, OGP.Players.IdOf(ply), x, y, z, pitch, yaw, health, IsValid(weapon) and weapon:GetClass() or nil }
                taken = taken + 1
            end
        else
            last[ply] = nil -- the first position after a respawn is always written
        end
    end
    return taken
end

local CHUNK = 100

function Log.FlushPositions(wait)
    if count == 0 then return end
    local rows = buffer
    buffer, count = {}, 0
    local server = Log.Config.server_id
    local statements = {}
    for first = 1, #rows, CHUNK do
        local params, marks = { n = 0 }, {}
        for i = first, math.min(first + CHUNK - 1, #rows) do
            local r = rows[i]
            local values = { r[1], server, map, r[2], r[3], r[4], r[5], r[6], r[7], r[8], r[9] }
            for k = 1, 11 do params[params.n + k] = values[k] end
            params.n = params.n + 11
            marks[#marks + 1] = "(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"
        end
        statements[#statements + 1] = { "INSERT INTO " .. TABLE .. " (time, server, map, player, x, y, z, pitch, yaw, health, weapon) VALUES " ..
            table.concat(marks, ", "), params }
    end
    DB.Transaction(statements, nil, wait)
end

if timer.Create then
    timer.Create("OGP.Log.Positions", Config.positions_seconds, 0, function() Log.SamplePositions() end)
    Config.OnChange("positions_seconds", function(v) timer.Adjust("OGP.Log.Positions", v, 0) end)
    timer.Create("OGP.Log.FlushPositions", Config.flush_seconds, 0, function() Log.FlushPositions() end)
    timer.Create("OGP.Log.PurgePositions", 3600, 0, function() Log.PurgePositions() end)
end
hook.Add("ShutDown", "OGP.Log.Positions", function() Log.FlushPositions(true) end)
hook.Add("OGP.DBBeforeSwitch", "OGP.Log.Positions", function() Log.FlushPositions(true) end)

-- Removes the positions older than positions_days, a few thousand at a time. Returns how many.
function Log.PurgePositions()
    if Config.positions_days <= 0 then return 0 end
    local limit = Log.Now() - Config.positions_days * 86400000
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

-- Reading ------------------------------------------------------------------------------------------------------------------------

local MAX_ROWS = 200000

-- The positions in a period, by player, oldest first. filter: from, to (ms), player, map, server. callback(byPlayer) or (nil, err).
function Log.Positions(filter, callback)
    filter = filter or {}
    local parts, params = {}, { n = 0 }
    local function add(text, value)
        parts[#parts + 1] = text
        params.n = params.n + 1
        params[params.n] = value
    end
    if filter.from then add("time >= ?", tonumber(filter.from)) end
    if filter.to then add("time <= ?", tonumber(filter.to)) end
    if filter.player then add("player = ?", Log.Who(filter.player)) end
    if filter.map then add("map = ?", tostring(filter.map)) end
    if filter.server then add("server = ?", tostring(filter.server)) end
    local where = #parts > 0 and (" WHERE " .. table.concat(parts, " AND ")) or ""
    params.n = params.n + 1
    params[params.n] = MAX_ROWS
    DB.Query("SELECT * FROM " .. TABLE .. where .. " ORDER BY time, id LIMIT ?", params, function(rows, err)
        if err then return callback(nil, err) end
        local byPlayer = {}
        for _, row in ipairs(rows) do
            local list = byPlayer[row.player]
            if not list then list = {} byPlayer[row.player] = list end
            list[#list + 1] = { time = tonumber(row.time), pos = Vector(tonumber(row.x), tonumber(row.y), tonumber(row.z)),
                pitch = tonumber(row.pitch), yaw = tonumber(row.yaw), health = tonumber(row.health), weapon = row.weapon }
        end
        callback(byPlayer)
    end)
end

-- A moment to replay: the events and the positions around `time` (ms), from `before` ms earlier to `after` ms later. The positions
-- start 30 seconds earlier, so that a player who stood still is somewhere. near (optional) keeps the events of that place.
function Log.Scene(opts, callback)
    opts = opts or {}
    local time = tonumber(opts.time) or Log.Now()
    local from, to = time - (tonumber(opts.before) or 10000), time + (tonumber(opts.after) or 2000)
    Log.Find({ from = from, to = to, near = opts.near, map = opts.map, server = opts.server, order = "asc", limit = 10000 }, function(events, err)
        if err then return callback(nil, err) end
        Log.Positions({ from = from - 30000, to = to, map = opts.map, server = opts.server }, function(positions, perr)
            if perr then return callback(nil, perr) end
            callback({ from = from, to = to, events = events, positions = positions })
        end)
    end)
end
