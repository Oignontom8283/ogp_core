OGP.Commands = OGP.Commands or {}
local Commands = OGP.Commands

Commands._defs = Commands._defs or {}   -- name -> definition, for the commands of this realm
Commands._remote = Commands._remote or {} -- client: description of the server's commands

local NAME_PATTERN = "^ogp_[a-z0-9_]+$"
local SUB_PATTERN = "^[a-z][a-z0-9_]*$"
local PAD = 30

-- Replies --------------------------------------------------------------------------------------

local function newContext(ply)
    local ctx = { ply = IsValid(ply) and ply or nil }
    ctx.IsConsole = ctx.ply == nil and SERVER

    function ctx.Reply(msg, ...)
        local line = select("#", ...) > 0 and string.format(msg, ...) or tostring(msg)
        if SERVER and ctx.ply then
            ctx.ply:PrintMessage(HUD_PRINTCONSOLE, line .. "\n")
        else
            MsgC(Color(255, 255, 255), line, "\n")
        end
    end
    return ctx
end
Commands.NewContext = newContext

-- Help text ------------------------------------------------------------------------------------

local function describe(def)
    local info = { name = def.name, help = def.help, usage = def.usage or "", subs = {} }
    if def.subcommands then
        for name, sub in pairs(def.subcommands) do
            info.subs[#info.subs + 1] = { name = name, help = sub.help, usage = sub.usage or "" }
        end
        table.sort(info.subs, function(a, b) return a.name < b.name end)
    end
    return info
end

-- A description of a command: { name, help, usage, subs = { {name, help, usage}... } }.
function Commands.Describe(name)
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

-- Local commands first, then the server's (on a client).
function Commands.List()
    local list = {}
    for _, name in ipairs(names(Commands._defs)) do
        if not Commands._defs[name].suspended then
            list[#list + 1] = { info = describe(Commands._defs[name]), remote = false }
        end
    end
    for _, name in ipairs(names(Commands._remote)) do
        if not Commands._defs[name] then list[#list + 1] = { info = Commands._remote[name], remote = true } end
    end
    return list
end

function Commands.HelpLines(name)
    local info, remote = Commands.Describe(name)
    if not info then return nil end

    local lines = { string.format("%s - %s%s", info.name, info.help, remote and " (server command)" or "") }
    if #info.subs > 0 then
        lines[#lines + 1] = "Usage: " .. info.name .. " <subcommand> [arguments]"
        lines[#lines + 1] = "Subcommands:"
        for _, sub in ipairs(info.subs) do
            local usage = sub.name .. (sub.usage ~= "" and (" " .. sub.usage) or "")
            lines[#lines + 1] = string.format("  %-" .. PAD .. "s %s", usage, sub.help)
        end
        lines[#lines + 1] = "  " .. string.format("%-" .. PAD .. "s %s", "help", "Show this help")
    else
        lines[#lines + 1] = "Usage: " .. info.name .. (info.usage ~= "" and (" " .. info.usage) or "")
    end
    return lines
end

function Commands.ListLines()
    local lines = { "OGP commands (use '<command> help' or 'ogp_help <command>' for details):" }
    for _, entry in ipairs(Commands.List()) do
        lines[#lines + 1] = string.format("  %-20s %s%s", entry.info.name, entry.info.help, entry.remote and " (server)" or "")
    end
    local suspended = Commands.SuspendedCount()
    if suspended > 0 then
        lines[#lines + 1] = string.format("%d more command(s) are suspended for now.", suspended)
    end
    return lines
end

function Commands.IsSuspended(name)
    local def = Commands._defs[name]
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

local function run(target, ctx, args, commandName)
    local ok, err = pcall(target.run, ctx, args)
    if not ok then
        ctx.Reply("Error: %s", tostring(err))
        OGP.Log.Error("command '%s' failed: %s", commandName, tostring(err))
    end
end

function Commands.Dispatch(name, ply, args)
    local def = Commands._defs[name]
    if not def then return end
    local ctx = newContext(ply)
    args = args or {}

    if args[1] == "help" or (def.subcommands and not args[1]) then
        printLines(ctx, Commands.HelpLines(name))
        return
    end

    if def.subcommands then
        local sub = def.subcommands[args[1]]
        if not sub then
            ctx.Reply("Unknown subcommand '%s'. Try: %s help", tostring(args[1]), name)
            return
        end
        run(sub, ctx, { unpack(args, 2) }, name .. " " .. args[1])
    else
        run(def, ctx, args, name)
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
            if string.sub(sub, 1, #typed) == typed then out[#out + 1] = name .. " " .. sub end
        end
        return out
    end
end

-- Registers a console command.
--   OGP.Commands.Register("ogp_thing", {
--       help = "Manage things",
--       subcommands = {
--           list = { help = "List things", usage = "[filter]",
--                    run = function(ctx, args) ctx.Reply("...") end },
--       },
--   })
-- or, for a command without subcommands: { help, usage, run = function(ctx, args) end }.
-- `<command> help` and `ogp_help <command>` are provided automatically. `ctx.ply` is the player who
-- ran the command, or nil for the server console; ctx.Reply prints to whoever ran it.
-- A command registered on the server also works from a player's console and appears in their
-- ogp_help.
-- With `suspended = true` the command is kept but not available: it is not a console command and is
-- not listed. Commands.Dispatch can still run it, and removing the flag turns it back on.
function Commands.Register(name, def)
    if type(name) ~= "string" or not string.match(name, NAME_PATTERN) then
        error("OGP.Commands.Register: invalid name '" .. tostring(name) .. "' (expected 'ogp_...' in lowercase)", 2)
    end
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
        end
    end

    Commands._defs[name] = stored
    if stored.suspended then return true end

    concommand.Add(name, function(ply, _, args) Commands.Dispatch(name, ply, args) end, autocomplete(name))

    if Commands._OnRegistered then Commands._OnRegistered(name) end
    return true
end

Commands.Register("ogp_help", {
    help = "List the OGP commands, or explain one",
    usage = "[command]",
    run = function(ctx, args)
        if not args[1] then
            printLines(ctx, Commands.ListLines())
            return
        end
        local name = string.lower(args[1])
        if not string.match(name, "^ogp_") then name = "ogp_" .. name end
        if Commands.IsSuspended(name) then ctx.Reply("%s is suspended for now.", name) return end
        local lines = Commands.HelpLines(name)
        if lines then printLines(ctx, lines) else ctx.Reply("Unknown command '%s'. Try: ogp_help", args[1]) end
    end,
})
