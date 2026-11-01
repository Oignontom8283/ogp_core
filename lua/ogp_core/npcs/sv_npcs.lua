OGP.NPCs = OGP.NPCs or {}
local NPCs, Entities = OGP.NPCs, OGP.Entities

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

local C = OGP.Entities._console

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
                local pos = C.position(ctx, args, health and 3 or 2)
                if not pos then return end
                local ent, err = NPCs.Spawn(args[1], pos, nil, { health = health, tag = "console", owner = C.owner(ctx) })
                ctx.Reply(ent and "Created %s." or "Could not create it: %s", ent and C.describeLine(ent) or err)
            end,
        },
        list = {
            help = "List NPCs", perm = "ogp.entity.list",
            run = function(ctx) C.listInto(ctx, NPCs.Find()) end,
        },
        remove = {
            help = "Remove an NPC", usage = "<index>", perm = "ogp.entity.remove",
            run = function(ctx, args)
                local ent = C.entityArg(ctx, args)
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
