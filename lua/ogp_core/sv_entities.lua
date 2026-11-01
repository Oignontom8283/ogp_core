OGP.Entities = OGP.Entities or {}
OGP.Props = OGP.Props or {}
OGP.NPCs = OGP.NPCs or {}
local Entities, Props, NPCs = OGP.Entities, OGP.Props, OGP.NPCs

local CLASS_PATTERN = "^[%w_]+$"
local MODEL_PATTERN = "^models/[%w_/%.%-]+%.mdl$"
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

-- Props -------------------------------------------------------------------------------------------

-- Creates a physics prop. Options: freeze, tag, owner.
function Props.Spawn(model, pos, ang, opts)
    opts = opts or {}
    if type(model) ~= "string" or not string.match(string.lower(model), MODEL_PATTERN) then
        return nil, "invalid model path (expected models/....mdl)"
    end
    model = string.lower(model)
    if not util.IsValidModel(model) then return nil, "unknown model '" .. model .. "'" end
    util.PrecacheModel(model)

    local ent, err = Entities.Spawn("prop_physics", pos, ang, { model = model, tag = opts.tag, owner = opts.owner })
    if not ent then return nil, err end
    if opts.freeze then Props.Freeze(ent, true) end
    return ent
end

-- Freezes a prop in place, or lets it move again.
function Props.Freeze(ent, frozen)
    if not isThing(ent) or ent:GetClass() ~= "prop_physics" then return false end
    local phys = ent:GetPhysicsObject()
    if not IsValid(phys) then return false end
    phys:EnableMotion(frozen == false)
    if frozen == false then phys:Wake() end
    return true
end

function Props.Find(filter)
    local copy = {}
    for k, v in pairs(filter or {}) do copy[k] = v end
    copy.class = "prop_physics"
    return Entities.Find(copy)
end

function Props.Clear(filter)
    local removed = 0
    for _, ent in ipairs(Props.Find(filter)) do
        if Entities.Remove(ent) then removed = removed + 1 end
    end
    return removed
end

-- NPCs --------------------------------------------------------------------------------------------

-- Creates an NPC. Options: health, weapon, tag, owner.
function NPCs.Spawn(class, pos, ang, opts)
    opts = opts or {}
    if type(class) ~= "string" or not string.match(class, "^npc_[%w_]+$") then
        return nil, "NPC classes start with npc_"
    end
    local ent, err = Entities.Spawn(class, pos, ang, { tag = opts.tag, owner = opts.owner })
    if not ent then return nil, err end

    if opts.health then
        ent:SetMaxHealth(opts.health)
        ent:SetHealth(opts.health)
    end
    if opts.weapon then ent:Give(opts.weapon) end
    return ent
end

function NPCs.Find(filter)
    local copy = {}
    for k, v in pairs(filter or {}) do copy[k] = v end
    copy.npc = true
    return Entities.Find(copy)
end

function NPCs.Clear(filter)
    local removed = 0
    for _, ent in ipairs(NPCs.Find(filter)) do
        if Entities.Remove(ent) then removed = removed + 1 end
    end
    return removed
end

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
Entities.ResolvePosition = position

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

OGP.Commands.Register("ogp_prop", {
    help = "Spawn and manage props",
    subcommands = {
        spawn = {
            help = "Create a prop", usage = "<model> [freeze] [x y z]", perm = "ogp.entity.spawn",
            run = function(ctx, args)
                if not args[1] then ctx.Reply("Usage: ogp_prop spawn <model> [freeze] [x y z]") return end
                local freeze = args[2] == "freeze"
                local pos = position(ctx, args, freeze and 3 or 2)
                if not pos then return end
                local ent, err = Props.Spawn(args[1], pos, nil, { freeze = freeze, tag = "console", owner = owner(ctx) })
                ctx.Reply(ent and "Created %s." or "Could not create it: %s", ent and describeLine(ent) or err)
            end,
        },
        list = {
            help = "List props", perm = "ogp.entity.list",
            run = function(ctx) listInto(ctx, Props.Find()) end,
        },
        freeze = {
            help = "Freeze a prop", usage = "<index>", perm = "ogp.entity.spawn",
            run = function(ctx, args)
                local ent = entityArg(ctx, args)
                if ent then ctx.Reply(Props.Freeze(ent, true) and "Frozen." or "That is not a prop.") end
            end,
        },
        unfreeze = {
            help = "Let a prop move again", usage = "<index>", perm = "ogp.entity.spawn",
            run = function(ctx, args)
                local ent = entityArg(ctx, args)
                if ent then ctx.Reply(Props.Freeze(ent, false) and "Unfrozen." or "That is not a prop.") end
            end,
        },
        remove = {
            help = "Remove a prop", usage = "<index>", perm = "ogp.entity.remove",
            run = function(ctx, args)
                local ent = entityArg(ctx, args)
                if not ent then return end
                if ent:GetClass() ~= "prop_physics" then ctx.Reply("That is not a prop.") return end
                Entities.Remove(ent)
                ctx.Reply("Removed.")
            end,
        },
        clear = {
            help = "Remove every prop created through OGP", perm = "ogp.entity.remove",
            run = function(ctx) ctx.Reply("Removed %d props.", Props.Clear({ spawned = true })) end,
        },
    },
})

OGP.Commands.Register("ogp_npc", {
    help = "Spawn and manage NPCs",
    subcommands = {
        spawn = {
            help = "Create an NPC", usage = "<class> [health] [x y z]", perm = "ogp.entity.spawn",
            run = function(ctx, args)
                if not args[1] then ctx.Reply("Usage: ogp_npc spawn <class> [health] [x y z]") return end
                -- Three numbers after the class are coordinates; one, or four, start with the health.
                local extra = #args - 1
                local health = (extra == 1 or extra >= 4) and tonumber(args[2]) or nil
                local pos = position(ctx, args, health and 3 or 2)
                if not pos then return end
                local ent, err = NPCs.Spawn(args[1], pos, nil, { health = health, tag = "console", owner = owner(ctx) })
                ctx.Reply(ent and "Created %s." or "Could not create it: %s", ent and describeLine(ent) or err)
            end,
        },
        list = {
            help = "List NPCs", perm = "ogp.entity.list",
            run = function(ctx) listInto(ctx, NPCs.Find()) end,
        },
        remove = {
            help = "Remove an NPC", usage = "<index>", perm = "ogp.entity.remove",
            run = function(ctx, args)
                local ent = entityArg(ctx, args)
                if not ent then return end
                if not ent:IsNPC() then ctx.Reply("That is not an NPC.") return end
                Entities.Remove(ent)
                ctx.Reply("Removed.")
            end,
        },
        clear = {
            help = "Remove every NPC created through OGP", perm = "ogp.entity.remove",
            run = function(ctx) ctx.Reply("Removed %d NPCs.", NPCs.Clear({ spawned = true })) end,
        },
    },
})
