-- Moderation. Everything a moderator does to a player is a sanction, kept in the database (ogp_sanction) with who, when, why and
-- until when, so that a player's history is there whoever looks and from whichever server shares the database.
--
--   OGP.Mod.Kick(target, { reason = "...", actor = ply or nil })
--   OGP.Mod.Ban(target, { length = Duration (nil: forever), reason = "...", actor = ply })   OGP.Mod.Unban(target, { reason, actor })
--   OGP.Mod.Warn(target, { reason, actor })       a number of warnings kick, then ban (see warn_* in moderation.txt)
--   OGP.Mod.Mute / Unmute (chat), OGP.Mod.Gag / Ungag (voice)   with { length, reason, actor }
--   OGP.Mod.GetBan(id) / IsMuted(id) / IsGagged(id)            the active sanction of a player, or nil
--   OGP.Mod.History(id, function(rows) end)   OGP.Mod.Find({ kind, active, player, limit, offset }, function(rows, total) end)
--   OGP.Mod.CanAct(actor, id)                  may this actor sanction this player (immunity)?
--
-- A target is a SteamID64, a player, or the record of a player who is away. A kick, a ban or a warning is told to the staff and, with
-- announce, to everybody. A banned player is refused at the door (the hook CheckPassword) and the cache of active bans is renewed
-- every few seconds from the database, so that a ban made on another server that shares it counts here too.

local Mod = {}
OGP.Mod = Mod

local DB, Log, Permissions = OGP.DB, OGP.Log, OGP.Permissions
local Duration = OGP.Values.Duration

local Config = OGP.Config.File("moderation", { addon = "ogp_core", description = "Kicks, bans, warnings and mutes." })
Config.Add("announce", true, "Tell everybody in the chat when somebody is kicked or banned")
Config.Add("refresh_seconds", 30, "Seconds between two readings of the active sanctions in the database (bans of another server)",
    { min = 5, max = 600, integer = true })
Config.Add("warn_kick_at", 3, "Active warnings that get a player kicked (0: never)", { min = 0, max = 50, integer = true })
Config.Add("warn_ban_at", 5, "Active warnings that get a player banned (0: never)", { min = 0, max = 50, integer = true })
Config.Add("warn_ban_minutes", 1440, "How long that ban lasts, in minutes (0: forever)", { min = 0, max = 5256000, integer = true })
Config.Add("warn_expire_days", 30, "Days a warning counts (0: forever)", { min = 0, max = 3650, integer = true })
Config.Add("default_reason", "No reason given", "What is written when a moderator gives no reason", { maxLength = 120 })
Mod.Config = Config

for id, text in pairs({
    ["ogp_core.mod.kick"] = "Kick players (/kick)", ["ogp_core.mod.ban"] = "Ban players (/ban)", ["ogp_core.mod.unban"] = "Lift bans (/unban)",
    ["ogp_core.mod.warn"] = "Warn players (/warn)", ["ogp_core.mod.mute"] = "Mute and gag players (/mute, /gag)",
    ["ogp_core.mod.view"] = "See the sanctions and the history of players (/bans, /history)",
}) do Permissions.Register(id, { description = text }) end

for kind, text in pairs({ kick = "A player is kicked", ban = "A player is banned", unban = "A ban is lifted", warn = "A player is warned",
    mute = "A player is muted or unmuted", gag = "A player is gagged or ungagged" }) do
    Log.Category("mod." .. kind, { description = text })
end

local TABLE = "ogp_sanction"
DB.Migrate("ogp_core.moderation", {
    function(T)
        return {
            "CREATE TABLE IF NOT EXISTS " .. TABLE .. " (id " .. T.id .. ", kind " .. T.key(16) .. " NOT NULL, player " .. T.key(32) .. " NOT NULL, name " ..
                T.key(64) .. ", actor " .. T.key(32) .. ", actor_name " .. T.key(64) .. ", reason " .. T.text .. ", created " .. T.int ..
                " NOT NULL, expires " .. T.int .. ", active " .. T.int .. " NOT NULL, ended_by " .. T.key(32) .. ", ended_at " .. T.int ..
                ", end_reason " .. T.text .. ", server " .. T.key(32) .. ")",
            "CREATE INDEX ogp_sanction_player ON " .. TABLE .. " (player, kind, active)",
            "CREATE INDEX ogp_sanction_active ON " .. TABLE .. " (active, kind)",
            "CREATE INDEX ogp_sanction_created ON " .. TABLE .. " (created)",
        }
    end,
}, { [TABLE] = "append" })

-- Who -----------------------------------------------------------------------------------------------------------------------

local function idOf(target)
    if type(target) == "string" then return target end
    if type(target) == "table" and target.id then return target.id end
    if IsValid(target) and target.SteamID64 then return target:SteamID64() end
    error("OGP.Mod: a target is a SteamID64, a player or a record", 3)
end

local function entityOf(id)
    local ent = player.GetBySteamID64(id)
    return IsValid(ent) and ent or nil
end

local function nameOf(id)
    local ent = entityOf(id)
    if ent then return ent:Nick() end
    local seen = OGP.Players.Seen and OGP.Players.Seen.Get(id)
    return seen and seen.name or id
end

local function actorOf(actor)
    if IsValid(actor) then return actor:SteamID64(), actor:Nick() end
    return "console", "the console"
end

-- The immunity of a player whether or not they are here.
local function immunityOf(id)
    local ent = entityOf(id)
    if ent then return Permissions.GetImmunity(ent) end
    local rows = DB.QueryNow("SELECT value FROM ogp_player_data WHERE player = ? AND name = 'ogp_core.rank'", { id })
    local rank = rows and rows[1] and util.JSONToTable(rows[1].value)
    rank = type(rank) == "table" and rank[1] or nil
    local def = rank and OGP.Ranks.Get(rank)
    return def and def.immunity or 0
end

-- May the actor (a player, or nil for the console) sanction this player? Not oneself, not above one's immunity.
function Mod.CanAct(actor, target)
    local id = idOf(target)
    if not IsValid(actor) then return true end
    if Permissions.IsAbsolute(actor) then return id ~= actor:SteamID64() end
    if id == actor:SteamID64() then return false, "not on yourself" end
    local ent = entityOf(id)
    if ent and Permissions.IsAbsolute(ent) then return false, "the owner of the game cannot be sanctioned" end
    if immunityOf(id) > Permissions.GetImmunity(actor) then return false, "their immunity is above yours" end
    return true
end

-- The active sanctions in memory -------------------------------------------------------------------------------------------------

local active = { ban = {}, mute = {}, gag = {} } -- kind -> id -> { id, reason, expires, actor, actor_name, created }

local function entryOf(r)
    return { id = tonumber(r.id), player = r.player, reason = r.reason ~= "NULL" and r.reason or nil, expires = tonumber(r.expires),
        actor = r.actor, actor_name = r.actor_name, created = tonumber(r.created), name = r.name }
end

local function loadActive(rows)
    local fresh = { ban = {}, mute = {}, gag = {} }
    for _, r in ipairs(rows or {}) do
        if fresh[r.kind] then fresh[r.kind][r.player] = entryOf(r) end
    end
    active = fresh
end

local ACTIVE_SQL = "SELECT * FROM " .. TABLE .. " WHERE active = 1 AND kind IN ('ban', 'mute', 'gag') AND (expires IS NULL OR expires > ?)"

function Mod.Refresh(callback)
    DB.Query(ACTIVE_SQL, { os.time() }, function(rows, err)
        if rows then loadActive(rows) end
        if callback then callback(rows ~= nil, err) end
    end)
end

loadActive(DB.QueryNow(ACTIVE_SQL, { os.time() }))

if timer.Create then
    timer.Create("OGP.Mod.Refresh", Config.refresh_seconds, 0, function() Mod.Refresh() end)
    Config.OnChange("refresh_seconds", function(v) timer.Adjust("OGP.Mod.Refresh", v, 0) end)
end

local function live(kind, id)
    local e = active[kind][id]
    if not e then return nil end
    if e.expires and e.expires <= os.time() then
        active[kind][id] = nil
        DB.Query("UPDATE " .. TABLE .. " SET active = 0, ended_at = ?, ended_by = 'expired' WHERE player = ? AND kind = ? AND active = 1 AND expires <= ?",
            { os.time(), id, kind, os.time() })
        return nil
    end
    return e
end

function Mod.GetBan(id) return live("ban", idOf(id)) end
function Mod.IsMuted(id) return live("mute", idOf(id)) end
function Mod.IsGagged(id) return live("gag", idOf(id)) end

-- Writing -------------------------------------------------------------------------------------------------------------------------

local function reasonOf(opts) return (opts and opts.reason and opts.reason ~= "") and string.sub(opts.reason, 1, 240) or Config.default_reason end

local function expiresOf(length)
    if length == nil or length:IsPermanent() then return nil end
    return os.time() + math.floor(length:Seconds())
end

-- Adds a sanction row. Returns the entry.
local function record(kind, id, opts, isActive, expires)
    local actorId, actorName = actorOf(opts and opts.actor)
    local entry = { player = id, name = nameOf(id), reason = reasonOf(opts), expires = expires, actor = actorId, actor_name = actorName, created = os.time() }
    DB.Query("INSERT INTO " .. TABLE .. " (kind, player, name, actor, actor_name, reason, created, expires, active, server) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
        { kind, id, entry.name, actorId, actorName, entry.reason, entry.created, expires, isActive and 1 or 0, Log.Config.server_id })
    return entry
end

local function endActive(kind, id, opts)
    local actorId = actorOf(opts and opts.actor)
    DB.Query("UPDATE " .. TABLE .. " SET active = 0, ended_by = ?, ended_at = ?, end_reason = ? WHERE player = ? AND kind = ? AND active = 1",
        { actorId, os.time(), reasonOf(opts), id, kind })
    local was = active[kind][id]
    active[kind][id] = nil
    return was
end

local function tell(actor, text, everybody)
    OGP.Commands.Staff(text, IsValid(actor) and actor or nil)
    if everybody and Config.announce then
        for _, ply in ipairs(player.GetAll()) do
            if IsValid(ply) and not Permissions.Has(ply, "ogp_core.staff") then ply:ChatPrint(text) end
        end
    end
end

local function lengthText(length) return (length == nil or length:IsPermanent()) and "permanently" or ("for " .. tostring(length)) end

function Mod.BanMessage(e)
    local lines = { "You are banned from this server.", "Reason: " .. tostring(e.reason or "-"), "By: " .. tostring(e.actor_name or "-") }
    if e.expires then
        lines[#lines + 1] = "Until: " .. os.date("%Y-%m-%d %H:%M", e.expires) .. " (" .. tostring(Duration.New(math.max(0, e.expires - os.time()))) .. " left)"
    else
        lines[#lines + 1] = "This ban does not end."
    end
    return table.concat(lines, "\n")
end

function Mod.Kick(target, opts)
    local id = idOf(target)
    local ent = entityOf(id)
    if not ent then return false, "that player is not here" end
    opts = opts or {}
    local entry = record("kick", id, opts, false, nil)
    Log.Write("mod.kick", { actor = opts.actor, target = id, data = { reason = entry.reason } })
    local name = ent:Nick()
    ent:Kick("Kicked: " .. entry.reason)
    tell(opts.actor, string.format("%s kicked %s: %s", entry.actor_name, name, entry.reason), true)
    hook.Run("OGP.Kicked", id, entry)
    return true, entry
end

function Mod.Ban(target, opts)
    local id = idOf(target)
    opts = opts or {}
    if active.ban[id] then endActive("ban", id, { actor = opts.actor, reason = "replaced by a new ban" }) end
    local entry = record("ban", id, opts, true, expiresOf(opts.length))
    active.ban[id] = entry
    Log.Write("mod.ban", { actor = opts.actor, target = id, data = { reason = entry.reason, expires = entry.expires } })
    local ent = entityOf(id)
    if ent then ent:Kick(Mod.BanMessage(entry)) end
    tell(opts.actor, string.format("%s banned %s %s: %s", entry.actor_name, entry.name, lengthText(opts.length), entry.reason), true)
    hook.Run("OGP.Banned", id, entry)
    return true, entry
end

function Mod.Unban(target, opts)
    local id = idOf(target)
    opts = opts or {}
    local was = live("ban", id)
    if not was then return false, "that player is not banned" end
    endActive("ban", id, opts)
    local _, actorName = actorOf(opts.actor)
    Log.Write("mod.unban", { actor = opts.actor, target = id, data = { reason = reasonOf(opts) } })
    tell(opts.actor, string.format("%s lifted the ban of %s.", actorName, was.name or nameOf(id)), false)
    hook.Run("OGP.Unbanned", id)
    return true
end

local function toggle(kind, on, target, opts)
    local id = idOf(target)
    opts = opts or {}
    local label = kind == "mute" and "muted" or "gagged"
    if on then
        if active[kind][id] then endActive(kind, id, { actor = opts.actor, reason = "replaced" }) end
        local entry = record(kind, id, opts, true, expiresOf(opts.length))
        active[kind][id] = entry
        Log.Write("mod." .. kind, { actor = opts.actor, target = id, data = { on = true, reason = entry.reason, expires = entry.expires } })
        tell(opts.actor, string.format("%s %s %s %s: %s", entry.actor_name, label, entry.name, lengthText(opts.length), entry.reason), false)
        local ent = entityOf(id)
        if ent then ent:ChatPrint("You were " .. label .. " " .. lengthText(opts.length) .. ": " .. entry.reason) end
        return true, entry
    end
    if not live(kind, id) then return false, "that player is not " .. label end
    endActive(kind, id, opts)
    Log.Write("mod." .. kind, { actor = opts.actor, target = id, data = { on = false } })
    local _, actorName = actorOf(opts.actor)
    tell(opts.actor, string.format("%s lifted the %s of %s.", actorName, kind, nameOf(id)), false)
    local ent = entityOf(id)
    if ent then ent:ChatPrint("You can " .. (kind == "mute" and "speak" or "use your voice") .. " again.") end
    return true
end
function Mod.Mute(target, opts) return toggle("mute", true, target, opts) end
function Mod.Unmute(target, opts) return toggle("mute", false, target, opts) end
function Mod.Gag(target, opts) return toggle("gag", true, target, opts) end
function Mod.Ungag(target, opts) return toggle("gag", false, target, opts) end

-- Warnings: counted while they are active, and a number of them kick, then ban.
function Mod.CountWarnings(target)
    local rows = DB.QueryNow("SELECT COUNT(*) AS n FROM " .. TABLE .. " WHERE player = ? AND kind = 'warn' AND active = 1 AND (expires IS NULL OR expires > ?)",
        { idOf(target), os.time() })
    return rows and rows[1] and tonumber(rows[1].n) or 0
end

function Mod.Warn(target, opts)
    local id = idOf(target)
    opts = opts or {}
    local days = Config.warn_expire_days
    local entry = record("warn", id, opts, true, days > 0 and os.time() + days * 86400 or nil)
    local count = Mod.CountWarnings(id)
    Log.Write("mod.warn", { actor = opts.actor, target = id, data = { reason = entry.reason, count = count } })
    tell(opts.actor, string.format("%s warned %s (%d): %s", entry.actor_name, entry.name, count, entry.reason), false)
    local ent = entityOf(id)
    if ent then ent:ChatPrint(string.format("Warning %d: %s", count, entry.reason)) end
    hook.Run("OGP.Warned", id, entry, count)
    local banAt, kickAt = Config.warn_ban_at, Config.warn_kick_at
    if banAt > 0 and count >= banAt then
        local minutes = Config.warn_ban_minutes
        Mod.Ban(id, { reason = count .. " warnings", length = minutes > 0 and Duration.New(minutes * 60) or nil })
    elseif kickAt > 0 and count >= kickAt and ent then
        Mod.Kick(ent, { reason = count .. " warnings" })
    end
    return true, entry, count
end

-- Reading ---------------------------------------------------------------------------------------------------------------------------

local function rowOf(r)
    local e = entryOf(r)
    e.kind, e.active, e.ended_by, e.ended_at = r.kind, tonumber(r.active) == 1, r.ended_by ~= "NULL" and r.ended_by or nil, tonumber(r.ended_at)
    e.end_reason, e.server = r.end_reason ~= "NULL" and r.end_reason or nil, r.server ~= "NULL" and r.server or nil
    return e
end

-- A player's sanctions, the latest first.
function Mod.History(target, callback, limit)
    DB.Query("SELECT * FROM " .. TABLE .. " WHERE player = ? ORDER BY created DESC, id DESC LIMIT ?", { idOf(target), math.min(limit or 100, 500) }, function(rows, err)
        if not rows then return callback(nil, err) end
        local out = {}
        for _, r in ipairs(rows) do out[#out + 1] = rowOf(r) end
        callback(out)
    end)
end

-- filter: kind, active (true: only those that still count), player, limit, offset. callback(rows, total).
function Mod.Find(filter, callback)
    filter = filter or {}
    local parts, params = {}, { n = 0 }
    local function add(text, value) parts[#parts + 1] = text params.n = params.n + 1 params[params.n] = value end
    if filter.kind then add("kind = ?", filter.kind) end
    if filter.player then add("player = ?", idOf(filter.player)) end
    if filter.active then add("active = 1", nil) params.n = params.n - 1 add("(expires IS NULL OR expires > ?)", os.time()) end
    local where = #parts > 0 and (" WHERE " .. table.concat(parts, " AND ")) or ""
    local count = { n = params.n }
    for i = 1, params.n do count[i] = params[i] end
    DB.Query("SELECT COUNT(*) AS n FROM " .. TABLE .. where, count, function(c)
        local total = c and c[1] and tonumber(c[1].n) or 0
        params.n = params.n + 2
        params[params.n - 1], params[params.n] = math.min(filter.limit or 50, 500), filter.offset or 0
        DB.Query("SELECT * FROM " .. TABLE .. where .. " ORDER BY created DESC, id DESC LIMIT ? OFFSET ?", params, function(rows, err)
            if not rows then return callback(nil, err) end
            local out = {}
            for _, r in ipairs(rows) do out[#out + 1] = rowOf(r) end
            callback(out, total)
        end)
    end)
end

-- The active bans in memory, the latest first (for a short list).
function Mod.ActiveBans()
    local out = {}
    for id in pairs(active.ban) do
        local e = live("ban", id)
        if e then out[#out + 1] = e end
    end
    table.sort(out, function(a, b) return (a.created or 0) > (b.created or 0) end)
    return out
end

-- At the door and in the chat -----------------------------------------------------------------------------------------------------

hook.Add("CheckPassword", "OGP.Mod", function(steamid64)
    local ban = Mod.GetBan(steamid64)
    if ban then return false, Mod.BanMessage(ban) end
end)

-- Bans made on another server of the same database count as soon as the player is here.
hook.Add("PlayerInitialSpawn", "OGP.Mod", function(ply)
    if ply:IsBot() then return end
    local ban = Mod.GetBan(ply:SteamID64())
    if ban then ply:Kick(Mod.BanMessage(ban)) end
end)

-- A muted player cannot talk in the chat, but can still run the commands (to open a ticket, for one).
hook.Add("PlayerSay", "OGP.Mod.Mute", function(ply, text)
    if not Mod.IsMuted(ply:SteamID64()) then return end
    local prefix = OGP.Config.File("ogp_core").chat_prefix or "/"
    if string.sub(text, 1, #prefix) == prefix then return end
    ply:ChatPrint("You are muted.")
    return ""
end)

hook.Add("PlayerCanHearPlayersVoice", "OGP.Mod.Gag", function(listener, talker)
    if IsValid(talker) and talker.SteamID64 and Mod.IsGagged(talker:SteamID64()) then return false, false end
end)
