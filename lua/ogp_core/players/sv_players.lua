OGP.Players = OGP.Players or {}
local Players = OGP.Players

local DATA_FORMAT = 1
local DATA_KEY_PATTERN = "^[a-z][a-z0-9_]*%.[a-z0-9_.]+$"

local RecordMethods = {} -- available for every player, connected or not
local PlayerMethods = {} -- only for connected players
local facets = {}        -- name -> { factory = function(player), onlineOnly = bool }

Players._online = {}     -- id -> Player (connected)
Players._offline = {}    -- id -> PlayerRecord (not connected)
local dataCache = {}     -- id -> data table, while loaded

-- Identity ---------------------------------------------------------------------------------------

-- A player's id is their SteamID64 as a string (never a number: it does not fit in one). Bots,
-- which have none, get "bot_<name>".
local function idOf(ply)
    if ply:IsBot() then
        return "bot_" .. string.lower((string.gsub(ply:Nick(), "[^%w]", "_")))
    end
    return ply:SteamID64() or ("unknown_" .. ply:EntIndex())
end

local function dataFile(id)
    return "ogp/players/" .. string.gsub(id, "[^%w_]", "_") .. ".json"
end

-- Classes ----------------------------------------------------------------------------------------
-- PlayerRecord is anyone known by id, connected or not. Player is a PlayerRecord who is connected
-- right now: it adds what needs a body in the world (kill, teleport...). Addons add their own
-- sections with RegisterFacet instead of adding methods, so names never collide.

local function lookup(self, key, isPlayer)
    if isPlayer then
        local method = PlayerMethods[key]
        if method ~= nil then return method end
    end
    local method = RecordMethods[key]
    if method ~= nil then return method end

    local facet = facets[key]
    if facet and (isPlayer or not facet.onlineOnly) then
        local cache = rawget(self, "_facets")
        if cache[key] == nil then cache[key] = facet.factory(self) end
        return cache[key]
    end

    if not isPlayer then
        if facet then
            error(string.format("'%s' needs a connected player, but %s is not connected", key, rawget(self, "id")), 2)
        elseif PlayerMethods[key] ~= nil then
            return function(me)
                error(string.format("'%s' needs a connected player, but %s is not connected", key, rawget(me, "id")), 2)
            end
        end
    end
end

local RecordMT = { __index = function(self, key) return lookup(self, key, false) end }
local PlayerMT = { __index = function(self, key) return lookup(self, key, true) end }

local function newRecord(id)
    return setmetatable({ id = id, _facets = {} }, RecordMT)
end

local function entityOf(player)
    local ent = rawget(player, "_entity")
    if not IsValid(ent) then
        error(string.format("player %s has disconnected", rawget(player, "id")), 3)
    end
    return ent
end

-- Lookup -----------------------------------------------------------------------------------------

-- The connected player for a GMod player entity (created on first use), or nil.
function Players.GetByEntity(ply)
    if not IsValid(ply) or not ply:IsPlayer() then return nil end

    local id = idOf(ply)
    local existing = Players._online[id]
    if existing and rawget(existing, "_entity") == ply then return existing end

    local player = setmetatable({ id = id, _entity = ply, _facets = {} }, PlayerMT)
    Players._online[id] = player
    Players._offline[id] = nil
    return player
end

-- The connected player with this id, or nil.
function Players.Get(id)
    local player = Players._online[id]
    if player and IsValid(rawget(player, "_entity")) then return player end
    return nil
end

-- Every connected player.
function Players.GetAll()
    local list = {}
    for _, ply in ipairs(player.GetAll()) do
        local p = Players.GetByEntity(ply)
        if p then list[#list + 1] = p end
    end
    return list
end

-- Anyone known by id: the connected Player when they are online, else an offline PlayerRecord.
function Players.GetRecord(id)
    if type(id) ~= "string" or id == "" then error("OGP.Players.GetRecord: expected a player id string", 2) end
    local online = Players.Get(id)
    if online then return online end
    Players._offline[id] = Players._offline[id] or newRecord(id)
    return Players._offline[id]
end

-- Finds connected players from what an operator types: "@me" (the caller), "@all", an id, or part of
-- a name. Returns a list, which can hold several players when the name is ambiguous.
function Players.Find(query, caller)
    if query == "@me" then
        local me = caller and Players.GetByEntity(caller)
        return me and { me } or {}
    elseif query == "@all" then
        return Players.GetAll()
    end

    local found, needle = {}, string.lower(query)
    for _, p in ipairs(Players.GetAll()) do
        if p.id == query then return { p } end
        if string.find(string.lower(p:GetName()), needle, 1, true) then found[#found + 1] = p end
    end
    return found
end

-- Adds a section to every player: Players.RegisterFacet("inventory", function(player) return {...} end)
-- then player.inventory:Give(...). The factory runs once per player, on first use. With
-- `onlineOnly`, the section exists only for connected players.
function Players.RegisterFacet(name, factory, opts)
    if type(name) ~= "string" or not string.match(name, "^[a-z][a-z0-9_]*$") then
        error("OGP.Players.RegisterFacet: invalid name '" .. tostring(name) .. "'", 2)
    end
    if RecordMethods[name] ~= nil or PlayerMethods[name] ~= nil or name == "id" then
        error("OGP.Players.RegisterFacet: '" .. name .. "' is already a player method", 2)
    end
    if type(factory) ~= "function" then error("OGP.Players.RegisterFacet: expected a factory function", 2) end
    facets[name] = { factory = factory, onlineOnly = opts and opts.onlineOnly == true }
end

-- Methods for everyone -----------------------------------------------------------------------

function RecordMethods:GetId() return self.id end
function RecordMethods:IsOnline() return false end

local function loadData(id)
    if dataCache[id] then return dataCache[id] end
    local file = OGP.Files.ReadJSON(dataFile(id), DATA_FORMAT)
    dataCache[id] = file and type(file.data) == "table" and file.data or {}
    return dataCache[id]
end

local function later(fn)
    timer.Simple(0, fn)
end

-- Stored values belong to the addon that names them: "my_addon.some_key". Reading and writing are
-- asynchronous so that a database can replace the files later; the callback receives (ok, value).
function RecordMethods:GetData(key, callback)
    if type(key) ~= "string" or not string.match(key, DATA_KEY_PATTERN) then
        error("player data keys look like '<addon>.<name>', got '" .. tostring(key) .. "'", 2)
    end
    local id = self.id
    later(function() callback(true, loadData(id)[key]) end)
end

function RecordMethods:SetData(key, value, callback)
    if type(key) ~= "string" or not string.match(key, DATA_KEY_PATTERN) then
        error("player data keys look like '<addon>.<name>', got '" .. tostring(key) .. "'", 2)
    end
    local kind = type(value)
    if value ~= nil and kind ~= "string" and kind ~= "number" and kind ~= "boolean" and kind ~= "table" then
        error("player data must be a string, number, boolean or table, got " .. kind, 2)
    end
    local id = self.id
    later(function()
        local data = loadData(id)
        data[key] = value
        local ok = OGP.Files.WriteJSON(dataFile(id), { format = DATA_FORMAT, data = data })
        if callback then callback(ok, ok and nil or "could not write the player file") end
    end)
end

-- Methods for connected players -----------------------------------------------------------------

function PlayerMethods:IsOnline() return IsValid(rawget(self, "_entity")) end
function PlayerMethods:GetEntity() return entityOf(self) end
function PlayerMethods:GetName() return entityOf(self):Nick() end
function PlayerMethods:IsAlive() return entityOf(self):Alive() end
function PlayerMethods:GetHealth() return entityOf(self):Health() end
function PlayerMethods:GetArmor() return entityOf(self):Armor() end
function PlayerMethods:GetPosition() return entityOf(self):GetPos() end
function PlayerMethods:IsFrozen() return entityOf(self):IsFrozen() end

local function number(value, what)
    if type(value) ~= "number" or value ~= value then error(what .. " must be a number", 3) end
    return value
end

function PlayerMethods:SetHealth(health)
    entityOf(self):SetHealth(math.max(1, math.floor(number(health, "health"))))
end

function PlayerMethods:Heal()
    local ent = entityOf(self)
    ent:SetHealth(ent:GetMaxHealth())
end

function PlayerMethods:SetArmor(armor)
    entityOf(self):SetArmor(math.max(0, math.floor(number(armor, "armor"))))
end

function PlayerMethods:Teleport(position)
    if not isvector(position) then error("Teleport expects a Vector", 2) end
    entityOf(self):SetPos(position)
end

function PlayerMethods:Kill() entityOf(self):Kill() end
function PlayerMethods:Respawn() entityOf(self):Spawn() end
function PlayerMethods:Freeze(frozen) entityOf(self):Freeze(frozen ~= false) end

function PlayerMethods:Give(weapon)
    if type(weapon) ~= "string" or not string.match(weapon, "^[%w_]+$") then
        error("Give expects a weapon class name", 2)
    end
    entityOf(self):Give(weapon)
end

function PlayerMethods:StripWeapons() entityOf(self):StripWeapons() end

function PlayerMethods:GetWeapons()
    local classes = {}
    for _, weapon in ipairs(entityOf(self):GetWeapons()) do classes[#classes + 1] = weapon:GetClass() end
    return classes
end

-- Shows a message in the player's chat.
function PlayerMethods:Notify(message)
    entityOf(self):ChatPrint(tostring(message))
end

-- Lifecycle -------------------------------------------------------------------------------------

hook.Add("PlayerInitialSpawn", "OGP.Players", function(ply)
    Players.GetByEntity(ply)
end)

hook.Add("PlayerDisconnected", "OGP.Players", function(ply)
    local id = idOf(ply)
    local online = Players._online[id]
    if online and rawget(online, "_entity") == ply then
        Players._online[id] = nil
        dataCache[id] = nil
    end
end)

-- Console ---------------------------------------------------------------------------------------

local P = OGP.Permissions
P.Register("ogp.player.list", { description = "List and inspect players", default = "admin" })
P.Register("ogp.player.manage", { description = "Heal, kill, teleport or freeze players", default = "admin" })
P.Register("ogp.player.weapons", { description = "Give or remove players' weapons", default = "superadmin" })
P.Register("ogp.player.data", { description = "Read and write stored player data", default = "superadmin" })

local function targets(ctx, query, many)
    if not query then ctx.Reply("Give a player: a name, an id, @me or @all.") return nil end
    local found = Players.Find(query, ctx.ply)
    if #found == 0 then ctx.Reply("No connected player matches '%s'.", query) return nil end
    if #found > 1 and not (many and query == "@all") then
        ctx.Reply("'%s' matches %d players, be more precise.", query, #found)
        return nil
    end
    return found
end

local function eachTarget(ctx, query, fn)
    local found = targets(ctx, query, true)
    if not found then return end
    for _, p in ipairs(found) do fn(p) end
end

local function parseNumber(ctx, text, what)
    local value = tonumber(text)
    if not value then ctx.Reply("%s must be a number.", what) end
    return value
end

OGP.Commands.Register("ogp_player", {
    help = "Inspect and manage players",
    subcommands = {
        list = {
            help = "List the connected players", perm = "ogp.player.list",
            run = function(ctx)
                for _, p in ipairs(Players.GetAll()) do
                    ctx.Reply("%-24s %-20s %3d hp  %s", p:GetName(), p.id, p:GetHealth(), p:IsAlive() and "alive" or "dead")
                end
            end,
        },
        info = {
            help = "Show the details of a player", usage = "<player>", perm = "ogp.player.list",
            run = function(ctx, args)
                local found = targets(ctx, args[1])
                if not found then return end
                local p = found[1]
                ctx.Reply("%s (%s)", p:GetName(), p.id)
                ctx.Reply("  health %d, armor %d, %s, %s", p:GetHealth(), p:GetArmor(), p:IsAlive() and "alive" or "dead", p:IsFrozen() and "frozen" or "free")
                ctx.Reply("  position %s", tostring(p:GetPosition()))
                ctx.Reply("  weapons: %s", #p:GetWeapons() > 0 and table.concat(p:GetWeapons(), ", ") or "none")
            end,
        },
        kill = {
            help = "Kill players", usage = "<player>", perm = "ogp.player.manage",
            run = function(ctx, args) eachTarget(ctx, args[1], function(p) p:Kill() ctx.Reply("Killed %s.", p:GetName()) end) end,
        },
        respawn = {
            help = "Respawn players", usage = "<player>", perm = "ogp.player.manage",
            run = function(ctx, args) eachTarget(ctx, args[1], function(p) p:Respawn() ctx.Reply("Respawned %s.", p:GetName()) end) end,
        },
        heal = {
            help = "Restore players' health", usage = "<player>", perm = "ogp.player.manage",
            run = function(ctx, args) eachTarget(ctx, args[1], function(p) p:Heal() ctx.Reply("Healed %s.", p:GetName()) end) end,
        },
        health = {
            help = "Set players' health", usage = "<player> <amount>", perm = "ogp.player.manage",
            run = function(ctx, args)
                local amount = parseNumber(ctx, args[2], "The amount")
                if amount then eachTarget(ctx, args[1], function(p) p:SetHealth(amount) ctx.Reply("%s has %d hp.", p:GetName(), p:GetHealth()) end) end
            end,
        },
        armor = {
            help = "Set players' armor", usage = "<player> <amount>", perm = "ogp.player.manage",
            run = function(ctx, args)
                local amount = parseNumber(ctx, args[2], "The amount")
                if amount then eachTarget(ctx, args[1], function(p) p:SetArmor(amount) ctx.Reply("%s has %d armor.", p:GetName(), p:GetArmor()) end) end
            end,
        },
        teleport = {
            help = "Move a player to coordinates or to another player", usage = "<player> <x y z | other player>", perm = "ogp.player.manage",
            run = function(ctx, args)
                local found = targets(ctx, args[1])
                if not found then return end
                local destination
                if args[3] then
                    local x, y, z = tonumber(args[2]), tonumber(args[3]), tonumber(args[4])
                    if not (x and y and z) then ctx.Reply("Coordinates must be three numbers.") return end
                    destination = Vector(x, y, z)
                else
                    local other = targets(ctx, args[2])
                    if not other then return end
                    destination = other[1]:GetPosition() + Vector(0, 0, 8)
                end
                found[1]:Teleport(destination)
                ctx.Reply("Moved %s to %s.", found[1]:GetName(), tostring(destination))
            end,
        },
        freeze = {
            help = "Freeze players in place", usage = "<player>", perm = "ogp.player.manage",
            run = function(ctx, args) eachTarget(ctx, args[1], function(p) p:Freeze(true) ctx.Reply("Froze %s.", p:GetName()) end) end,
        },
        unfreeze = {
            help = "Let frozen players move again", usage = "<player>", perm = "ogp.player.manage",
            run = function(ctx, args) eachTarget(ctx, args[1], function(p) p:Freeze(false) ctx.Reply("Unfroze %s.", p:GetName()) end) end,
        },
        give = {
            help = "Give a weapon", usage = "<player> <weapon class>", perm = "ogp.player.weapons",
            run = function(ctx, args)
                if not args[2] then ctx.Reply("Usage: ogp_player give <player> <weapon class>") return end
                eachTarget(ctx, args[1], function(p) p:Give(args[2]) ctx.Reply("Gave %s to %s.", args[2], p:GetName()) end)
            end,
        },
        strip = {
            help = "Remove all weapons", usage = "<player>", perm = "ogp.player.weapons",
            run = function(ctx, args) eachTarget(ctx, args[1], function(p) p:StripWeapons() ctx.Reply("Stripped %s.", p:GetName()) end) end,
        },
        data = {
            help = "Read or write stored data, even for a player who is not connected", usage = "<player id> <addon.key> [value]", perm = "ogp.player.data",
            run = function(ctx, args)
                local id, key, value = args[1], args[2], args[3]
                if not id or not key then ctx.Reply("Usage: ogp_player data <player id> <addon.key> [value]") return end
                if not string.match(key, DATA_KEY_PATTERN) then ctx.Reply("The key looks like '<addon>.<name>'.") return end

                local record = Players.GetRecord(id)
                if value == nil then
                    record:GetData(key, function(_, stored) ctx.Reply("%s = %s", key, tostring(stored)) end)
                    return
                end
                if value == "true" or value == "false" then value = value == "true" else value = tonumber(value) or value end
                record:SetData(key, value, function(ok, err) ctx.Reply(ok and "Saved." or ("Failed: " .. tostring(err))) end)
            end,
        },
    },
})
