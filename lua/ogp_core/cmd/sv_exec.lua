-- What happens between "someone typed a command" and "the command runs": the chat, the permission, the parser, the confirmation,
-- the cooldown, the logs. Every command of OGP goes through here, from the console and from the chat alike.
--
--   Console      !ban Bob 7d cheating               (a player's console, or the server's)
--   Chat         /ban Bob 7d cheating               (the same command; the prefix is the setting chat_prefix of ogp_core)
--
-- Replies go where the command was typed. The server console always may; a player needs the permission of the command (a command
-- without one is for everyone). A command that asks for a confirmation answers with a code to repeat: !confirm 4821.

local Commands = OGP.Commands
local Args = OGP.Args

local Config = OGP.Config.File("ogp_core")
Config.Add("chat_prefix", "/", "What a chat message starts with to be a command (one character)",
    { category = "commands", enum = { "/", "!", "." } })
Config.Add("confirm_seconds", 30, "How long a confirmation code is valid", { category = "commands", min = 5, max = 300, integer = true })
Config.Add("mass_confirm", 5, "A command that targets this many players or more asks for a confirmation (0: never)",
    { category = "commands", min = 0, max = 128, integer = true })

OGP.Permissions.Register("ogp_core.staff", { description = "See what the staff does (sanctions, tickets...) as it happens" })

OGP.Log.Category("admin.command", { description = "A command was run (who, what, with which arguments, the outcome)", enabled = true })

local Exec = {}
Commands.Exec = Exec

local function actorKey(ctx) return ctx.ply and ctx.ply:SteamID64() or "console" end

-- Telling the staff ------------------------------------------------------------------------------------------------------------

-- A line for every player who may see what the staff does, and for the server console.
function Commands.Staff(message, except)
    for _, ply in ipairs(player.GetAll()) do
        if IsValid(ply) and ply ~= except and OGP.Permissions.Has(ply, "ogp_core.staff") then ply:ChatPrint("[OGP] " .. message) end
    end
    MsgC(Color(255, 200, 80), "[OGP] ", Color(255, 255, 255), message, "\n")
end

-- Confirmation -------------------------------------------------------------------------------------------------------------------

local pending = {} -- actor -> { code, run, expires, text }

local function newCode() return string.format("%04d", math.random(0, 9999)) end

function Exec.Prefix() return Config.chat_prefix end
function Exec.Pending(ctx) return pending[actorKey(ctx)] end

-- Asks `ctx` to repeat with a code before `go` runs. Returns the code.
function Exec.AskConfirm(ctx, text, go)
    local code = newCode()
    local seconds = Config.confirm_seconds
    pending[actorKey(ctx)] = { code = code, go = go, expires = (SysTime and SysTime() or os.clock()) + seconds, text = text }
    ctx.Reply("%s", text)
    ctx.Reply("To confirm, type: %s %s   (valid %d seconds; %s to cancel)", Commands.ShownName("confirm", ctx.via), code, seconds, Commands.ShownName("cancel", ctx.via))
    return code
end

local function now() return SysTime and SysTime() or os.clock() end

Commands.Register("confirm", {
    help = "Confirm a dangerous command with the code you were given",
    args = { { "code", "word" } },
    quiet = true,
    run = function(ctx, a)
        local key = actorKey(ctx)
        local p = pending[key]
        if not p then ctx.Reply("Nothing is waiting for a confirmation.") return end
        if now() > p.expires then pending[key] = nil ctx.Reply("The code expired: run the command again.") return end
        if a.code ~= p.code then
            ctx.Reply("Wrong code. Nothing was done; the code is still valid.")
            return
        end
        pending[key] = nil
        p.go(ctx)
    end,
})

Commands.Register("cancel", {
    help = "Cancel the command waiting for a confirmation",
    quiet = true,
    run = function(ctx)
        if pending[actorKey(ctx)] then pending[actorKey(ctx)] = nil ctx.Reply("Cancelled.") else ctx.Reply("Nothing is waiting.") end
    end,
})

-- Running ------------------------------------------------------------------------------------------------------------------------

local lastRun = {} -- actor .. command -> time

local function logRun(target, ctx, name, words, outcome)
    if target.quiet then return end
    OGP.Log.Write("admin.command", { actor = ctx.ply, data = { command = name, args = table.concat(words, " "), via = ctx.via, outcome = outcome } })
end

local function countTargets(values, spec)
    local n = 0
    for i, s in ipairs(spec or {}) do
        local v = values[i]
        if (s.type == "players") and type(v) == "table" then n = math.max(n, #v) end
    end
    return n
end

-- Runs a command or a subcommand: checks, parses, asks to confirm, runs. `def` is the command that holds it.
function Exec.Run(target, ctx, words, name, def)
    local permission = target.permission or def.permission
    if permission and ctx.ply and not OGP.Permissions.Has(ctx.ply, permission) then
        ctx.Reply("You need the permission %s.", permission)
        logRun(target, ctx, name, words, "refused: no permission")
        return
    end
    if (target.consoleOnly or def.consoleOnly) and (ctx.ply or ctx.via == "chat") then
        ctx.Reply("This command only works from the server console.")
        return
    end
    if ctx.via == "chat" and (target.chat == false or def.chat == false) then
        ctx.Reply("This command is not available in the chat: use the console.")
        return
    end
    local cooldown = target.cooldown or def.cooldown
    if cooldown and ctx.ply then
        local key = actorKey(ctx) .. name
        local last = lastRun[key]
        if last and now() - last < cooldown then
            ctx.Reply("Wait %d second(s) before using this again.", math.ceil(cooldown - (now() - last)))
            return
        end
        lastRun[key] = now()
    end

    local values = words
    if target.args then
        local flags = {}
        for letter, on in pairs(target.flags or {}) do if on then flags[letter] = true end end
        local err
        values, err = Args.Parse(target.args, words, ctx, flags)
        if not values then
            ctx.Reply("%s", err)
            ctx.Reply("Usage: %s %s", name, Args.Usage(target.args))
            logRun(target, ctx, name, words, "refused: " .. tostring(err))
            return
        end
    end

    -- runCtx: where the answer goes when the command was waiting for a confirmation (the one who confirms, maybe through another interface)
    local function go(runCtx)
        runCtx = runCtx or ctx
        local ok, err = pcall(target.run, runCtx, values)
        if not ok then
            runCtx.Reply("Error: %s", tostring(err))
            OGP.Log.Error("command '%s' failed: %s", name, tostring(err))
            logRun(target, runCtx, name, words, "error: " .. tostring(err))
        else
            logRun(target, runCtx, name, words, "ok")
        end
    end

    local text
    if target.confirm then
        text = type(target.confirm) == "function" and target.confirm(ctx, values) or ("This will run: " .. name .. " " .. table.concat(words, " "))
    elseif target.args and Config.mass_confirm > 0 and countTargets(values, target.args) >= Config.mass_confirm then
        text = string.format("This reaches %d players.", countTargets(values, target.args))
    end
    if text then return Exec.AskConfirm(ctx, text, go) end
    go()
end

Commands._Exec = function(target, ctx, words, name, def)
    -- a command without args or permission runs as it always did: run(ctx, words)
    if not target.permission and not def.permission and not target.args and not target.consoleOnly and not def.consoleOnly
        and not target.confirm and not target.cooldown and not def.cooldown and target.chat == nil and def.chat == nil then
        local ok, err = pcall(target.run, ctx, words)
        if not ok then
            ctx.Reply("Error: %s", tostring(err))
            OGP.Log.Error("command '%s' failed: %s", name, tostring(err))
        end
        return
    end
    return Exec.Run(target, ctx, words, name, def)
end

-- The chat ---------------------------------------------------------------------------------------------------------------------

-- "/ban Bob 7d" -> runs the command ban (or an alias). Returns true when the message was a command of OGP.
function Exec.Chat(ply, text)
    local prefix = Config.chat_prefix
    if string.sub(text, 1, #prefix) ~= prefix then return false end
    local words = Args.Split(string.sub(text, #prefix + 1))
    local first = words[1] and string.lower(words[1])
    if not first or first == "" then return false end
    local name = "ogp_" .. first
    local def = Commands._defs[name] or Commands._defs[Commands._alias[first] or ""]
    if not def or def.suspended or def.chat == false then return false end
    table.remove(words, 1)
    Commands.Dispatch(def.name, ply, words, "chat")
    return true
end

-- Runs a line as a command for a player, as an interface does ("ban Bob 7d rude", "/ban Bob 7d", "!ban Bob 7d"): the same permission,
-- immunity, confirmation and log as the chat. Each line of the answer goes to sink(line). Returns false and why when it is not a command.
function Exec.RunLine(ply, line, sink, via)
    local words = Args.Split(tostring(line or ""))
    local first = words[1] and string.lower(words[1])
    if not first then return false, "empty command" end
    local prefix = Config.chat_prefix
    if string.sub(first, 1, #prefix) == prefix then first = string.sub(first, #prefix + 1) end
    if string.sub(first, 1, 1) == "!" then first = string.sub(first, 2) end
    local def = Commands._defs[first] or Commands._defs["ogp_" .. first] or Commands._defs[Commands._alias[first] or ""]
    if not def or def.suspended then return false, "no command '" .. first .. "'" end
    table.remove(words, 1)
    Commands.Dispatch(def.name, ply, words, via or "interface", sink)
    return true
end

hook.Add("PlayerSay", "OGP.Commands.Chat", function(ply, text)
    if Exec.Chat(ply, text) then return "" end
end)
