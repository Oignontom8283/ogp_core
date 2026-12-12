OGP.NPCs = OGP.NPCs or {}
local NPCs, Entities = OGP.NPCs, OGP.Entities
local Objects = OGP.Objects

-- An NPC is an Entity that is a non-player character. Extend it like any class:
--   OGP.NPC:RegisterFacet("mood", function(npc) return {...} end)
local NPC = OGP.NPC or Objects.NewClass("NPC", OGP.Entity)
OGP.NPC = NPC

function NPC:GetMaxHealth() return self:GetEntity():GetMaxHealth() end

-- Sets the health and the maximum health together.
function NPC:SetMaxHealth(health)
    if type(health) ~= "number" or health ~= health or health < 1 then error("health must be a positive number", 2) end
    local raw = self:GetEntity()
    raw:SetMaxHealth(math.floor(health))
    raw:SetHealth(math.floor(health))
end

function NPC:Give(weapon)
    if type(weapon) ~= "string" or not string.match(weapon, "^[%w_]+$") then
        error("Give expects a weapon class name", 2)
    end
    self:GetEntity():Give(weapon)
end

-- Creates an NPC and returns it as an NPC, or nil and a message. Options: health, weapon, tag, owner.
function NPCs.Spawn(class, pos, ang, opts)
    opts = opts or {}
    if type(class) ~= "string" or not string.match(class, "^npc_[%w_]+$") then
        return nil, "NPC classes start with npc_"
    end
    local npc, err = Entities.Spawn(class, pos, ang, { tag = opts.tag, owner = opts.owner })
    if not npc then return nil, err end

    if opts.health then npc:SetMaxHealth(opts.health) end
    if opts.weapon then npc:Give(opts.weapon) end
    return npc
end

function NPCs.Find(filter)
    local copy = {}
    for k, v in pairs(filter or {}) do copy[k] = v end
    copy.npc = true
    return Entities.Find(copy)
end

-- Removes every NPC matching the filter and returns how many.
function NPCs.Clear(filter)
    local removed = 0
    for _, npc in ipairs(NPCs.Find(filter)) do
        npc:Remove()
        removed = removed + 1
    end
    return removed
end

-- Console (suspended for now) ----------------------------------------------------------------------

local C = OGP.Entities._console

OGP.Commands.Register("ogp_npc", {
    help = "Spawn and manage NPCs",
    permission = "ogp_core.world",
    subcommands = {
        spawn = {
            help = "Create an NPC", usage = "<class> [health] [x y z]",
            run = function(ctx, args)
                if not args[1] then ctx.Reply("Usage: ogp_npc spawn <class> [health] [x y z]") return end
                -- Three numbers after the class are coordinates; one, or four, start with the health.
                local extra = #args - 1
                local health = (extra == 1 or extra >= 4) and tonumber(args[2]) or nil
                local pos = C.position(ctx, args, health and 3 or 2)
                if not pos then return end
                local npc, err = NPCs.Spawn(args[1], pos, nil, { health = health, tag = "console", owner = C.owner(ctx) })
                ctx.Reply(npc and "Created %s." or "Could not create it: %s", npc and C.describeLine(npc) or err)
            end,
        },
        list = {
            help = "List NPCs",
            run = function(ctx) C.listInto(ctx, NPCs.Find()) end,
        },
        remove = {
            help = "Remove an NPC", usage = "<index>",
            run = function(ctx, args)
                local entity = C.entityArg(ctx, args)
                if not entity then return end
                if not entity:IsA(NPC) then ctx.Reply("That is not an NPC.") return end
                entity:Remove()
                ctx.Reply("Removed.")
            end,
        },
        clear = {
            help = "Remove every NPC created through OGP",
            run = function(ctx) ctx.Reply("Removed %d NPCs.", NPCs.Clear({ spawned = true })) end,
        },
    },
})
