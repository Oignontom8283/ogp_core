OGP.Entities = OGP.Entities or {}
local Entities = OGP.Entities

local CLASS_PATTERN = "^[%w_]+$"
local MAX_LIST = 100

-- Entities ----------------------------------------------------------------------------------------

local function isThing(ent)
    return IsValid(ent) and not ent:IsPlayer() and not ent:IsWorld()
end

-- Creates an entity.
--   OGP.Entities.Spawn("prop_physics", pos, ang, { model = "...", tag = "my_addon", owner = player })
-- `tag` names whoever created it so it can be listed and removed later; `owner` is a connected Player.
-- Returns the entity, or nil and a message.
function Entities.Spawn(class, pos, ang, opts)
    opts = opts or {}
    if type(class) ~= "string" or not string.match(class, CLASS_PATTERN) then
        return nil, "invalid entity class"
    end
    if not isvector(pos) then return nil, "the position must be a Vector" end
    if ang ~= nil and not isangle(ang) then return nil, "the angles must be an Angle" end

    local ent = ents.Create(class)
    if not IsValid(ent) then return nil, "unknown entity class '" .. class .. "'" end

    ent:SetPos(pos)
    ent:SetAngles(ang or Angle(0, 0, 0))
    if opts.model then ent:SetModel(opts.model) end
    ent:Spawn()
    ent:Activate()

    ent.OGPSpawned = true
    ent.OGPTag = opts.tag
    ent.OGPOwnerId = opts.owner and opts.owner.id or nil
    return ent
end

function Entities.Remove(ent)
    if not isThing(ent) then return false end
    ent:Remove()
    return true
end

-- The entity with this index, or nil. Players and the world are never returned.
function Entities.Get(index)
    local ent = Entity(index)
    return isThing(ent) and ent or nil
end

-- Entities matching a filter (all fields optional):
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

    for _, ent in ipairs(ents.GetAll()) do
        if isThing(ent)
            and (not class or ent:GetClass() == class)
            and (not prefix or string.sub(ent:GetClass(), 1, #prefix) == prefix)
            and (not filter.spawned or ent.OGPSpawned)
            and (not filter.tag or ent.OGPTag == filter.tag)
            and (not filter.owner or ent.OGPOwnerId == filter.owner.id)
            and (not filter.npc or ent:IsNPC())
            and (not filter.near or ent:GetPos():Distance(filter.near.pos) <= filter.near.radius)
        then
            found[#found + 1] = ent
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
    for _, ent in ipairs(Entities.Find(filter)) do
        if Entities.Remove(ent) then removed = removed + 1 end
    end
    return removed
end

-- A plain table describing an entity.
function Entities.Describe(ent)
    if not isThing(ent) then return nil end
    return {
        index = ent:EntIndex(),
        class = ent:GetClass(),
        model = ent:GetModel() or "",
        position = ent:GetPos(),
        health = ent:Health(),
        spawnedByOGP = ent.OGPSpawned == true,
        tag = ent.OGPTag,
        owner = ent.OGPOwnerId,
    }
end

-- True for a valid entity that is neither a player nor the world.
Entities.IsEntity = isThing

-- Console -----------------------------------------------------------------------------------------

local P = OGP.Permissions
P.Register("ogp.entity.list", { description = "List and inspect entities", default = "admin" })
P.Register("ogp.entity.spawn", { description = "Spawn entities, props and NPCs", default = "admin" })
P.Register("ogp.entity.remove", { description = "Remove entities", default = "admin" })
P.Register("ogp.entity.spawn_any", { description = "Spawn any entity class", default = "superadmin" })

local function describeLine(ent)
    local d = Entities.Describe(ent)
    return string.format("#%-5d %-22s %s%s", d.index, d.class, tostring(d.position), d.spawnedByOGP and "  [OGP]" or "")
end

local function listInto(ctx, list)
    for i, ent in ipairs(list) do
        if i > MAX_LIST then ctx.Reply("... and %d more.", #list - MAX_LIST) break end
        ctx.Reply("%s", describeLine(ent))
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
    local ent = Entities.Get(index)
    if not ent then ctx.Reply("No entity with index %d.", index) end
    return ent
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
    subcommands = {
        list = {
            help = "List entities", usage = "[class | npc_*] [spawned]", perm = "ogp.entity.list",
            run = function(ctx, args)
                listInto(ctx, Entities.Find({ class = args[1] ~= "spawned" and args[1] or nil, spawned = args[1] == "spawned" or args[2] == "spawned" }))
            end,
        },
        count = {
            help = "Count entities", usage = "[class]", perm = "ogp.entity.list",
            run = function(ctx, args) ctx.Reply("%d entities.", Entities.Count({ class = args[1] })) end,
        },
        info = {
            help = "Describe one entity", usage = "<index>", perm = "ogp.entity.list",
            run = function(ctx, args)
                local ent = entityArg(ctx, args)
                if not ent then return end
                local d = Entities.Describe(ent)
                ctx.Reply("#%d %s", d.index, d.class)
                ctx.Reply("  model %s", d.model ~= "" and d.model or "-")
                ctx.Reply("  position %s, health %d", tostring(d.position), d.health)
                ctx.Reply("  created through OGP: %s%s", d.spawnedByOGP and "yes" or "no", d.tag and (" (tag " .. d.tag .. ")") or "")
            end,
        },
        spawn = {
            help = "Create an entity of any class", usage = "<class> [x y z]", perm = "ogp.entity.spawn_any",
            run = function(ctx, args)
                if not args[1] then ctx.Reply("Usage: ogp_entity spawn <class> [x y z]") return end
                local pos = position(ctx, args, 2)
                if not pos then return end
                local ent, err = Entities.Spawn(args[1], pos, nil, { tag = "console", owner = owner(ctx) })
                ctx.Reply(ent and "Created %s." or "Could not create it: %s", ent and describeLine(ent) or err)
            end,
        },
        remove = {
            help = "Remove an entity", usage = "<index>", perm = "ogp.entity.remove",
            run = function(ctx, args)
                local ent = entityArg(ctx, args)
                if ent then Entities.Remove(ent) ctx.Reply("Removed.") end
            end,
        },
        clear = {
            help = "Remove every entity created through OGP", usage = "[tag]", perm = "ogp.entity.remove",
            run = function(ctx, args) ctx.Reply("Removed %d entities.", Entities.Clear({ spawned = true, tag = args[1] })) end,
        },
    },
})
