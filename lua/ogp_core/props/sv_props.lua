OGP.Props = OGP.Props or {}
local Props, Entities = OGP.Props, OGP.Entities

local MODEL_PATTERN = "^models/[%w_/%.%-]+%.mdl$"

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
    if not Entities.IsEntity(ent) or ent:GetClass() ~= "prop_physics" then return false end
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

local C = OGP.Entities._console

OGP.Commands.Register("ogp_prop", {
    help = "Spawn and manage props",
    subcommands = {
        spawn = {
            help = "Create a prop", usage = "<model> [freeze] [x y z]", perm = "ogp.entity.spawn",
            run = function(ctx, args)
                if not args[1] then ctx.Reply("Usage: ogp_prop spawn <model> [freeze] [x y z]") return end
                local freeze = args[2] == "freeze"
                local pos = C.position(ctx, args, freeze and 3 or 2)
                if not pos then return end
                local ent, err = Props.Spawn(args[1], pos, nil, { freeze = freeze, tag = "console", owner = C.owner(ctx) })
                ctx.Reply(ent and "Created %s." or "Could not create it: %s", ent and C.describeLine(ent) or err)
            end,
        },
        list = {
            help = "List props", perm = "ogp.entity.list",
            run = function(ctx) C.listInto(ctx, Props.Find()) end,
        },
        freeze = {
            help = "Freeze a prop", usage = "<index>", perm = "ogp.entity.spawn",
            run = function(ctx, args)
                local ent = C.entityArg(ctx, args)
                if ent then ctx.Reply(Props.Freeze(ent, true) and "Frozen." or "That is not a prop.") end
            end,
        },
        unfreeze = {
            help = "Let a prop move again", usage = "<index>", perm = "ogp.entity.spawn",
            run = function(ctx, args)
                local ent = C.entityArg(ctx, args)
                if ent then ctx.Reply(Props.Freeze(ent, false) and "Unfrozen." or "That is not a prop.") end
            end,
        },
        remove = {
            help = "Remove a prop", usage = "<index>", perm = "ogp.entity.remove",
            run = function(ctx, args)
                local ent = C.entityArg(ctx, args)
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
