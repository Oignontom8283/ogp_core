-- Anti-spam. Three floods are watched, each with a budget per player and a window of time:
--   the network   messages a client sends to the server (net), whatever they are
--   the commands  what a player types as a command (chat, console)
--   the chat      messages, and the same message again and again
-- Over the budget, what comes in is dropped and the player gets a strike. Enough strikes in a short time and the player is kicked, or
-- banned for a while (action = ban in spam.txt). Those with the permission ogp_core.spam.exempt (the owner has every permission) and
-- the bots are never touched. The staff is told of each strike.
--
--   OGP.Spam.Strike(ply, kind, detail)    a strike by hand (another addon that detects abuse)   OGP.Spam.Strikes(ply) -> number
--   OGP.Spam.Allow(ply, "command")        counts one command: false when it must be dropped
--   OGP.Spam.Forgive(ply)                 clears the strikes
--
-- The count of the network is as cheap as can be (a counter in a window, no allocation) since it runs for every message.

local Spam = {}
OGP.Spam = Spam

local Permissions, Log = OGP.Permissions, OGP.Log

local Config = OGP.Config.File("spam", { addon = "ogp_core", description = "Anti-spam: network, commands and chat." })
Config.Add("enabled", true, "Watch the floods")
Config.Add("net_per_second", 150, "Network messages a client may send in a second", { min = 10, max = 5000, integer = true })
Config.Add("command_count", 20, "Commands a player may run in command_seconds", { min = 3, max = 500, integer = true })
Config.Add("command_seconds", 10, "The window of the commands, in seconds", { min = 1, max = 120, integer = true })
Config.Add("chat_count", 6, "Chat messages a player may send in chat_seconds", { min = 2, max = 100, integer = true })
Config.Add("chat_seconds", 5, "The window of the chat, in seconds", { min = 1, max = 120, integer = true })
Config.Add("repeat_count", 3, "The same chat message this many times in a row is spam", { min = 2, max = 20, integer = true })
Config.Add("strikes", 5, "Strikes that bring the sanction", { min = 1, max = 100, integer = true })
Config.Add("strike_seconds", 30, "Strikes older than this do not count", { min = 5, max = 3600, integer = true })
Config.Add("action", "kick", "What happens at the last strike: nothing (only the staff is told), kick, or ban (a preventive ban)",
    { enum = { "none", "kick", "ban" } })
Config.Add("ban_minutes", 30, "How long the preventive ban lasts, in minutes", { min = 1, max = 525600, integer = true })
Spam.Config = Config

Permissions.Register("ogp_core.spam", { description = "See the strikes of the anti-spam and forgive them (/spam)" })
Permissions.Register("ogp_core.spam.exempt", { description = "Is never touched by the anti-spam" })
Log.Category("spam.flood", { description = "The anti-spam stopped a flood or sanctioned a player" })

local clock = CurTime
local state = setmetatable({}, { __mode = "k" }) -- player -> { net = { t, n }, command = { t, n }, chat = { t, n }, strikes = { times }, last, repeats }

local function stateOf(ply)
    local s = state[ply]
    if not s then
        s = { net = { 0, 0 }, command = { 0, 0 }, chat = { 0, 0 }, strikes = {}, repeats = 0, total = 0, kinds = {} }
        state[ply] = s
    end
    return s
end

local function exempt(ply)
    return not IsValid(ply) or ply:IsBot() or Permissions.Has(ply, "ogp_core.spam.exempt")
end

local function nameOf(ply) return IsValid(ply) and ply:Nick() or "?" end

local function recent(s)
    local limit = clock() - Config.strike_seconds
    local keep = {}
    for _, t in ipairs(s.strikes) do if t >= limit then keep[#keep + 1] = t end end
    s.strikes = keep
    return #keep
end

function Spam.Strikes(ply)
    local s = state[ply]
    return s and recent(s) or 0
end

function Spam.Forgive(ply)
    local s = state[ply]
    if s then s.strikes, s.repeats = {}, 0 end
end

-- A strike: told to the staff, written in the logs, and the sanction when there are enough of them. Returns the number of strikes.
function Spam.Strike(ply, kind, detail)
    if not Config.enabled or exempt(ply) then return 0 end
    local s = stateOf(ply)
    s.strikes[#s.strikes + 1] = clock()
    s.total = s.total + 1
    s.kinds[kind] = (s.kinds[kind] or 0) + 1
    local count = recent(s)
    Log.Write("spam.flood", { actor = ply, data = { kind = kind, detail = detail, strikes = count } })
    OGP.Commands.Staff(string.format("Spam (%s) by %s: strike %d/%d%s", kind, nameOf(ply), count, Config.strikes, detail and (" - " .. detail) or ""), ply)
    hook.Run("OGP.SpamStrike", ply, kind, count)
    if count >= Config.strikes and Config.action ~= "none" and OGP.Mod then
        local reason = "Spam (" .. kind .. ")"
        s.strikes = {}
        if Config.action == "ban" then
            OGP.Mod.Ban(ply, { reason = reason, length = OGP.Values.Duration.New(Config.ban_minutes * 60) })
        else
            OGP.Mod.Kick(ply, { reason = reason })
        end
    end
    return count
end

-- One event of a kind in its window. True when it is over the budget.
local function over(s, kind, limit, window)
    local w, now = s[kind], clock()
    if now - w[1] >= window then w[1], w[2] = now, 0 end
    local n = w[2] + 1
    w[2] = n
    return n > limit, n == limit + 1 -- the second value: the first time of this window (one strike per window)
end

-- The network -------------------------------------------------------------------------------------------------------------------

local original = net.Incoming
if not Spam._original then Spam._original = original end -- a Lua refresh must not wrap the wrapper
local base = Spam._original

net.Incoming = function(len, ply)
    if Config.enabled and IsValid(ply) then
        local tooMany, first = over(stateOf(ply), "net", Config.net_per_second, 1)
        if tooMany then
            if first and not exempt(ply) then Spam.Strike(ply, "network", Config.net_per_second .. " messages in a second") end
            if not exempt(ply) then return end
        end
    end
    return base(len, ply)
end

-- The commands ------------------------------------------------------------------------------------------------------------------

-- Called before a command of a player runs: false = drop it.
function Spam.Allow(ply, kind)
    if kind ~= "command" or not Config.enabled or not IsValid(ply) then return true end
    local tooMany, first = over(stateOf(ply), "command", Config.command_count, Config.command_seconds)
    if not tooMany or exempt(ply) then return true end
    if first then
        Spam.Strike(ply, "commands", Config.command_count .. " commands in " .. Config.command_seconds .. " seconds")
        ply:ChatPrint("Too many commands: slow down.")
    end
    return false
end

-- The chat ----------------------------------------------------------------------------------------------------------------------

hook.Add("PlayerSay", "OGP.Spam.Chat", function(ply, text)
    if not Config.enabled or exempt(ply) then return end
    if string.sub(text, 1, 1) == OGP.Commands.Exec.Prefix() then return end -- commands have their own count
    local s = stateOf(ply)
    local tooMany, first = over(s, "chat", Config.chat_count, Config.chat_seconds)
    local same = string.lower(text) == s.last
    s.last = string.lower(text)
    s.repeats = same and s.repeats + 1 or 1
    if tooMany then
        if first then Spam.Strike(ply, "chat", Config.chat_count .. " messages in " .. Config.chat_seconds .. " seconds") ply:ChatPrint("Too many messages: slow down.") end
        return ""
    end
    if s.repeats >= Config.repeat_count then
        if s.repeats == Config.repeat_count then Spam.Strike(ply, "chat", "the same message again and again") ply:ChatPrint("Do not repeat yourself.") end
        return ""
    end
end)

hook.Add("PlayerDisconnected", "OGP.Spam.Forget", function(ply) state[ply] = nil end)

-- What the staff sees -------------------------------------------------------------------------------------------------------------

-- The players with strikes, or that were touched: { player, strikes, total, kinds }.
function Spam.Report()
    local out = {}
    for _, ply in ipairs(player.GetAll()) do
        local s = state[ply]
        if s and s.total > 0 then out[#out + 1] = { player = ply, strikes = recent(s), total = s.total, kinds = s.kinds } end
    end
    table.sort(out, function(a, b) return a.total > b.total end)
    return out
end

OGP.Commands.Register("ogp_spam", {
    help = "The anti-spam: its limits and who it stopped", permission = "ogp_core.spam",
    run = function(ctx)
        ctx.Reply("Anti-spam %s: network %d/s, commands %d per %ds, chat %d per %ds; %d strikes in %ds then %s.",
            Config.enabled and "on" or "off", Config.net_per_second, Config.command_count, Config.command_seconds, Config.chat_count,
            Config.chat_seconds, Config.strikes, Config.strike_seconds, Config.action)
        local report = Spam.Report()
        if #report == 0 then ctx.Reply("Nobody was stopped.") return end
        for _, r in ipairs(report) do
            local parts = {}
            for kind, n in pairs(r.kinds) do parts[#parts + 1] = kind .. " x" .. n end
            table.sort(parts)
            ctx.Reply("  %s: %d now, %d in all (%s)", nameOf(r.player), r.strikes, r.total, table.concat(parts, ", "))
        end
    end,
})

OGP.Commands.Register("ogp_spamreset", {
    help = "Forget the strikes of players", permission = "ogp_core.spam",
    args = { { "who", "players" } },
    run = function(ctx, a)
        for _, p in ipairs(a.who) do Spam.Forgive(p:GetEntity()) end
        ctx.Reply("Forgiven: %d player(s).", #a.who)
    end,
})
