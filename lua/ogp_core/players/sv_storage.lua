-- Where the saved data of players is kept: the database (OGP.DB), table ogp_player_data, one row per player and key, the value in
-- JSON. A connected player's data is read once, when they connect, and kept in memory: GetData answers at once. A change is written
-- on the next tick, all the changes of that moment in one transaction; at shutdown, what is left is written before the server stops.
--
-- The JSON files of earlier versions (data/ogp/players/<id>.json) are moved into the database when the server starts, then kept in
-- data/ogp/players/imported/. A file put there while the server is off (to give someone a first rank) is read the same way: what it
-- says wins over the database.

OGP.Players = OGP.Players or {}
local Players = OGP.Players
local DB, Log = OGP.DB, OGP.Log

local Storage = {}
Players.Storage = Storage

local TABLE = "ogp_player_data"
local FOLDER = "ogp/players/"
local FILE_FORMAT = 1

DB.Migrate("ogp_core.players", {
    function(T)
        return "CREATE TABLE IF NOT EXISTS " .. TABLE .. " (player " .. T.key(64) .. " NOT NULL, name " .. T.key(128) ..
            " NOT NULL, value " .. T.text .. " NOT NULL, updated " .. T.int .. " NOT NULL, PRIMARY KEY (player, name))"
    end,
}, { [TABLE] = "keyed" })

local function encode(value) return util.TableToJSON({ value }) end

local function decode(text)
    local list = util.JSONToTable(text or "")
    if type(list) ~= "table" then return nil end
    return list[1]
end

local cache = {}   -- id -> data table of a connected (or connecting) player
local pending = {} -- id -> key -> { value } waiting to be written ({} for a removal)
local scheduled = false

-- Rows -> a data table.
local function dataOf(rows)
    local data = {}
    for _, row in ipairs(rows or {}) do data[row.name] = decode(row.value) end
    return data
end

-- What is waiting to be written goes over what the database says.
local function withPending(id, data)
    for key, box in pairs(pending[id] or {}) do data[key] = box[1] end
    return data
end

local SELECT = "SELECT name, value FROM " .. TABLE .. " WHERE player = ?"

-- The data of a player kept in memory, read now if it is not (with MySQL the server waits: Preload avoids it).
function Storage.Load(id)
    if cache[id] then return cache[id] end
    local rows = DB.QueryNow(SELECT, { id })
    cache[id] = withPending(id, dataOf(rows))
    return cache[id]
end

-- Starts reading a player's data before it is needed (when they connect).
function Storage.Preload(id)
    if cache[id] then return end
    DB.Query(SELECT, { id }, function(rows, err)
        if err or cache[id] then return end
        cache[id] = withPending(id, dataOf(rows))
    end)
end

-- One saved value of anyone, connected or not: callback(ok, value).
function Storage.Read(id, key, callback)
    if cache[id] then return callback(true, cache[id][key]) end
    if pending[id] and pending[id][key] then return callback(true, pending[id][key][1]) end
    DB.Query("SELECT value FROM " .. TABLE .. " WHERE player = ? AND name = ?", { id, key }, function(rows, err)
        if err then return callback(false, err) end
        callback(true, rows[1] and decode(rows[1].value))
    end)
end

local function statementsOf(writes)
    local now = os.time()
    local list = {}
    for id, keys in pairs(writes) do
        for key, box in pairs(keys) do
            if box[1] == nil then
                list[#list + 1] = { "DELETE FROM " .. TABLE .. " WHERE player = ? AND name = ?", { id, key } }
            else
                list[#list + 1] = { "REPLACE INTO " .. TABLE .. " (player, name, value, updated) VALUES (?, ?, ?, ?)", { id, key, encode(box[1]), now } }
            end
        end
    end
    return list
end

-- Writes what is waiting, in one transaction. wait = true: the server waits for the end. callback(ok, err) when written.
function Storage.Flush(wait, callback)
    scheduled = false
    local writes = pending
    pending = {}
    DB.Transaction(statementsOf(writes), function(ok, err)
        if not ok then
            Log.Error("The data of players could not be written: %s", tostring(err))
            for id, keys in pairs(writes) do -- kept for the next try, unless changed since
                pending[id] = pending[id] or {}
                for key, box in pairs(keys) do
                    if pending[id][key] == nil then pending[id][key] = box end
                end
            end
        end
        if callback then callback(ok, err) end
    end, wait)
end

-- Sets a value (nil removes it). It is written on the next tick, with every other change of the moment.
function Storage.Set(id, key, value)
    if cache[id] then cache[id][key] = value end
    pending[id] = pending[id] or {}
    pending[id][key] = { value }
    if not scheduled then
        scheduled = true
        timer.Simple(0, function() if scheduled then Storage.Flush() end end)
    end
end

-- The player is gone: what they changed is written at once, and their data leaves the memory.
function Storage.Forget(id)
    if pending[id] then Storage.Flush() end
    cache[id] = nil
end

function Storage.IsLoaded(id) return cache[id] ~= nil end

hook.Add("ShutDown", "OGP.Players.Storage", function() Storage.Flush(true) end)
hook.Add("OGP.DBBeforeSwitch", "OGP.Players.Storage", function() Storage.Flush(true) end)

-- The old files ------------------------------------------------------------------------------------------------------------------

-- Moves every file of data/ogp/players/ into the database (what a file says wins), then into imported/. Returns how many.
function Storage.ImportFiles()
    local names = file.Find(FOLDER .. "*.json", "DATA") or {}
    local count = 0
    for _, name in ipairs(names) do
        if not string.match(name, "_backup%.json$") then
            local path = FOLDER .. name
            local raw = file.Read(path, "DATA")
            local doc = OGP.Files.ReadJSON(path, FILE_FORMAT)
            local id = string.sub(name, 1, -6)
            if doc and type(doc.data) == "table" then
                local writes = { [id] = {} }
                for key, value in pairs(doc.data) do writes[id][key] = { value } end
                local ok
                DB.Transaction(statementsOf(writes), function(done) ok = done end, true)
                if ok then
                    if cache[id] then for key, value in pairs(doc.data) do cache[id][key] = value end end
                    OGP.Files.WriteText(FOLDER .. "imported/" .. name, raw or "")
                    file.Delete(path)
                    if file.Exists(FOLDER .. id .. "_backup.json", "DATA") then file.Delete(FOLDER .. id .. "_backup.json") end
                    count = count + 1
                end
            else
                Log.Error("%s could not be read: it stays where it is", path)
            end
        end
    end
    if count > 0 then Log.Info("The data of %d player(s) moved from data/%s into the database", count, FOLDER) end
    return count
end

Storage.ImportFiles()
