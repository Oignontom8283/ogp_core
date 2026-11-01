OGP.Players = OGP.Players or {}
local Players = OGP.Players
local Objects = OGP.Objects

local DATA_FORMAT = 1
local DATA_KEY_PATTERN = "^[a-z][a-z0-9_]*%.[a-z0-9_.]+$"

-- PlayerRecord is anyone known by id, connected or not. Player is a PlayerRecord who is connected right
-- now: it adds what needs a body in the world (kill, teleport...). Both can be extended by addons:
--   OGP.PlayerRecord:RegisterFacet("coins", function(player) return {...} end)  -- everyone
--   OGP.Player:RegisterFacet("loadout", function(player) return {...} end)      -- connected players
-- and both have properties (GetProperty / SetProperty) and stored data (GetData / SetData).
local PlayerRecord = OGP.PlayerRecord or Objects.NewClass("PlayerRecord", OGP.Object)
local Player = OGP.Player or Objects.NewClass("Player", PlayerRecord)
OGP.PlayerRecord, OGP.Player = PlayerRecord, Player

Players._online = {}     -- id -> Player (connected)
Players._offline = {}    -- id -> PlayerRecord (not connected)
local dataCache = {}     -- id -> data table, while loaded

-- Identity ---------------------------------------------------------------------------------------

-- A player's id is their SteamID64 as a string (never a number: it does not fit in one). Bots, which
-- have none, get "bot_<name>".
local function idOf(ply)
    if ply:IsBot() then
        return "bot_" .. string.lower((string.gsub(ply:Nick(), "[^%w]", "_")))
    end
    return ply:SteamID64() or ("unknown_" .. ply:EntIndex())
end
Players.IdOf = idOf

local function dataFile(id)
    return "ogp/players/" .. string.gsub(id, "[^%w_]", "_") .. ".json"
end

-- An offline record that is asked for something only a connected player has says so clearly.
PlayerRecord._missing = function(self, key)
    if self:IsA(Player) then return nil end
    local message = string.format("'%s' needs a connected player, but %s is not connected", key, rawget(self, "id"))
    if Objects.HasFacet(Player, key) then error(message, 2) end
    if Objects.HasMethod(Player, key) then
        return function() error(message, 2) end
    end
end

-- Lookup -----------------------------------------------------------------------------------------

-- The connected player for a GMod player entity (created on first use), or nil.
function Players.GetByEntity(ply)
    if not IsValid(ply) or not ply:IsPlayer() then return nil end

    local id = idOf(ply)
    local existing = Players._online[id]
    if existing and rawget(existing, "_entity") == ply then return existing end

    local player = Player:New({ id = id, _entity = ply })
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
    Players._offline[id] = Players._offline[id] or PlayerRecord:New({ id = id })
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

-- Methods of every PlayerRecord ---------------------------------------------------------------------

function PlayerRecord:GetId() return self.id end
function PlayerRecord:IsOnline() return false end

local function loadData(id)
    if dataCache[id] then return dataCache[id] end
    local file = OGP.Files.ReadJSON(dataFile(id), DATA_FORMAT)
    dataCache[id] = file and type(file.data) == "table" and file.data or {}
    return dataCache[id]
end

local function saveData(id)
    return OGP.Files.WriteJSON(dataFile(id), { format = DATA_FORMAT, data = loadData(id) })
end

-- A change made with Player:SetData is written to the file on the next tick, once for any number of changes.
local dirty, flushScheduled = {}, false

local function flush()
    flushScheduled = false
    for id in pairs(dirty) do
        dirty[id] = nil
        saveData(id)
    end
end

local function markDirty(id)
    dirty[id] = true
    if not flushScheduled then
        flushScheduled = true
        timer.Simple(0, flush)
    end
end

local function checkDataKey(key)
    if type(key) ~= "string" or not string.match(key, DATA_KEY_PATTERN) then
        error("player data keys look like '<addon>.<name>', got '" .. tostring(key) .. "'", 3)
    end
end

local function checkDataValue(value)
    local kind = type(value)
    if value ~= nil and kind ~= "string" and kind ~= "number" and kind ~= "boolean" and kind ~= "table" then
        error("player data must be a string, number, boolean or table, got " .. kind, 3)
    end
end

-- Saved data of anyone, connected or not, read and written asynchronously: the callback receives
-- (ok, value) on the next tick. For a connected player, GetData and SetData below are simpler.
function PlayerRecord:ReadData(key, callback)
    checkDataKey(key)
    local id = self.id
    timer.Simple(0, function() callback(true, loadData(id)[key]) end)
end

function PlayerRecord:WriteData(key, value, callback)
    checkDataKey(key)
    checkDataValue(value)
    local id = self.id
    timer.Simple(0, function()
        loadData(id)[key] = value
        dirty[id] = nil
        local ok = saveData(id)
        if callback then callback(ok, ok and nil or "could not write the player file") end
    end)
end

-- Saved data of a connected player, read and written at once; the file follows on the next tick. Keys are
-- "<addon>.<name>"; values are strings, numbers, booleans or tables (call SetData again after changing a table).
-- Most addons declare their saved variables with Players.RegisterData instead.
function Player:GetData(key, default)
    checkDataKey(key)
    local value = loadData(self.id)[key]
    if value == nil then return default end
    return value
end

function Player:SetData(key, value)
    checkDataKey(key)
    checkDataValue(value)
    loadData(self.id)[key] = value
    markDirty(self.id)
end

local FIELD_PATTERN = "^[a-z][a-z0-9_]*$"

-- Declares variables saved per player, with their default values:
--   OGP.Players.RegisterData("shop", { coins = 0, vip = false })
--   player.shop.coins = player.shop.coins + 10     -- read and write like any variable; saved by itself
-- A value must keep the type of its default (number, string or boolean). Reading or writing a field that was
-- not declared raises an error, which catches typos.
function Players.RegisterData(name, defaults)
    if type(name) ~= "string" or not string.match(name, FIELD_PATTERN) then
        error("OGP.Players.RegisterData: invalid name '" .. tostring(name) .. "'", 2)
    end
    if type(defaults) ~= "table" or next(defaults) == nil then
        error("OGP.Players.RegisterData('" .. name .. "'): give a table of fields with their default values", 2)
    end
    local fields = {}
    for field, default in pairs(defaults) do
        local kind = type(default)
        if type(field) ~= "string" or not string.match(field, FIELD_PATTERN) then
            error("OGP.Players.RegisterData('" .. name .. "'): invalid field name '" .. tostring(field) .. "'", 2)
        end
        if kind ~= "number" and kind ~= "string" and kind ~= "boolean" then
            error("OGP.Players.RegisterData('" .. name .. "'): the default of '" .. field .. "' must be a number, string or boolean", 2)
        end
        fields[field] = default
    end

    Objects.RegisterFacet(Player, name, function(player)
        return setmetatable({}, {
            __index = function(_, field)
                local default = fields[field]
                if default == nil then error("'" .. name .. "' has no saved field '" .. tostring(field) .. "'", 2) end
                return player:GetData(name .. "." .. field, default)
            end,
            __newindex = function(_, field, value)
                local default = fields[field]
                if default == nil then error("'" .. name .. "' has no saved field '" .. tostring(field) .. "'", 2) end
                if type(value) ~= type(default) then
                    error("'" .. name .. "." .. field .. "' must be a " .. type(default) .. ", got " .. type(value), 2)
                end
                player:SetData(name .. "." .. field, value)
            end,
        })
    end)
end

-- Methods of connected players ---------------------------------------------------------------------

local function entityOf(player)
    local ent = rawget(player, "_entity")
    if not IsValid(ent) then
        error(string.format("player %s has disconnected", rawget(player, "id")), 3)
    end
    return ent
end

local function number(value, what)
    if type(value) ~= "number" or value ~= value then error(what .. " must be a number", 3) end
    return value
end

function Player:IsOnline() return IsValid(rawget(self, "_entity")) end
function Player:GetEntity() return entityOf(self) end
function Player:GetName() return entityOf(self):Nick() end
function Player:IsAlive() return entityOf(self):Alive() end
function Player:GetHealth() return entityOf(self):Health() end
function Player:GetArmor() return entityOf(self):Armor() end
function Player:GetPosition() return entityOf(self):GetPos() end
function Player:IsFrozen() return entityOf(self):IsFrozen() end

-- Where the player is looking: the point their eyes hit. With `lift`, that many units above it, which is
-- handy to put something down without burying it in the floor.
function Player:GetAimPosition(lift)
    local hit = entityOf(self):GetEyeTrace().HitPos
    if lift then return hit + Vector(0, 0, lift) end
    return hit
end

function Player:SetHealth(health)
    entityOf(self):SetHealth(math.max(1, math.floor(number(health, "health"))))
end

function Player:Heal()
    local ent = entityOf(self)
    ent:SetHealth(ent:GetMaxHealth())
end

function Player:SetArmor(armor)
    entityOf(self):SetArmor(math.max(0, math.floor(number(armor, "armor"))))
end

function Player:Teleport(position)
    if not isvector(position) then error("Teleport expects a Vector", 2) end
    entityOf(self):SetPos(position)
end

function Player:Kill() entityOf(self):Kill() end
function Player:Respawn() entityOf(self):Spawn() end
function Player:Freeze(frozen) entityOf(self):Freeze(frozen ~= false) end

function Player:Give(weapon)
    if type(weapon) ~= "string" or not string.match(weapon, "^[%w_]+$") then
        error("Give expects a weapon class name", 2)
    end
    entityOf(self):Give(weapon)
end

function Player:StripWeapons() entityOf(self):StripWeapons() end

function Player:GetWeapons()
    local classes = {}
    for _, weapon in ipairs(entityOf(self):GetWeapons()) do classes[#classes + 1] = weapon:GetClass() end
    return classes
end

-- Shows a message in the player's chat.
function Player:Notify(message)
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
        if dirty[id] then
            dirty[id] = nil
            saveData(id)
        end
        dataCache[id] = nil
    end
end)

-- Console ---------------------------------------------------------------------------------------

-- Information about yourself: the only player command available for now.
OGP.Commands.Register("ogp_me", {
    help = "Show information about yourself",
    run = function(ctx)
        if not ctx.ply then ctx.Reply("Run this from a player's console.") return end
        local me = Players.GetByEntity(ctx.ply)
        ctx.Reply("%s (%s)", me:GetName(), me.id)
        ctx.Reply("  health %d, armor %d, %s, %s", me:GetHealth(), me:GetArmor(), me:IsAlive() and "alive" or "dead", me:IsFrozen() and "frozen" or "free")
        ctx.Reply("  position %s", Objects.FormatVector(me:GetPosition()))
        local weapons = me:GetWeapons()
        ctx.Reply("  weapons: %s", #weapons > 0 and table.concat(weapons, ", ") or "none")
    end,
})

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

-- Suspended for now: the world API is tested on a real server through the test addon's keys.
OGP.Commands.Register("ogp_player", {
    help = "Inspect and manage players",
    suspended = true,
    subcommands = {
        list = {
            help = "List the connected players",
            run = function(ctx)
                for _, p in ipairs(Players.GetAll()) do
                    ctx.Reply("%-24s %-20s %3d hp  %s", p:GetName(), p.id, p:GetHealth(), p:IsAlive() and "alive" or "dead")
                end
            end,
        },
        info = {
            help = "Show the details of a player", usage = "<player>",
            run = function(ctx, args)
                local found = targets(ctx, args[1])
                if not found then return end
                local p = found[1]
                ctx.Reply("%s (%s)", p:GetName(), p.id)
                ctx.Reply("  health %d, armor %d, %s, %s", p:GetHealth(), p:GetArmor(), p:IsAlive() and "alive" or "dead", p:IsFrozen() and "frozen" or "free")
                ctx.Reply("  position %s", Objects.FormatVector(p:GetPosition()))
                ctx.Reply("  weapons: %s", #p:GetWeapons() > 0 and table.concat(p:GetWeapons(), ", ") or "none")
            end,
        },
        kill = {
            help = "Kill players", usage = "<player>",
            run = function(ctx, args) eachTarget(ctx, args[1], function(p) p:Kill() ctx.Reply("Killed %s.", p:GetName()) end) end,
        },
        respawn = {
            help = "Respawn players", usage = "<player>",
            run = function(ctx, args) eachTarget(ctx, args[1], function(p) p:Respawn() ctx.Reply("Respawned %s.", p:GetName()) end) end,
        },
        heal = {
            help = "Restore players' health", usage = "<player>",
            run = function(ctx, args) eachTarget(ctx, args[1], function(p) p:Heal() ctx.Reply("Healed %s.", p:GetName()) end) end,
        },
        health = {
            help = "Set players' health", usage = "<player> <amount>",
            run = function(ctx, args)
                local amount = parseNumber(ctx, args[2], "The amount")
                if amount then eachTarget(ctx, args[1], function(p) p:SetHealth(amount) ctx.Reply("%s has %d hp.", p:GetName(), p:GetHealth()) end) end
            end,
        },
        armor = {
            help = "Set players' armor", usage = "<player> <amount>",
            run = function(ctx, args)
                local amount = parseNumber(ctx, args[2], "The amount")
                if amount then eachTarget(ctx, args[1], function(p) p:SetArmor(amount) ctx.Reply("%s has %d armor.", p:GetName(), p:GetArmor()) end) end
            end,
        },
        teleport = {
            help = "Move a player to coordinates or to another player", usage = "<player> <x y z | other player>",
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
                ctx.Reply("Moved %s to %s.", found[1]:GetName(), Objects.FormatVector(destination))
            end,
        },
        freeze = {
            help = "Freeze players in place", usage = "<player>",
            run = function(ctx, args) eachTarget(ctx, args[1], function(p) p:Freeze(true) ctx.Reply("Froze %s.", p:GetName()) end) end,
        },
        unfreeze = {
            help = "Let frozen players move again", usage = "<player>",
            run = function(ctx, args) eachTarget(ctx, args[1], function(p) p:Freeze(false) ctx.Reply("Unfroze %s.", p:GetName()) end) end,
        },
        give = {
            help = "Give a weapon", usage = "<player> <weapon class>",
            run = function(ctx, args)
                if not args[2] then ctx.Reply("Usage: ogp_player give <player> <weapon class>") return end
                eachTarget(ctx, args[1], function(p) p:Give(args[2]) ctx.Reply("Gave %s to %s.", args[2], p:GetName()) end)
            end,
        },
        strip = {
            help = "Remove all weapons", usage = "<player>",
            run = function(ctx, args) eachTarget(ctx, args[1], function(p) p:StripWeapons() ctx.Reply("Stripped %s.", p:GetName()) end) end,
        },
        data = {
            help = "Read or write stored data, even for a player who is not connected", usage = "<player id> <addon.key> [value]",
            run = function(ctx, args)
                local id, key, value = args[1], args[2], args[3]
                if not id or not key then ctx.Reply("Usage: ogp_player data <player id> <addon.key> [value]") return end
                if not string.match(key, DATA_KEY_PATTERN) then ctx.Reply("The key looks like '<addon>.<name>'.") return end

                local record = Players.GetRecord(id)
                if value == nil then
                    record:ReadData(key, function(_, stored) ctx.Reply("%s = %s", key, tostring(stored)) end)
                    return
                end
                if value == "true" or value == "false" then value = value == "true" else value = tonumber(value) or value end
                record:WriteData(key, value, function(ok, err) ctx.Reply(ok and "Saved." or ("Failed: " .. tostring(err))) end)
            end,
        },
    },
})
