-- Who has been here: every player who connects is remembered (name, first and last visit, time played, number of visits) in the
-- database, so that someone who is away can be found by name (/ban, /history...) and an administration can list them.
--
--   OGP.Players.Seen.Get(id)          -> { id, name, first, last, seconds, connects } or nil
--   OGP.Players.Seen.Find("bob")      -> the SteamID64 of the one player seen with that name, or nil and why (several, none)
--   OGP.Players.Seen.Names("bo", 8)   -> names that contain it, the latest first
--   OGP.Players.Seen.Search(text, limit, offset, callback)   the players whose name or id contains text, for a list

local Players, DB = OGP.Players, OGP.DB

local Seen = {}
Players.Seen = Seen

local TABLE = "ogp_player_seen"

DB.Migrate("ogp_core.players_seen", {
    function(T)
        return {
            "CREATE TABLE IF NOT EXISTS " .. TABLE .. " (player " .. T.key(32) .. " PRIMARY KEY, name " .. T.key(64) .. " NOT NULL, first_seen " ..
                T.int .. " NOT NULL, last_seen " .. T.int .. " NOT NULL, seconds " .. T.int .. " NOT NULL, connects " .. T.int .. " NOT NULL)",
            "CREATE INDEX ogp_player_seen_last ON " .. TABLE .. " (last_seen)",
        }
    end,
}, { [TABLE] = "keyed" })

local function rowOf(r)
    return { id = r.player, name = r.name, first = tonumber(r.first_seen), last = tonumber(r.last_seen), seconds = tonumber(r.seconds), connects = tonumber(r.connects) }
end

function Seen.Get(id)
    local rows = DB.QueryNow("SELECT * FROM " .. TABLE .. " WHERE player = ?", { id })
    return rows and rows[1] and rowOf(rows[1]) or nil
end

local function save(row)
    DB.Query("REPLACE INTO " .. TABLE .. " (player, name, first_seen, last_seen, seconds, connects) VALUES (?, ?, ?, ?, ?, ?)",
        { row.id, row.name, row.first, row.last, row.seconds, row.connects })
end

local session = {} -- id -> { row, since }

hook.Add("PlayerInitialSpawn", "OGP.Players.Seen", function(ply)
    if ply:IsBot() then return end
    local id = ply:SteamID64()
    local now = os.time()
    local row = Seen.Get(id) or { id = id, first = now, seconds = 0, connects = 0 }
    row.name, row.last, row.connects = string.sub(ply:Nick(), 1, 64), now, row.connects + 1
    session[id] = { row = row, since = now }
    save(row)
end)

hook.Add("PlayerDisconnected", "OGP.Players.Seen", function(ply)
    local id = ply:SteamID64()
    local s = session[id]
    if not s then return end
    session[id] = nil
    local now = os.time()
    s.row.last, s.row.seconds = now, s.row.seconds + (now - s.since)
    save(s.row)
end)

-- Everybody on the server now has their time counted up to now (the server is stopping).
hook.Add("ShutDown", "OGP.Players.Seen", function()
    local now = os.time()
    for _, s in pairs(session) do
        s.row.last, s.row.seconds = now, s.row.seconds + (now - s.since)
        s.since = now
        save(s.row)
    end
end)

local function like(text) return string.lower(text) end

function Seen.Names(text, limit)
    local rows = DB.QueryNow("SELECT name FROM " .. TABLE .. " WHERE INSTR(LOWER(name), ?) > 0 ORDER BY last_seen DESC LIMIT ?", { like(text), limit or 8 }) or {}
    local out, seen = {}, {}
    for _, r in ipairs(rows) do if not seen[r.name] then seen[r.name] = true out[#out + 1] = r.name end end
    return out
end

function Seen.Find(text)
    local rows = DB.QueryNow("SELECT player, name FROM " .. TABLE .. " WHERE LOWER(name) = ? ORDER BY last_seen DESC LIMIT 6", { like(text) }) or {}
    if #rows == 0 then
        rows = DB.QueryNow("SELECT player, name FROM " .. TABLE .. " WHERE INSTR(LOWER(name), ?) > 0 ORDER BY last_seen DESC LIMIT 6", { like(text) }) or {}
    end
    if #rows == 0 then return nil, "nobody seen here is called like '" .. text .. "' (give a SteamID)" end
    if #rows == 1 then return rows[1].player end
    local list = {}
    for _, r in ipairs(rows) do list[#list + 1] = r.name .. " (" .. r.player .. ")" end
    return nil, "'" .. text .. "' matches several players: " .. table.concat(list, ", ") .. " - give a SteamID"
end

-- For a list: the players seen whose name or SteamID contains the text, the latest first. callback(rows, total).
function Seen.Search(text, limit, offset, callback)
    text = like(text or "")
    local where = text ~= "" and " WHERE INSTR(LOWER(name), ?) > 0 OR INSTR(player, ?) > 0" or ""
    local params = text ~= "" and { text, text } or {}
    DB.Query("SELECT COUNT(*) AS n FROM " .. TABLE .. where, params, function(count)
        local total = count and count[1] and tonumber(count[1].n) or 0
        local p2 = { n = #params + 2 }
        for i, v in ipairs(params) do p2[i] = v end
        p2[#params + 1], p2[#params + 2] = math.min(limit or 50, 200), offset or 0
        DB.Query("SELECT * FROM " .. TABLE .. where .. " ORDER BY last_seen DESC LIMIT ? OFFSET ?", p2, function(rows)
            local out = {}
            for _, r in ipairs(rows or {}) do out[#out + 1] = rowOf(r) end
            callback(out, total)
        end)
    end)
end
