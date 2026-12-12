-- The rules of the game. The game keeps them as console variables of the server, which a player cannot change on a dedicated server
-- (not even from the checkboxes of the spawn menu); here whoever has ogp_core.rules does, from the console, the chat, OGP Admin, or those
-- same checkboxes (the client tells the server, which checks the permission).
--
--   OGP.Rules.Register("my_rule", { cvar = "my_cvar", type = "bool" | "int" | "float", default = 0, min = 0, max = 10,
--                                   description = "...", category = "npcs" })     -- an addon can declare its own
--   OGP.Rules.Set("ai_disabled", true)    OGP.Rules.Get("ai_disabled")    OGP.Rules.Reset("ai_disabled")
--
-- The file garrysmod/data/ogp_core/rules.txt lists them. A switch says "default" (the game's value, which OGP does not touch), "on"
-- or "off"; a number says the number. At start OGP applies the ones that are not the game's own, so server.cfg stays in charge of the others.

local Rules = {}
OGP.Rules = Rules

local Config = OGP.Config.File("rules", { addon = "ogp_core",
    description = "The rules of the game: settings of the server itself (NPC thinking, god mode, noclip, gravity, limits...).\n" ..
        "A switch is default (the game's own value, not touched), on or off. Edit and save: the server applies the change." })

OGP.Permissions.Register("ogp_core.rules", { description = "Change the rules of the game: NPC thinking, god mode, noclip... (/rule)" })
OGP.Log.Category("admin.rule", { description = "A rule of the game was changed (who, which, the old and the new value)" })

util.AddNetworkString("ogp_rules")
util.AddNetworkString("ogp_rules_set")

Rules._list, Rules._order = {}, {}

local function cvarValue(rule)
    local cv = GetConVar and GetConVar(rule.cvar)
    return cv, cv and cv:GetString() or nil
end

-- The value the game has by itself: the default the game gives the variable, else what is declared.
local function gameDefault(rule)
    local cv = GetConVar and GetConVar(rule.cvar)
    if cv and cv.GetDefault then return tonumber(cv:GetDefault()) or rule.default or 0 end
    return rule.default or 0
end

-- Gives the variable the value of the file, or leaves it alone ("default" for a switch, the game's own number for a number).
local function apply(rule, force)
    local value = Config[rule.id]
    local text
    if rule.type == "bool" then
        if value == "default" then
            if not force then return end
            text = tostring(gameDefault(rule))
        else
            text = value == "on" and "1" or "0"
        end
    else
        if value == gameDefault(rule) and not force then return end
        text = string.format("%.10g", value)
    end
    RunConsoleCommand(rule.cvar, text)
    return text
end

function Rules.Register(id, def)
    if type(id) ~= "string" or not string.match(id, "^[a-z][a-z0-9_]*$") then error("OGP.Rules.Register: invalid id '" .. tostring(id) .. "'", 2) end
    if type(def) ~= "table" or type(def.cvar) ~= "string" then error("OGP.Rules.Register('" .. id .. "'): give the console variable as cvar", 2) end
    local kind = def.type or "bool"
    if kind ~= "bool" and kind ~= "int" and kind ~= "float" then error("OGP.Rules.Register('" .. id .. "'): type is bool, int or float", 2) end
    local rule = { id = id, cvar = def.cvar, type = kind, default = def.default, min = def.min, max = def.max,
        description = def.description or id, category = def.category or "game" }
    if not Rules._list[id] then Rules._order[#Rules._order + 1] = id end
    Rules._list[id] = rule
    if kind == "bool" then
        Config.Add(id, "default", rule.description, { category = rule.category, enum = { "default", "on", "off" } })
    else
        local default = gameDefault(rule)
        Config.Add(id, default, rule.description, { category = rule.category, min = rule.min or -1e9, max = rule.max or 1e9, integer = kind == "int" })
    end
    Config.OnChange(id, function() apply(rule, true) Rules._Tell() end)
    apply(rule, false)
    return rule
end

function Rules.Get(id)
    local rule = Rules._list[id]
    if not rule then return nil end
    local value = Config[id]
    if rule.type == "bool" then
        if value == "default" then return nil end
        return value == "on"
    end
    return value
end

-- A value as text, for people: "on", "off", "default (off)", "600".
function Rules.Show(id)
    local rule = Rules._list[id]
    if not rule then return "?" end
    local value = Config[id]
    if rule.type == "bool" then
        if value ~= "default" then return value end
        local cv, current = cvarValue(rule)
        return "default" .. (cv and (" (" .. (tonumber(current) ~= 0 and "on" or "off") .. ")") or "")
    end
    return tostring(value)
end

-- Sets a rule: true/false/"default"/"on"/"off" for a switch, a number for a number. Returns true, or false and why.
function Rules.Set(id, value)
    local rule = Rules._list[id]
    if not rule then return false, "no rule '" .. tostring(id) .. "'" end
    if rule.type == "bool" then
        if value == true or value == "on" then value = "on" elseif value == false or value == "off" then value = "off"
        elseif value == "default" or value == nil then value = "default" else return false, "a switch is on, off or default" end
    else
        value = tonumber(value)
        if not value then return false, "this rule is a number" end
        if rule.min and value < rule.min then return false, "at least " .. rule.min end
        if rule.max and value > rule.max then return false, "at most " .. rule.max end
    end
    local before = Rules.Show(id)
    local ok, why = Config.Set(id, value)
    if not ok then return false, why end
    OGP.Log.Write("admin.rule", { data = { rule = id, from = before, to = Rules.Show(id) } })
    return true
end

function Rules.Reset(id) return Rules.Set(id, Rules._list[id] and (Rules._list[id].type == "bool" and "default" or gameDefault(Rules._list[id])) or nil) end

function Rules.List()
    local out = {}
    for _, id in ipairs(Rules._order) do
        local r = Rules._list[id]
        out[#out + 1] = { id = id, cvar = r.cvar, type = r.type, description = r.description, category = r.category, value = Rules.Show(id),
            default = r.type == "bool" and "default" or gameDefault(r), min = r.min, max = r.max }
    end
    return out
end

-- The rules the game has -------------------------------------------------------------------------------------------------------

local function bool(id, cvar, description, category) Rules.Register(id, { cvar = cvar, type = "bool", description = description, category = category }) end
local function number(id, cvar, description, category, default, min, max, kind)
    Rules.Register(id, { cvar = cvar, type = kind or "int", description = description, category = category, default = default, min = min, max = max })
end

bool("ai_disabled", "ai_disabled", "NPCs do not think: they stand still", "npcs")
bool("ai_ignoreplayers", "ai_ignoreplayers", "NPCs ignore players", "npcs")
bool("ai_serverragdolls", "ai_serverragdolls", "NPC corpses stay on the server (they are not removed)", "npcs")
bool("god_mode", "sbox_godmode", "Players take no damage", "players")
bool("noclip", "sbox_noclip", "Players may fly through walls (noclip)", "players")
bool("weapons", "sbox_weapons", "Players get weapons when they spawn", "players")
bool("pvp", "sbox_playershurtplayers", "Players can hurt each other", "players")
bool("fall_damage", "mp_falldamage", "Falling hurts (realistic fall damage)", "players")
number("alltalk", "sv_alltalk", "Voice chat: 0 teams and distance, 1 everybody, 2 everybody even when dead", "players", 0, 0, 2)
number("gravity", "sv_gravity", "Gravity (600 is the game's)", "world", 600, -10000, 10000, "float")
number("time_scale", "phys_timescale", "Speed of the physics (1 is normal)", "world", 1, 0.01, 10, "float")
for _, limit in ipairs({
    { "props", "sbox_maxprops", "props", 200 }, { "ragdolls", "sbox_maxragdolls", "ragdolls", 10 }, { "npcs", "sbox_maxnpcs", "NPCs", 10 },
    { "vehicles", "sbox_maxvehicles", "vehicles", 4 }, { "effects", "sbox_maxeffects", "effects", 200 }, { "balloons", "sbox_maxballoons", "balloons", 100 },
    { "buttons", "sbox_maxbuttons", "buttons", 50 }, { "cameras", "sbox_maxcameras", "cameras", 10 }, { "dynamite", "sbox_maxdynamite", "dynamite", 10 },
    { "emitters", "sbox_maxemitters", "emitters", 20 }, { "hoverballs", "sbox_maxhoverballs", "hoverballs", 50 }, { "lamps", "sbox_maxlamps", "lamps", 3 },
    { "lights", "sbox_maxlights", "lights", 5 }, { "sents", "sbox_maxsents", "entities", 100 }, { "thrusters", "sbox_maxthrusters", "thrusters", 50 },
    { "wheels", "sbox_maxwheels", "wheels", 50 },
}) do
    number("max_" .. limit[1], limit[2], "How many " .. limit[3] .. " a player can have", "limits", limit[4], 0, 100000)
end

-- The variables of the gamemode (sbox_...) exist only once it has loaded: what was set before is set again then.
hook.Add("InitPostEntity", "OGP.Rules", function()
    for _, id in ipairs(Rules._order) do apply(Rules._list[id], false) end
end)

-- Telling the clients ---------------------------------------------------------------------------------------------------------

local function send(ply)
    if not (IsValid(ply) and OGP.Net.IsReady(ply) and OGP.Permissions.Has(ply, "ogp_core.rules")) then return end
    local list = Rules.List()
    net.Start("ogp_rules")
    net.WriteUInt(#list, 8)
    for _, r in ipairs(list) do
        net.WriteString(r.id) net.WriteString(r.cvar) net.WriteString(r.type)
        local on = Rules.Get(r.id)
        net.WriteString(r.type == "bool" and (on == nil and "default" or (on and "1" or "0")) or tostring(Rules.Get(r.id)))
    end
    net.Send(ply)
end
Rules.Send = send

OGP.Net.OnReady("ogp_rules", send)
local soon = false
function Rules._Tell()
    hook.Run("OGP.RulesChanged")
    if soon then return end
    soon = true
    timer.Simple(0.1, function()
        soon = false
        for _, ply in ipairs(player.GetAll()) do send(ply) end
    end)
end
hook.Add("OGP.RankChanged", "OGP.Rules", function() Rules._Tell() end)
hook.Add("OGP.RanksChanged", "OGP.Rules", function() Rules._Tell() end)
hook.Add("OGP.OwnPermissionsChanged", "OGP.Rules", function() Rules._Tell() end)

-- A client changed a rule from the checkboxes of the spawn menu: the same permission as the command.
net.Receive("ogp_rules_set", function(_, ply)
    if not IsValid(ply) then return end
    local id, value = string.sub(net.ReadString(), 1, 40), string.sub(net.ReadString(), 1, 24)
    if not OGP.Permissions.Has(ply, "ogp_core.rules") then
        ply:ChatPrint("You need the permission ogp_core.rules to change the rules of the game.")
        Rules.Send(ply) -- puts the checkbox back
        return
    end
    local rule = Rules._list[id]
    if not rule then return end
    local ok, why = Rules.Set(id, rule.type == "bool" and (value == "1" and "on" or "off") or value)
    if ok then
        OGP.Commands.Staff(ply:Nick() .. " set the rule " .. id .. " to " .. Rules.Show(id) .. ".", ply)
    else
        ply:ChatPrint("Refused: " .. tostring(why))
        Rules.Send(ply)
    end
end)

-- Commands -----------------------------------------------------------------------------------------------------------------------

OGP.Args.Register("rule", {
    realm = "server",
    parse = function(text)
        local lower = string.lower(text)
        if Rules._list[lower] then return Rules._list[lower] end
        local starts = {}
        for _, id in ipairs(Rules._order) do if string.sub(id, 1, #lower) == lower then starts[#starts + 1] = id end end
        if #starts == 1 then return Rules._list[starts[1]] end
        local hits = OGP.Fuzzy.Rank(text, Rules._order, nil, 3)
        local names = {}
        for _, h in ipairs(hits) do names[#names + 1] = h.item end
        return nil, "no rule '" .. text .. "'" .. (#names > 0 and (" (did you mean " .. table.concat(names, ", ") .. "?)") or " (see /rule list)")
    end,
    complete = function(text)
        local out = {}
        for _, h in ipairs(OGP.Fuzzy.Rank(text, Rules._order, nil, 12)) do out[#out + 1] = h.item end
        return out
    end,
})

local function told(ctx, text)
    OGP.Commands.Staff((ctx.ply and ctx.ply:Nick() or "the console") .. " " .. text, ctx.ply)
end

OGP.Commands.Register("ogp_rule", {
    help = "The rules of the game: NPC thinking, god mode, noclip, gravity, limits",
    permission = "ogp_core.rules",
    subcommands = {
        list = { help = "The rules and their value (a word to filter)", args = { { "filter", "word", optional = true } },
            run = function(ctx, a)
                for _, r in ipairs(Rules.List()) do
                    if not a.filter or OGP.Fuzzy.Match(a.filter, r.id) or OGP.Fuzzy.Match(a.filter, r.category) then
                        ctx.Reply("%-18s %-14s %s", r.id, r.value, r.description)
                    end
                end
            end },
        get = { help = "The value of a rule", args = { { "rule", "rule" } },
            run = function(ctx, a) ctx.Reply("%s = %s  (%s)", a.rule.id, Rules.Show(a.rule.id), a.rule.description) end },
        set = { help = "Change a rule: on, off or default for a switch, a number for the others", args = { { "rule", "rule" }, { "value", "word" } },
            run = function(ctx, a)
                local value = a.value
                if a.rule.type == "bool" then
                    local b = OGP.Args.Get("bool").parse(value)
                    if string.lower(value) == "default" then value = "default" elseif b == nil then ctx.Reply("A switch is on, off or default.") return else value = b end
                end
                local ok, why = Rules.Set(a.rule.id, value)
                if not ok then ctx.Reply("Refused: %s", tostring(why)) return end
                ctx.Reply("%s is now %s.", a.rule.id, Rules.Show(a.rule.id))
                told(ctx, "set the rule " .. a.rule.id .. " to " .. Rules.Show(a.rule.id) .. ".")
            end },
        reset = { help = "Back to the game's own value", args = { { "rule", "rule" } },
            run = function(ctx, a)
                local ok, why = Rules.Reset(a.rule.id)
                ctx.Reply(ok and "%s is back to %s." or "Refused: %s", ok and a.rule.id or tostring(why), ok and Rules.Show(a.rule.id) or nil)
            end },
    },
})
