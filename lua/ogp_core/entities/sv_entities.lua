OGP.Entities = OGP.Entities or {}
local Entities = OGP.Entities
local Objects = OGP.Objects

-- An Entity is an object wrapping a GMod entity that is not a player: a prop, an NPC, anything.
-- Prop and NPC extend it. Addons extend it with sections and properties:
--   OGP.Entity:RegisterFacet("ownership", function(entity) return {...} end)
--   entity:SetProperty("my_addon.price", 10)
local Entity = OGP.Entity or Objects.NewClass("Entity", OGP.Object)
OGP.Entity = Entity

local CLASS_PATTERN = "^[%w_]+$"
local MAX_LIST = 100

-- Entity:Remove() only takes effect at the end of the tick: until then the engine still reports the
-- entity as valid, but IsMarkedForDeletion is true. OGP treats such an entity as already gone.
local function isGone(raw)
    return not IsValid(raw) or raw:IsMarkedForDeletion()
end

-- True for an entity that still exists and is neither a player nor the world.
local function isThing(raw)
    return not isGone(raw) and not raw:IsPlayer() and not raw:IsWorld()
end

local function rawOf(entity)
    local raw = rawget(entity, "_entity")
    if isGone(raw) then
        error(string.format("entity #%s has been removed", tostring(rawget(entity, "id"))), 3)
    end
    return raw
end

-- Methods ----------------------------------------------------------------------------------------

function Entity:IsValid() return not isGone(rawget(self, "_entity")) end
function Entity:GetEntity() return rawOf(self) end
function Entity:GetIndex() return self.id end
function Entity:GetClass() return rawOf(self):GetClass() end
function Entity:GetModel() return rawOf(self):GetModel() or "" end
function Entity:GetPosition() return rawOf(self):GetPos() end
function Entity:GetAngles() return rawOf(self):GetAngles() end
function Entity:GetHealth() return rawOf(self):Health() end

function Entity:SetPosition(position)
    if not isvector(position) then error("SetPosition expects a Vector", 2) end
    rawOf(self):SetPos(position)
end

function Entity:SetAngles(angles)
    if not isangle(angles) then error("SetAngles expects an Angle", 2) end
    rawOf(self):SetAngles(angles)
end

function Entity:SetHealth(health)
    if type(health) ~= "number" or health ~= health then error("health must be a number", 2) end
    rawOf(self):SetHealth(math.max(0, math.floor(health)))
end

-- The tag given when OGP created the entity (it names the creator), or nil.
function Entity:GetTag() return rawOf(self).OGPTag end
function Entity:IsSpawnedByOGP() return rawOf(self).OGPSpawned == true end

-- The id of the player who owns it, and that player if connected.
function Entity:GetOwnerId() return rawOf(self).OGPOwnerId end
function Entity:GetOwner()
    local id = rawOf(self).OGPOwnerId
    return id and OGP.Players.Get(id) or nil
end

function Entity:Remove()
    local raw = rawOf(self)
    raw.OGPObject = nil
    raw:Remove()
end

-- A plain table describing the entity.
function Entity:Describe()
    local raw = rawOf(self)
    return {
        index = self.id,
        class = raw:GetClass(),
        model = raw:GetModel() or "",
        position = raw:GetPos(),
        health = raw:Health(),
        spawnedByOGP = raw.OGPSpawned == true,
        tag = raw.OGPTag,
        owner = raw.OGPOwnerId,
    }
end

-- Wrapping and finding ---------------------------------------------------------------------------

-- The OGP object for a GMod entity: a Player, a Prop, an NPC or an Entity, always the same object for
-- the same entity. Returns nil for invalid entities and the world.
function Entities.Wrap(raw)
    if isGone(raw) or raw:IsWorld() then return nil end
    if raw:IsPlayer() then return OGP.Players.GetByEntity(raw) end

    local existing = raw.OGPObject
    if existing and rawget(existing, "_entity") == raw then return existing end

    local class = Entity
    if raw:GetClass() == "prop_physics" and OGP.Prop then class = OGP.Prop
    elseif raw:IsNPC() and OGP.NPC then class = OGP.NPC end

    local object = class:New({ id = raw:EntIndex(), _entity = raw })
    raw.OGPObject = object
    return object
end

-- Creates an entity.
--   local ent, err = OGP.Entities.Spawn("item_healthkit", Vector(0, 0, 0), Angle(0, 0, 0), {
--       tag = "my_addon",   -- names the creator, for Find and Clear
--       owner = player,     -- optional, a connected Player
--       model = "models/...",
--   })
-- Returns the object (an Entity, or a Prop / NPC for those classes), or nil and a message.
function Entities.Spawn(class, pos, ang, opts)
    opts = opts or {}
    if type(class) ~= "string" or not string.match(class, CLASS_PATTERN) then
        return nil, "invalid entity class"
    end
    if not isvector(pos) then return nil, "the position must be a Vector" end
    if ang ~= nil and not isangle(ang) then return nil, "the angles must be an Angle" end

    local raw = ents.Create(class)
    if not IsValid(raw) then return nil, "unknown entity class '" .. class .. "'" end

    raw:SetPos(pos)
    raw:SetAngles(ang or Angle(0, 0, 0))
    if opts.model then raw:SetModel(opts.model) end
    raw:Spawn()
    raw:Activate()

    raw.OGPSpawned = true
    raw.OGPTag = opts.tag
    if opts.owner and OGP.Ownership then OGP.Ownership.Set(raw, opts.owner) end
    return Entities.Wrap(raw)
end

-- The entity with this index, or nil. Never a player or the world.
function Entities.Get(index)
    local raw = _G.Entity(index) -- the engine's function: the local `Entity` above is OGP's class
    return isThing(raw) and Entities.Wrap(raw) or nil
end

-- Entities matching a filter (all fields optional), as a list of objects:
--   class   exact class name; a trailing * matches a prefix ("npc_*")
--   spawned only entities created through OGP
--   tag     only entities created with this tag
--   owner   only entities owned by this Player
--   near    { pos = Vector, radius = number }
--   npc     only NPCs
--   limit   at most this many
function Entities.Find(filter)
    filter = filter or {}
    local found = {}
    local class, prefix = filter.class, nil
    if class and string.sub(class, -1) == "*" then
        prefix = string.sub(class, 1, -2)
        class = nil
    end

    for _, raw in ipairs(ents.GetAll()) do
        if isThing(raw)
            and (not class or raw:GetClass() == class)
            and (not prefix or string.sub(raw:GetClass(), 1, #prefix) == prefix)
            and (not filter.spawned or raw.OGPSpawned)
            and (not filter.tag or raw.OGPTag == filter.tag)
            and (not filter.owner or raw.OGPOwnerId == filter.owner.id)
            and (not filter.npc or raw:IsNPC())
            and (not filter.near or raw:GetPos():Distance(filter.near.pos) <= filter.near.radius)
        then
            found[#found + 1] = Entities.Wrap(raw)
            if filter.limit and #found >= filter.limit then break end
        end
    end
    return found
end

function Entities.Count(filter)
    local copy = {}
    for k, v in pairs(filter or {}) do copy[k] = v end
    copy.limit = nil
    return #Entities.Find(copy)
end

-- Removes every entity matching the filter and returns how many were removed.
function Entities.Clear(filter)
    local removed = 0
    for _, entity in ipairs(Entities.Find(filter)) do
        entity:Remove()
        removed = removed + 1
    end
    return removed
end

-- Console (suspended for now) ----------------------------------------------------------------------

local function describeLine(entity)
    local d = entity:Describe()
    return string.format("#%-5d %-22s %s%s", d.index, d.class, Objects.FormatVector(d.position), d.spawnedByOGP and "  [OGP]" or "")
end

local function listInto(ctx, list)
    for i, entity in ipairs(list) do
        if i > MAX_LIST then ctx.Reply("... and %d more.", #list - MAX_LIST) break end
        ctx.Reply("%s", describeLine(entity))
    end
    ctx.Reply("%d found.", #list)
end

-- Where to spawn: three coordinates from the arguments, else where the caller is looking.
local function position(ctx, args, first)
    if args[first] then
        local x, y, z = tonumber(args[first]), tonumber(args[first + 1]), tonumber(args[first + 2])
        if not (x and y and z) then ctx.Reply("Coordinates must be three numbers.") return nil end
        return Vector(x, y, z)
    end
    if not ctx.ply then ctx.Reply("From the server console, give coordinates: x y z.") return nil end
    return ctx.ply:GetEyeTrace().HitPos + Vector(0, 0, 16)
end

local function entityArg(ctx, args)
    local index = tonumber(args[1])
    if not index then ctx.Reply("Give an entity index (see 'list').") return nil end
    local entity = Entities.Get(index)
    if not entity then ctx.Reply("No entity with index %d.", index) end
    return entity
end

local function owner(ctx)
    return ctx.ply and OGP.Players.GetByEntity(ctx.ply) or nil
end

-- Shared with the prop and NPC commands.
Entities._console = {
    describeLine = describeLine, listInto = listInto, position = position, entityArg = entityArg, owner = owner,
}

OGP.Commands.Register("ogp_entity", {
    help = "List, inspect, spawn and remove entities",
    permission = "ogp_core.world",
    subcommands = {
        list = {
            help = "List entities", usage = "[class | npc_*] [spawned]",
            run = function(ctx, args)
                listInto(ctx, Entities.Find({ class = args[1] ~= "spawned" and args[1] or nil, spawned = args[1] == "spawned" or args[2] == "spawned" }))
            end,
        },
        count = {
            help = "Count entities", usage = "[class]",
            run = function(ctx, args) ctx.Reply("%d entities.", Entities.Count({ class = args[1] })) end,
        },
        info = {
            help = "Describe one entity", usage = "<index>",
            run = function(ctx, args)
                local entity = entityArg(ctx, args)
                if not entity then return end
                local d = entity:Describe()
                ctx.Reply("#%d %s", d.index, d.class)
                ctx.Reply("  model %s", d.model ~= "" and d.model or "-")
                ctx.Reply("  position %s, health %d", Objects.FormatVector(d.position), d.health)
                ctx.Reply("  created through OGP: %s%s", d.spawnedByOGP and "yes" or "no", d.tag and (" (tag " .. d.tag .. ")") or "")
            end,
        },
        spawn = {
            help = "Create an entity of any class", usage = "<class> [x y z]",
            run = function(ctx, args)
                if not args[1] then ctx.Reply("Usage: ogp_entity spawn <class> [x y z]") return end
                local pos = position(ctx, args, 2)
                if not pos then return end
                local entity, err = Entities.Spawn(args[1], pos, nil, { tag = "console", owner = owner(ctx) })
                ctx.Reply(entity and "Created %s." or "Could not create it: %s", entity and describeLine(entity) or err)
            end,
        },
        remove = {
            help = "Remove an entity", usage = "<index>",
            run = function(ctx, args)
                local entity = entityArg(ctx, args)
                if entity then entity:Remove() ctx.Reply("Removed.") end
            end,
        },
        clear = {
            help = "Remove every entity created through OGP", usage = "[tag]",
            run = function(ctx, args) ctx.Reply("Removed %d entities.", Entities.Clear({ spawned = true, tag = args[1] })) end,
        },
    },
})
