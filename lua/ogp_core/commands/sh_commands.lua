OGP.Commands = OGP.Commands or {}
local Commands = OGP.Commands

Commands._defs = Commands._defs or {}   -- name -> definition, for the commands of this realm
Commands._remote = Commands._remote or {} -- client: description of the server's commands
Commands._alias = Commands._alias or {}   -- another name of a command -> its name

local NAME_PATTERN = "^[a-z][a-z0-9_]*$"
local SUB_PATTERN = "^[a-z][a-z0-9_]*$"
local PAD = 30
local copyOptions

-- A command has one name, written the way a player types it ("ban", "goto"): in the console it is "!ban", in the chat "/ban". The
-- registry keeps it as "ogp_ban" (its identifier), and every function that takes a name accepts either form.
function Commands.Canonical(name)
    if type(name) ~= "string" then return name end
    name = (string.gsub(name, "^[/!]", ""))
    if string.sub(name, 1, 4) ~= "ogp_" then name = "ogp_" .. name end
    return name
end
local canonical = Commands.Canonical

-- What a player types for a command in the console: "!ban".
function Commands.ConsoleName(name) return "!" .. (string.gsub(canonical(name), "^ogp_", "")) end

-- The name as shown to whoever typed the command: "/ban" in the chat, "!ban" in the console.
local function shown(name, via)
    local short = (string.gsub(canonical(name), "^ogp_", ""))
    if via == "chat" then return (Commands.Exec and Commands.Exec.Prefix and Commands.Exec.Prefix() or "/") .. short end
    return "!" .. short
end
Commands.ShownName = shown

-- Replies --------------------------------------------------------------------------------------

-- ctx.ply: who typed it (nil: the server console). ctx.via: "console" or "chat" (a command typed in the chat with its / ).
-- ctx.Reply(text, ...) answers where it was typed: in the console, or in the chat.
-- sink: a function that takes each line of the answer (an interface that runs a command for a player: OGP Admin); without it the answer
-- goes to the player's chat or console, or to the server console.
local function newContext(ply, via, sink)
    local ctx = { ply = IsValid(ply) and ply or nil, via = via or "console" }
    ctx.IsConsole = ctx.ply == nil and SERVER

    function ctx.Reply(msg, ...)
        local line = select("#", ...) > 0 and string.format(msg, ...) or tostring(msg)
        if sink then
            sink(line)
        elseif SERVER and ctx.ply then
            if ctx.via == "chat" then ctx.ply:ChatPrint(line) else ctx.ply:PrintMessage(HUD_PRINTCONSOLE, line .. "\n") end
        else
            MsgC(Color(255, 255, 255), line, "\n")
        end
    end
    return ctx
end
Commands.NewContext = newContext

-- Help text ------------------------------------------------------------------------------------

local function usageOf(def)
    if def.usage and def.usage ~= "" then return def.usage end
    if def.args and OGP.Args then return OGP.Args.Usage(def.args) end
    return ""
end

local function describe(def)
    local info = { name = def.name, help = def.help, usage = usageOf(def), subs = {}, permission = def.permission, consoleOnly = def.consoleOnly, aliases = def.aliases }
    if def.subcommands then
        for name, sub in pairs(def.subcommands) do
            info.subs[#info.subs + 1] = { name = name, help = sub.help, usage = usageOf(sub), permission = sub.permission, consoleOnly = sub.consoleOnly }
        end
        table.sort(info.subs, function(a, b) return a.name < b.name end)
    end
    return info
end

-- A description of a command: { name, help, usage, subs = { {name, help, usage}... } }.
function Commands.Describe(name)
    name = canonical(name)
    local def = Commands._defs[name]
    if def then return describe(def), false end
    return Commands._remote[name], true
end

local function names(tbl)
    local list = {}
    for name in pairs(tbl) do list[#list + 1] = name end
    table.sort(list)
    return list
end

-- May this player see the command in their list? (On the server, a command that needs a permission is for those who have it.)
local function visible(def, ply)
    if not (SERVER and ply and def.permission and OGP.Permissions) then return true end
    return OGP.Permissions.Has(ply, def.permission)
end

-- Local commands first, then the server's (on a client). On the server, `ply` limits the list to what they may use.
function Commands.List(ply)
    local list = {}
    for _, name in ipairs(names(Commands._defs)) do
        if not Commands._defs[name].suspended and visible(Commands._defs[name], ply) then
            list[#list + 1] = { info = describe(Commands._defs[name]), remote = false }
        end
    end
    for _, name in ipairs(names(Commands._remote)) do
        if not Commands._defs[name] then list[#list + 1] = { info = Commands._remote[name], remote = true } end
    end
    return list
end

function Commands.HelpLines(name, via)
    local info, remote = Commands.Describe(name)
    if not info then return nil end

    local label = shown(info.name, via)
    local lines = { string.format("%s - %s%s", label, info.help, remote and " (server command)" or "") }
    if #info.subs > 0 then
        lines[#lines + 1] = "Usage: " .. label .. " <subcommand> [arguments]"
        lines[#lines + 1] = "Subcommands:"
        for _, sub in ipairs(info.subs) do
            local usage = sub.name .. (sub.usage ~= "" and (" " .. sub.usage) or "")
            lines[#lines + 1] = string.format("  %-" .. PAD .. "s %s", usage, sub.help)
        end
        lines[#lines + 1] = "  " .. string.format("%-" .. PAD .. "s %s", "help", "Show this help")
    else
        lines[#lines + 1] = "Usage: " .. label .. (info.usage ~= "" and (" " .. info.usage) or "")
    end
    if info.aliases and #info.aliases > 0 then
        local also = {}
        for _, alias in ipairs(info.aliases) do also[#also + 1] = shown(alias, via) end
        lines[#lines + 1] = "Also: " .. table.concat(also, ", ")
    end
    if info.consoleOnly then lines[#lines + 1] = "Only from the server console." end
    if info.permission then lines[#lines + 1] = "Permission: " .. info.permission end
    return lines
end

function Commands.ListLines(ply, via)
    local lines = { string.format("OGP commands (use '%s help' or '%s <command>' for details):", shown("command", via), shown("help", via)) }
    for _, entry in ipairs(Commands.List(ply)) do
        lines[#lines + 1] = string.format("  %-20s %s%s", shown(entry.info.name, via), entry.info.help, entry.remote and " (server)" or "")
    end
    local suspended = Commands.SuspendedCount()
    if suspended > 0 then
        lines[#lines + 1] = string.format("%d more command(s) are suspended for now.", suspended)
    end
    return lines
end

function Commands.IsSuspended(name)
    local def = Commands._defs[canonical(name)]
    return def ~= nil and def.suspended == true
end

-- How many commands of this realm are registered but suspended.
function Commands.SuspendedCount()
    local count = 0
    for _, def in pairs(Commands._defs) do
        if def.suspended then count = count + 1 end
    end
    return count
end

local function printLines(ctx, lines)
    for _, line in ipairs(lines) do ctx.Reply("%s", line) end
end

-- Dispatch -------------------------------------------------------------------------------------

local function run(target, ctx, args, commandName, def)
    if Commands._Exec then return Commands._Exec(target, ctx, args, commandName, def) end
    local ok, err = pcall(target.run, ctx, args)
    if not ok then
        ctx.Reply("Error: %s", tostring(err))
        OGP.Log.Error("command '%s' failed: %s", commandName, tostring(err))
    end
end

-- Runs a command as `ply` (nil: the server console). args: the words after the command. via: "console" (default) or "chat".
function Commands.Dispatch(name, ply, args, via, sink)
    name = canonical(name)
    local def = Commands._defs[Commands._alias[name] or name]
    if not def then return end
    name = def.name
    if SERVER and ply and OGP.Spam and not OGP.Spam.Allow(ply, "command") then return end
    local ctx = newContext(ply, via, sink)
    args = args or {}

    if args[1] == "help" or (def.subcommands and not args[1]) then
        printLines(ctx, Commands.HelpLines(name, ctx.via))
        return
    end

    if def.subcommands then
        local sub = def.subcommands[args[1]]
        if not sub then
            ctx.Reply("Unknown subcommand '%s'. Try: %s help", tostring(args[1]), shown(name, ctx.via))
            return
        end
        run(sub, ctx, { unpack(args, 2) }, name .. " " .. args[1], def)
    else
        run(def, ctx, args, name, def)
    end
end

local function autocomplete(name)
    return function(_, argStr)
        local def = Commands._defs[name]
        local typed = string.match(argStr or "", "^%s*(.-)$") or ""
        if not def or not def.subcommands or string.find(typed, "%s") then return {} end

        local out = {}
        local subs = names(def.subcommands)
        subs[#subs + 1] = "help"
        table.sort(subs)
        for _, sub in ipairs(subs) do
            if string.sub(sub, 1, #typed) == typed then out[#out + 1] = Commands.ConsoleName(name) .. " " .. sub end
        end
        return out
    end
end

-- What a command (or a subcommand) can say besides help and run, see cmd/sv_exec.lua:
--   permission = "ogp_core.x"   who may run it (nobody without it; the console always may). Without it, everyone may.
--   args = { { "target", "player" }, ... }   typed arguments, read by the parser: run(ctx, values) receives values.target...
--   flags = { s = true }        one-letter options (-s) that the command accepts
--   consoleOnly = true          only the server console may run it (not a player, not the chat)
--   confirm = true | function(ctx, values) -> text    asks to repeat it with !confirm <code>
--   cooldown = seconds          how often one player may run it
--   chat = false                not available in the chat
--   aliases = { "b" }           other names (a command's own only, not a subcommand's)
--   quiet = true                not written in the logs (what is typed often)
local OPTIONS = { "permission", "flags", "consoleOnly", "confirm", "cooldown", "chat", "quiet", "category" }
function copyOptions(stored, def, label)
    for _, key in ipairs(OPTIONS) do stored[key] = def[key] end
    if def.args ~= nil then
        if type(def.args) ~= "table" then error("OGP.Commands.Register('" .. label .. "'): 'args' must be a list", 3) end
        stored.args = def.args
        if OGP.Args then stored.args = OGP.Args.Check(def.args) end
    end
    if def.aliases then stored.aliases = def.aliases end
    stored.permission = def.permission
end

-- Registers a command: "!thing" in the console, "/thing" in the chat (the name has no prefix of OGP, so that the commands of any addon
-- that uses OGP are typed the same way and none steps on the commands of the game). "ogp_thing" is accepted for "thing".
--   OGP.Commands.Register("thing", {
--       help = "Manage things",
--       subcommands = {
--           list = { help = "List things", usage = "[filter]",
--                    run = function(ctx, args) ctx.Reply("...") end },
--       },
--   })
-- or, for a command without subcommands: { help, usage, run = function(ctx, args) end }.
-- `<command> help` and `!help <command>` are provided automatically. `ctx.ply` is the player who
-- ran the command, or nil for the server console; ctx.Reply prints to whoever ran it.
-- A command registered on the server also works from a player's console and appears in their
-- !help.
-- With `suspended = true` the command is kept but not available: it is not a console command and is
-- not listed. Commands.Dispatch can still run it, and removing the flag turns it back on.
function Commands.Register(name, def)
    if type(name) ~= "string" or not string.match(name, NAME_PATTERN) then
        error("OGP.Commands.Register: invalid name '" .. tostring(name) .. "' (expected a lowercase word such as 'thing')", 2)
    end
    name = canonical(name)
    if type(def) ~= "table" or type(def.help) ~= "string" or def.help == "" then
        error("OGP.Commands.Register('" .. name .. "'): 'help' is required", 2)
    end
    if (def.run == nil) == (def.subcommands == nil) then
        error("OGP.Commands.Register('" .. name .. "'): give either 'run' or 'subcommands'", 2)
    end
    if def.run ~= nil and type(def.run) ~= "function" then
        error("OGP.Commands.Register('" .. name .. "'): 'run' must be a function", 2)
    end

    local stored = { name = name, help = def.help, usage = def.usage, run = def.run, suspended = def.suspended == true }
    copyOptions(stored, def, name)
    for _, alias in ipairs(def.aliases or {}) do
        if type(alias) ~= "string" or not string.match(alias, "^[a-z][a-z0-9_]*$") then error("OGP.Commands.Register('" .. name .. "'): invalid alias '" .. tostring(alias) .. "'", 2) end
        Commands._alias[alias], Commands._alias["ogp_" .. alias] = name, name
    end
    if def.subcommands then
        if type(def.subcommands) ~= "table" or next(def.subcommands) == nil then
            error("OGP.Commands.Register('" .. name .. "'): 'subcommands' must not be empty", 2)
        end
        stored.subcommands = {}
        for subName, sub in pairs(def.subcommands) do
            if type(subName) ~= "string" or not string.match(subName, SUB_PATTERN) or subName == "help" then
                error("OGP.Commands.Register('" .. name .. "'): invalid subcommand name '" .. tostring(subName) .. "'", 2)
            end
            if type(sub) ~= "table" or type(sub.help) ~= "string" or type(sub.run) ~= "function" then
                error("OGP.Commands.Register('" .. name .. "'): subcommand '" .. subName .. "' needs 'help' and 'run'", 2)
            end
            stored.subcommands[subName] = { help = sub.help, usage = sub.usage, run = sub.run }
            copyOptions(stored.subcommands[subName], sub, name .. " " .. subName)
        end
    end

    Commands._defs[name] = stored
    if stored.suspended then return true end

    concommand.Add(Commands.ConsoleName(name), function(ply, _, args) Commands.Dispatch(name, ply, args) end, autocomplete(name))
    for _, alias in ipairs(stored.aliases or {}) do
        concommand.Add("!" .. alias, function(ply, _, args) Commands.Dispatch(name, ply, args) end, autocomplete(name))
    end

    if Commands._OnRegistered then Commands._OnRegistered(name) end
    return true
end

-- Not in the chat: /help belongs to the roleplay addons (BlueRP, DarkRP). The chat has /commands.
Commands.Register("help", {
    help = "List the OGP commands, or explain one", chat = false,
    usage = "[command]",
    run = function(ctx, args)
        if not args[1] then
            printLines(ctx, Commands.ListLines(ctx.ply, ctx.via))
            return
        end
        local name = Commands.Canonical((string.gsub(string.lower(args[1]), "^%.", "")))
        name = Commands._alias[name] or name
        if Commands.IsSuspended(name) then ctx.Reply("%s is suspended for now.", name) return end
        local def = Commands._defs[name]
        if def and not visible(def, ctx.ply) then
            ctx.Reply("You may not use %s (it needs the permission %s).", name, def.permission)
            return
        end
        local lines = Commands.HelpLines(name, ctx.via)
        if lines then printLines(ctx, lines) return end
        local found = {}
        for _, entry in ipairs(Commands.List(ctx.ply)) do found[#found + 1] = string.sub(entry.info.name, 5) end
        local hits = {}
        for _, hit in ipairs(OGP.Fuzzy and OGP.Fuzzy.Rank(args[1], found, nil, 4) or {}) do hits[#hits + 1] = hit.item end
        ctx.Reply("Unknown command '%s'.%s Try: %s", args[1], #hits > 0 and (" Did you mean " .. table.concat(hits, ", ") .. "?") or "", shown("help", ctx.via))
    end,
})
