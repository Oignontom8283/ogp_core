-- Tickets. A player writes to the staff, the staff reads, claims, answers and closes, and the conversation stays in the database
-- (ogp_ticket and ogp_ticket_message) whoever looks and from whichever server shares it.
--
--   OGP.Tickets.Open(ply, text)                   -> id, or nil and why
--   OGP.Tickets.Reply(id, actor, text)            actor: the player of the ticket, a member of the staff, or nil (the console)
--   OGP.Tickets.Claim(id, actor)  OGP.Tickets.Release(id, actor)  OGP.Tickets.Close(id, actor, reason)  OGP.Tickets.Reopen(id, actor)
--   OGP.Tickets.Get(id)                           -> the ticket, or nil
--   OGP.Tickets.Messages(id, function(list) end)
--   OGP.Tickets.Find({ status = "open", player = id, claimed_by = id, limit, offset }, function(rows, total) end)
--   OGP.Tickets.CanSee(actor, ticket)             the player of the ticket and the staff (ogp_core.tickets)
--
-- A ticket is "open" (nobody took it), "claimed" (a member of the staff is on it) or "closed". The staff is told as it happens,
-- the player too when they are here, and what they missed is told when they come back (unread).

local Tickets = {}
OGP.Tickets = Tickets

local DB, Log, Permissions = OGP.DB, OGP.Log, OGP.Permissions

local Config = OGP.Config.File("tickets", { addon = "ogp_core", description = "Help requests of the players." })
Config.Add("max_open", 3, "Tickets a player may have open at once", { min = 1, max = 50, integer = true })
Config.Add("max_length", 400, "Characters of a message", { min = 20, max = 2000, integer = true })
Config.Add("reply_seconds", 3, "Seconds a player waits between two messages in the same ticket", { min = 0, max = 600, integer = true })
Config.Add("keep_closed_days", 90, "Days a closed ticket is kept (0: forever)", { min = 0, max = 3650, integer = true })
Tickets.Config = Config

Permissions.Register("ogp_core.tickets", { description = "Read, claim, answer and close the tickets of everybody (/tickets)" })

for kind, text in pairs({ open = "A ticket is opened", reply = "A message is added to a ticket", claim = "A ticket is claimed or let go",
    close = "A ticket is closed or opened again" }) do
    Log.Category("ticket." .. kind, { description = text })
end

local TICKET, MESSAGE = "ogp_ticket", "ogp_ticket_message"
DB.Migrate("ogp_core.tickets", {
    function(T)
        return {
            "CREATE TABLE IF NOT EXISTS " .. TICKET .. " (id " .. T.id .. ", player " .. T.key(32) .. " NOT NULL, name " .. T.key(64) ..
                ", subject " .. T.key(120) .. ", status " .. T.key(16) .. " NOT NULL, claimed_by " .. T.key(32) .. ", claimed_name " .. T.key(64) ..
                ", created " .. T.int .. " NOT NULL, updated " .. T.int .. " NOT NULL, closed_at " .. T.int .. ", closed_by " .. T.key(32) ..
                ", close_reason " .. T.text .. ", unread " .. T.int .. " NOT NULL, messages " .. T.int .. " NOT NULL, server " .. T.key(32) .. ")",
            "CREATE INDEX ogp_ticket_player ON " .. TICKET .. " (player, status)",
            "CREATE INDEX ogp_ticket_status ON " .. TICKET .. " (status, updated)",
            "CREATE TABLE IF NOT EXISTS " .. MESSAGE .. " (id " .. T.id .. ", ticket " .. T.int .. " NOT NULL, author " .. T.key(32) ..
                ", author_name " .. T.key(64) .. ", staff " .. T.int .. " NOT NULL, text " .. T.text .. ", created " .. T.int .. " NOT NULL)",
            "CREATE INDEX ogp_ticket_message_ticket ON " .. MESSAGE .. " (ticket, created)",
        }
    end,
}, { [TICKET] = "keyed", [MESSAGE] = "keyed" })

-- Reading -----------------------------------------------------------------------------------------------------------------------

local function nilIfNull(v) if v == nil or v == "NULL" then return nil end return v end

local function ticketOf(r)
    return { id = tonumber(r.id), player = r.player, name = nilIfNull(r.name), subject = nilIfNull(r.subject), status = r.status,
        claimed_by = nilIfNull(r.claimed_by), claimed_name = nilIfNull(r.claimed_name), created = tonumber(r.created), updated = tonumber(r.updated),
        closed_at = tonumber(r.closed_at), closed_by = nilIfNull(r.closed_by), close_reason = nilIfNull(r.close_reason),
        unread = tonumber(r.unread) == 1, messages = tonumber(r.messages) or 0 }
end

function Tickets.Get(id)
    local rows = DB.QueryNow("SELECT * FROM " .. TICKET .. " WHERE id = ?", { tonumber(id) or -1 })
    return rows and rows[1] and ticketOf(rows[1]) or nil
end

function Tickets.Messages(id, callback)
    DB.Query("SELECT * FROM " .. MESSAGE .. " WHERE ticket = ? ORDER BY created, id", { tonumber(id) or -1 }, function(rows, err)
        if not rows then return callback(nil, err) end
        local out = {}
        for _, r in ipairs(rows) do
            out[#out + 1] = { id = tonumber(r.id), author = nilIfNull(r.author), author_name = nilIfNull(r.author_name), staff = tonumber(r.staff) == 1,
                text = r.text, created = tonumber(r.created) }
        end
        callback(out)
    end)
end

local function idOf(actor)
    if type(actor) == "string" then return actor end
    if IsValid(actor) and actor.SteamID64 then return actor:SteamID64() end
    return nil
end

function Tickets.IsStaff(actor) return IsValid(actor) and Permissions.Has(actor, "ogp_core.tickets") end

function Tickets.CanSee(actor, ticket)
    if not IsValid(actor) then return true end -- the console
    return ticket.player == idOf(actor) or Tickets.IsStaff(actor)
end

-- filter: status ("open", "claimed", "closed", "active" = open and claimed), player, claimed_by, limit, offset. callback(rows, total).
function Tickets.Find(filter, callback)
    filter = filter or {}
    local parts, params = {}, { n = 0 }
    local function add(text, value) parts[#parts + 1] = text params.n = params.n + 1 params[params.n] = value end
    if filter.status == "active" then parts[#parts + 1] = "status <> 'closed'"
    elseif filter.status then add("status = ?", filter.status) end
    if filter.player then add("player = ?", idOf(filter.player)) end
    if filter.claimed_by then add("claimed_by = ?", idOf(filter.claimed_by)) end
    local where = #parts > 0 and (" WHERE " .. table.concat(parts, " AND ")) or ""
    local countParams = { n = params.n }
    for i = 1, params.n do countParams[i] = params[i] end
    local limit, offset = math.min(tonumber(filter.limit) or 50, 200), math.max(tonumber(filter.offset) or 0, 0)
    params.n = params.n + 2 params[params.n - 1] = limit params[params.n] = offset
    DB.Query("SELECT * FROM " .. TICKET .. where .. " ORDER BY updated DESC, id DESC LIMIT ? OFFSET ?", params, function(rows, err)
        if not rows then return callback(nil, err) end
        local out = {}
        for _, r in ipairs(rows) do out[#out + 1] = ticketOf(r) end
        DB.Query("SELECT COUNT(*) AS n FROM " .. TICKET .. where, countParams, function(c) callback(out, c and c[1] and tonumber(c[1].n) or #out) end)
    end)
end

function Tickets.CountOpen(player)
    local rows = DB.QueryNow("SELECT COUNT(*) AS n FROM " .. TICKET .. " WHERE player = ? AND status <> 'closed'", { idOf(player) })
    return rows and rows[1] and tonumber(rows[1].n) or 0
end

function Tickets.CountActive()
    local rows = DB.QueryNow("SELECT status, COUNT(*) AS n FROM " .. TICKET .. " WHERE status <> 'closed' GROUP BY status")
    local out = { open = 0, claimed = 0 }
    for _, r in ipairs(rows or {}) do out[r.status] = tonumber(r.n) end
    return out
end

-- Telling ---------------------------------------------------------------------------------------------------------------------

local function nameOf(actor)
    if IsValid(actor) then return actor:Nick() end
    return "the console"
end

-- Told to those who handle tickets and to the staff who watch everything.
local function staffTell(text, except)
    for _, ply in ipairs(player.GetAll()) do
        if IsValid(ply) and ply ~= except and (Permissions.Has(ply, "ogp_core.tickets") or Permissions.Has(ply, "ogp_core.staff")) then
            ply:ChatPrint("[OGP] " .. text)
        end
    end
    MsgC(Color(255, 200, 80), "[OGP] ", Color(255, 255, 255), text, "\n")
end

local function playerTell(ticket, text)
    local ent = player.GetBySteamID64(ticket.player)
    if IsValid(ent) then ent:ChatPrint(text) return true end
    return false
end

local function short(text, n) text = string.gsub(text, "%s+", " ") if #text > n then return string.sub(text, 1, n - 3) .. "..." end return text end

local function clean(text)
    text = string.Trim(tostring(text or ""))
    text = string.gsub(text, "[%c]", " ")
    return string.sub(text, 1, Config.max_length)
end

local NULL = {} -- in the fields of touch: write NULL (a nil would simply not be there)

local function touch(id, fields)
    local sets = { "updated = ?" }
    local values = { os.time() }
    for column, value in pairs(fields) do
        sets[#sets + 1] = column .. " = ?"
        values[#sets] = value ~= NULL and value or nil
    end
    values[#sets + 1] = id
    values.n = #sets + 1
    DB.Query("UPDATE " .. TICKET .. " SET " .. table.concat(sets, ", ") .. " WHERE id = ?", values)
end

local function addMessage(ticket, actor, text, staff)
    DB.Query("INSERT INTO " .. MESSAGE .. " (ticket, author, author_name, staff, text, created) VALUES (?, ?, ?, ?, ?, ?)",
        { ticket.id, idOf(actor) or "console", nameOf(actor), staff and 1 or 0, text, os.time() })
end

-- Writing -----------------------------------------------------------------------------------------------------------------------

function Tickets.Open(ply, text)
    text = clean(text)
    if text == "" then return nil, "write what you need" end
    local id = idOf(ply)
    if not id then return nil, "only a player opens a ticket" end
    if Tickets.CountOpen(id) >= Config.max_open then return nil, string.format("you already have %d tickets open: close one first", Config.max_open) end
    local number
    for attempt = 1, 3 do
        local rows = DB.QueryNow("SELECT COALESCE(MAX(id), 0) + 1 AS n FROM " .. TICKET)
        number = rows and rows[1] and tonumber(rows[1].n)
        if not number then return nil, "the database does not answer" end
        local now = os.time()
        local _, err = DB.QueryNow("INSERT INTO " .. TICKET .. " (id, player, name, subject, status, created, updated, unread, messages, server) VALUES (?, ?, ?, ?, 'open', ?, ?, 0, 1, ?)",
            { number, id, ply:Nick(), short(text, 100), now, now, Log.Config.server_id })
        if not err then break end
        number = nil -- another server took that number: look again
    end
    if not number then return nil, "could not save the ticket" end
    addMessage({ id = number }, ply, text, false)
    Log.Write("ticket.open", { actor = ply, data = { ticket = number, text = short(text, 200) } })
    staffTell(string.format("Ticket #%d from %s: %s", number, ply:Nick(), short(text, 120)))
    hook.Run("OGP.TicketOpened", number, ply, text)
    return number
end

function Tickets.Reply(id, actor, text)
    text = clean(text)
    if text == "" then return false, "write something" end
    local ticket = Tickets.Get(id)
    if not ticket then return false, "no such ticket" end
    if not Tickets.CanSee(actor, ticket) then return false, "that is not your ticket" end
    if ticket.status == "closed" then return false, "that ticket is closed" end
    local mine = idOf(actor) == ticket.player
    local staff = not mine
    if mine and Config.reply_seconds > 0 then
        local last = DB.QueryNow("SELECT MAX(created) AS t FROM " .. MESSAGE .. " WHERE ticket = ? AND staff = 0", { ticket.id })
        local t = last and last[1] and tonumber(last[1].t)
        if t and os.time() - t < Config.reply_seconds then return false, "not so fast" end
    end
    addMessage(ticket, actor, text, staff)
    local fields = { messages = ticket.messages + 1 }
    if staff then
        fields.unread = 1
        if ticket.status == "open" and IsValid(actor) then fields.status, fields.claimed_by, fields.claimed_name = "claimed", idOf(actor), nameOf(actor) end
    else
        fields.unread = 0
    end
    touch(ticket.id, fields)
    Log.Write("ticket.reply", { actor = actor, target = ticket.player, data = { ticket = ticket.id, staff = staff } })
    if staff then
        local seen = playerTell(ticket, string.format("[Ticket #%d] %s: %s", ticket.id, nameOf(actor), text))
        if seen then touch(ticket.id, { unread = 0 }) end
        staffTell(string.format("Ticket #%d answered by %s: %s", ticket.id, nameOf(actor), short(text, 100)), actor)
    else
        staffTell(string.format("Ticket #%d, %s: %s", ticket.id, ticket.name or ticket.player, short(text, 100)), actor)
    end
    hook.Run("OGP.TicketReplied", ticket.id, actor, text, staff)
    return true
end

function Tickets.Claim(id, actor)
    local ticket = Tickets.Get(id)
    if not ticket then return false, "no such ticket" end
    if ticket.status == "closed" then return false, "that ticket is closed" end
    if ticket.claimed_by and ticket.claimed_by == idOf(actor) then return false, "you already took it" end
    touch(ticket.id, { status = "claimed", claimed_by = idOf(actor) or "console", claimed_name = nameOf(actor) })
    Log.Write("ticket.claim", { actor = actor, target = ticket.player, data = { ticket = ticket.id, on = true } })
    playerTell(ticket, string.format("[Ticket #%d] %s takes care of your ticket.", ticket.id, nameOf(actor)))
    staffTell(string.format("%s took ticket #%d.", nameOf(actor), ticket.id), actor)
    return true
end

function Tickets.Release(id, actor)
    local ticket = Tickets.Get(id)
    if not ticket then return false, "no such ticket" end
    if ticket.status ~= "claimed" then return false, "nobody took that ticket" end
    touch(ticket.id, { status = "open", claimed_by = NULL, claimed_name = NULL })
    Log.Write("ticket.claim", { actor = actor, target = ticket.player, data = { ticket = ticket.id, on = false } })
    staffTell(string.format("%s let go of ticket #%d.", nameOf(actor), ticket.id), actor)
    return true
end

function Tickets.Close(id, actor, reason)
    local ticket = Tickets.Get(id)
    if not ticket then return false, "no such ticket" end
    if not Tickets.CanSee(actor, ticket) then return false, "that is not your ticket" end
    if ticket.status == "closed" then return false, "already closed" end
    reason = reason and clean(reason) or ""
    touch(ticket.id, { status = "closed", closed_at = os.time(), closed_by = idOf(actor) or "console", close_reason = reason ~= "" and reason or NULL, unread = 0 })
    Log.Write("ticket.close", { actor = actor, target = ticket.player, data = { ticket = ticket.id, on = true, reason = reason } })
    if idOf(actor) ~= ticket.player then
        playerTell(ticket, string.format("[Ticket #%d] closed by %s%s", ticket.id, nameOf(actor), reason ~= "" and (": " .. reason) or "."))
    end
    staffTell(string.format("Ticket #%d closed by %s%s", ticket.id, nameOf(actor), reason ~= "" and (": " .. reason) or "."), actor)
    hook.Run("OGP.TicketClosed", ticket.id, actor, reason)
    return true
end

function Tickets.Reopen(id, actor)
    local ticket = Tickets.Get(id)
    if not ticket then return false, "no such ticket" end
    if ticket.status ~= "closed" then return false, "that ticket is not closed" end
    if not Tickets.CanSee(actor, ticket) then return false, "that is not your ticket" end
    if idOf(actor) == ticket.player and not Tickets.IsStaff(actor) and Tickets.CountOpen(ticket.player) >= Config.max_open then
        return false, "you have too many tickets open"
    end
    touch(ticket.id, { status = ticket.claimed_by and "claimed" or "open", closed_at = NULL, closed_by = NULL, close_reason = NULL })
    Log.Write("ticket.close", { actor = actor, target = ticket.player, data = { ticket = ticket.id, on = false } })
    staffTell(string.format("Ticket #%d opened again by %s.", ticket.id, nameOf(actor)), actor)
    return true
end

-- A ticket the player has not read since the staff answered: told at once, or when they come back.
function Tickets.MarkRead(id) touch(tonumber(id), { unread = 0 }) end

function Tickets.Unread(player, callback)
    DB.Query("SELECT id FROM " .. TICKET .. " WHERE player = ? AND unread = 1 AND status <> 'closed'", { idOf(player) }, function(rows)
        local out = {}
        for _, r in ipairs(rows or {}) do out[#out + 1] = tonumber(r.id) end
        callback(out)
    end)
end

hook.Add("PlayerInitialSpawn", "OGP.Tickets.Unread", function(ply)
    if ply:IsBot() then return end
    timer.Simple(8, function()
        if not IsValid(ply) then return end
        Tickets.Unread(ply, function(list)
            if IsValid(ply) and #list > 0 then ply:ChatPrint(string.format("The staff answered your ticket(s) %s: /ticketshow <number>.", "#" .. table.concat(list, ", #"))) end
        end)
        if Tickets.IsStaff(ply) then
            local count = Tickets.CountActive()
            if count.open > 0 then ply:ChatPrint(string.format("%d ticket(s) wait for the staff: /tickets.", count.open)) end
        end
    end)
end)

-- Old closed tickets are removed (with their messages) at the start and once a day.
function Tickets.Purge()
    local days = Config.keep_closed_days
    if days <= 0 then return end
    local before = os.time() - days * 86400
    DB.Query("DELETE FROM " .. MESSAGE .. " WHERE ticket IN (SELECT id FROM " .. TICKET .. " WHERE status = 'closed' AND closed_at < ?)", { before })
    DB.Query("DELETE FROM " .. TICKET .. " WHERE status = 'closed' AND closed_at < ?", { before })
end
if timer.Create then timer.Create("OGP.Tickets.Purge", 86400, 0, Tickets.Purge) end
hook.Add("InitPostEntity", "OGP.Tickets.Purge", Tickets.Purge)
