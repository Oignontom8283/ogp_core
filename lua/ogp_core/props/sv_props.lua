OGP.Props = OGP.Props or {}
local Props, Entities = OGP.Props, OGP.Entities
local Objects = OGP.Objects

-- A Prop is an Entity that is a physics prop. Extend it like any class:
--   OGP.Prop:RegisterFacet("shop", function(prop) return {...} end)
local Prop = OGP.Prop or Objects.NewClass("Prop", OGP.Entity)
OGP.Prop = Prop

local MODEL_PATTERN = "^models/[%w_/%.%-]+%.mdl$"

local function checkModel(model)
    if type(model) ~= "string" or not string.match(string.lower(model), MODEL_PATTERN) then
        return nil, "invalid model path (expected models/....mdl)"
    end
    model = string.lower(model)
    if not util.IsValidModel(model) then return nil, "unknown model '" .. model .. "'" end
    return model
end

-- Freezes the prop in place, or lets it move again. Returns false if it has no physics.
function Prop:Freeze(frozen)
    local phys = self:GetEntity():GetPhysicsObject()
    if not IsValid(phys) then return false end
    phys:EnableMotion(frozen == false)
    if frozen == false then phys:Wake() end
    return true
end

function Prop:Unfreeze() return self:Freeze(false) end

function Prop:IsFrozen()
    local phys = self:GetEntity():GetPhysicsObject()
    return IsValid(phys) and not phys:IsMotionEnabled()
end

-- Changes the model. Returns true, or false and a message.
function Prop:SetModel(model)
    local checked, err = checkModel(model)
    if not checked then return false, err end
    util.PrecacheModel(checked)
    self:GetEntity():SetModel(checked)
    return true
end

-- Creates a physics prop and returns it as a Prop, or nil and a message. Options: freeze, tag, owner.
function Props.Spawn(model, pos, ang, opts)
    opts = opts or {}
    local checked, err = checkModel(model)
    if not checked then return nil, err end
    util.PrecacheModel(checked)

    local prop, spawnErr = Entities.Spawn("prop_physics", pos, ang, { model = checked, tag = opts.tag, owner = opts.owner })
    if not prop then return nil, spawnErr end
    if opts.freeze then prop:Freeze() end
    return prop
end

function Props.Find(filter)
    local copy = {}
    for k, v in pairs(filter or {}) do copy[k] = v end
    copy.class = "prop_physics"
    return Entities.Find(copy)
end

-- Removes every prop matching the filter and returns how many.
function Props.Clear(filter)
    local removed = 0
    for _, prop in ipairs(Props.Find(filter)) do
        prop:Remove()
        removed = removed + 1
    end
    return removed
end

-- Console (suspended for now) ----------------------------------------------------------------------

local C = OGP.Entities._console

OGP.Commands.Register("ogp_prop", {
    help = "Spawn and manage props",
    permission = "ogp_core.world",
    subcommands = {
        spawn = {
            help = "Create a prop", usage = "<model> [freeze] [x y z]",
            run = function(ctx, args)
                if not args[1] then ctx.Reply("Usage: ogp_prop spawn <model> [freeze] [x y z]") return end
                local freeze = args[2] == "freeze"
                local pos = C.position(ctx, args, freeze and 3 or 2)
                if not pos then return end
                local prop, err = Props.Spawn(args[1], pos, nil, { freeze = freeze, tag = "console", owner = C.owner(ctx) })
                ctx.Reply(prop and "Created %s." or "Could not create it: %s", prop and C.describeLine(prop) or err)
            end,
        },
        list = {
            help = "List props",
            run = function(ctx) C.listInto(ctx, Props.Find()) end,
        },
        freeze = {
            help = "Freeze a prop", usage = "<index>",
            run = function(ctx, args)
                local entity = C.entityArg(ctx, args)
                if not entity then return end
                ctx.Reply(entity:IsA(Prop) and entity:Freeze() and "Frozen." or "That is not a prop.")
            end,
        },
        unfreeze = {
            help = "Let a prop move again", usage = "<index>",
            run = function(ctx, args)
                local entity = C.entityArg(ctx, args)
                if not entity then return end
                ctx.Reply(entity:IsA(Prop) and entity:Unfreeze() and "Unfrozen." or "That is not a prop.")
            end,
        },
        remove = {
            help = "Remove a prop", usage = "<index>",
            run = function(ctx, args)
                local entity = C.entityArg(ctx, args)
                if not entity then return end
                if not entity:IsA(Prop) then ctx.Reply("That is not a prop.") return end
                entity:Remove()
                ctx.Reply("Removed.")
            end,
        },
        clear = {
            help = "Remove every prop created through OGP",
            run = function(ctx) ctx.Reply("Removed %d props.", Props.Clear({ spawned = true })) end,
        },
    },
})
