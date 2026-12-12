-- Tells every client which commands it may use and how they are written, for the suggestions above the chat (cmd/cl_suggest.lua),
-- and answers the client when it asks what can come at an argument that only the server knows (a rank, a job, a map...).

local Commands, Args = OGP.Commands, OGP.Args

util.AddNetworkString("ogp_cmd_list")
util.AddNetworkString("ogp_cmd_complete")

local function argsOf(list)
    local out = {}
    for _, spec in ipairs(list or {}) do
        local t = Args.Get(spec.type)
        local entry = { n = spec.name, t = spec.type, o = spec.optional and true or nil, h = Args.Hint(spec) }
        if spec.type == "choice" then
            local options = type(spec.options) == "function" and spec.options() or spec.options
            entry.opt = options
        end
        if t and t.realm == "server" then entry.s = true end
        out[#out + 1] = entry
    end
    return out
end

local function allowed(ply, target, def)
    local permission = target.permission or def.permission
    if permission and not OGP.Permissions.Has(ply, permission) then return false end
    return true
end

-- A command that does not run from the chat (console only): listed so that ogp_help knows it, not offered above the chat.
local function consoleOnly(target, def)
    return (target.consoleOnly or def.consoleOnly or target.chat == false or def.chat == false) and true or nil
end

-- What this player may run: { { n = "ban", h = help, a = aliases, args = {...}, subs = { { n, h, args } } } }.
local function listFor(ply)
    local out = {}
    for name, def in pairs(Commands._defs) do
        if not def.suspended and allowed(ply, def, def) then
            local entry = { n = string.sub(name, 5), h = def.help, a = def.aliases, args = argsOf(def.args), x = consoleOnly(def, def) }
            if def.subcommands then
                entry.subs = {}
                for sub, subdef in pairs(def.subcommands) do
                    if allowed(ply, subdef, def) then
                        entry.subs[#entry.subs + 1] = { n = sub, h = subdef.help, args = argsOf(subdef.args), u = subdef.usage, x = consoleOnly(subdef, def) }
                    end
                end
                table.sort(entry.subs, function(a, b) return a.n < b.n end)
            end
            out[#out + 1] = entry
        end
    end
    table.sort(out, function(a, b) return a.n < b.n end)
    return out
end
Commands.ListFor = listFor

local function send(ply)
    if not (IsValid(ply) and OGP.Net.IsReady(ply)) then return end
    local list = listFor(ply)
    net.Start("ogp_cmd_list")
    net.WriteString(OGP.Config.File("ogp_core").chat_prefix or "/")
    net.WriteUInt(#list, 12)
    for _, entry in ipairs(list) do net.WriteString(util.TableToJSON(entry)) end
    net.Send(ply)
end
Commands.SendList = send

OGP.Net.OnReady("ogp_cmd_list", send)

-- When what a player may do changes (rank, the permissions of a rank, their own), the list follows, a moment later and once.
local soon = false
local function everyone()
    if soon then return end
    soon = true
    timer.Simple(0.2, function()
        soon = false
        for _, ply in ipairs(player.GetAll()) do send(ply) end
    end)
end
hook.Add("OGP.RankChanged", "OGP.Commands.List", everyone)
hook.Add("OGP.RanksChanged", "OGP.Commands.List", everyone)
hook.Add("OGP.OwnPermissionsChanged", "OGP.Commands.List", everyone)
Commands._OnRegisteredList = everyone
local previous = Commands._OnRegistered
Commands._OnRegistered = function(name)
    if previous then previous(name) end
    everyone()
end

-- Completions only the server can give.
local lastAsk = setmetatable({}, { __mode = "k" })
net.Receive("ogp_cmd_complete", function(_, ply)
    if not IsValid(ply) then return end
    local now = SysTime()
    if lastAsk[ply] and now - lastAsk[ply] < 0.15 then return end -- a few a second at most
    lastAsk[ply] = now
    local id = net.ReadUInt(16)
    local name, sub = net.ReadString(), net.ReadString()
    local index = net.ReadUInt(6)
    local text = string.sub(net.ReadString(), 1, 64)
    local def = Commands._defs["ogp_" .. name]
    local target = def and (sub ~= "" and def.subcommands and def.subcommands[sub] or (sub == "" and def)) or nil
    local out = {}
    if target and target.args and allowed(ply, target, def) then
        local spec = target.args[index]
        local t = spec and Args.Get(spec.type)
        if t and t.complete then
            local ok, list = pcall(t.complete, text, { ply = ply, via = "chat" }, spec)
            if ok and type(list) == "table" then
                for i = 1, math.min(#list, 12) do out[#out + 1] = tostring(list[i]) end
            end
        end
    end
    net.Start("ogp_cmd_complete")
    net.WriteUInt(id, 16)
    net.WriteString(util.TableToJSON(out))
    net.Send(ply)
end)
