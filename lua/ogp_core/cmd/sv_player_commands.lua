-- The commands staff use on players, one word each (/goto Bob, /slay @a[rank=!admin]), and the few every player has
-- (/who...). The same command works in the console as ogp_goto. Targets are written with the selectors of cmd/sv_args.lua.
-- What changes a player tells the staff (who did what to whom) unless the command is run with -s.

local Commands = OGP.Commands
local Permissions = OGP.Permissions

local function name(ctx) return ctx.ply and ctx.ply:Nick() or "the console" end

local function plural(list)
    if #list == 1 then return list[1]:GetName() end
    return #list .. " players"
end

-- Runs fn(player) for every target; tells the caller and the staff once. `verb`: "froze" -> "Alice froze Bob".
local function each(ctx, a, verb, fn, suffix)
    local done = 0
    for _, p in ipairs(a.who) do
        if p:IsOnline() then fn(p) done = done + 1 end
    end
    local text = verb .. " " .. plural(a.who) .. (suffix and (" " .. suffix) or "")
    ctx.Reply("You %s.%s", text, a.who.ignored and a.who.ignored > 0 and (" (" .. a.who.ignored .. " out of reach: immunity)") or "")
    if not a.flags.s then Commands.Staff(name(ctx) .. " " .. text .. ".", ctx.ply) end
    return done
end

local function define(id, def)
    def.permission = def.permission or "ogp_core.players"
    def.flags = def.flags or { s = true }
    Commands.Register("ogp_" .. id, def)
end

local WHO = { "who", "players", default = nil }

define("goto", { help = "Go to a player", args = { { "who", "player", immunity = false, self = false } },
    run = function(ctx, a)
        if not ctx.ply then ctx.Reply("The console is nowhere: use /send.") return end
        OGP.Players.GetByEntity(ctx.ply):Teleport(a.who:GetPosition() + Vector(0, 0, 8))
        ctx.Reply("You went to %s.", a.who:GetName())
        if not a.flags.s then Commands.Staff(name(ctx) .. " went to " .. a.who:GetName() .. ".", ctx.ply) end
    end })

define("bring", { help = "Bring players to you", args = { { "who", "players", self = false } },
    run = function(ctx, a)
        if not ctx.ply then ctx.Reply("The console is nowhere: use /send.") return end
        local at = ctx.ply:GetPos() + Vector(0, 0, 8)
        each(ctx, a, "brought", function(p) p:Teleport(at) end)
    end })

define("send", { help = "Send players to a place or to another player", args = { { "who", "players" }, { "to", "position" } },
    run = function(ctx, a) each(ctx, a, "sent", function(p) p:Teleport(a.to) end, "to " .. string.format("%d %d %d", a.to.x, a.to.y, a.to.z)) end })

define("freeze", { help = "Freeze players in place", args = { { "who", "players" } }, run = function(ctx, a) each(ctx, a, "froze", function(p) p:Freeze(true) end) end })
define("unfreeze", { help = "Let frozen players move again", args = { { "who", "players" } }, run = function(ctx, a) each(ctx, a, "unfroze", function(p) p:Freeze(false) end) end })
define("slay", { help = "Kill players", args = { { "who", "players" } }, run = function(ctx, a) each(ctx, a, "slew", function(p) p:Kill() end) end })
define("respawn", { help = "Bring players back to life", args = { { "who", "players" } }, run = function(ctx, a) each(ctx, a, "respawned", function(p) p:Respawn() end) end })
define("heal", { help = "Restore the health of players", args = { { "who", "players" } }, run = function(ctx, a) each(ctx, a, "healed", function(p) p:Heal() end) end })
define("hp", { help = "Set the health of players", args = { { "who", "players" }, { "amount", "int", min = 1, max = 100000 } },
    run = function(ctx, a) each(ctx, a, "set the health of", function(p) p:SetHealth(a.amount) end, "to " .. a.amount) end })
define("armor", { help = "Set the armor of players", args = { { "who", "players" }, { "amount", "int", min = 0, max = 255 } },
    run = function(ctx, a) each(ctx, a, "set the armor of", function(p) p:SetArmor(a.amount) end, "to " .. a.amount) end })
define("strip", { help = "Take every weapon from players", args = { { "who", "players" } }, run = function(ctx, a) each(ctx, a, "stripped", function(p) p:StripWeapons() end) end })
define("giveweapon", { help = "Give a weapon", args = { { "who", "players" }, { "weapon", "weapon" } },
    run = function(ctx, a) each(ctx, a, "gave " .. a.weapon .. " to", function(p) p:Give(a.weapon) end) end })

local function toggler(id, help, apply, read, label)
    define(id, { help = help, args = { { "who", "players", optional = true }, { "on", "bool", optional = true } },
        run = function(ctx, a)
            local targets = a.who
            if not targets then
                if not ctx.ply then ctx.Reply("Name a player.") return end
                targets = { OGP.Players.GetByEntity(ctx.ply) }
            end
            for _, p in ipairs(targets) do
                local ent = p:GetEntity()
                local on = a.on
                if on == nil then on = not read(ent) end
                apply(ent, on)
            end
            ctx.Reply("%s: %s.", label, plural(targets))
            if not a.flags.s then Commands.Staff(name(ctx) .. " toggled " .. label .. " on " .. plural(targets) .. ".", ctx.ply) end
        end })
end
toggler("god", "God mode: no damage", function(e, on) if on then e:GodEnable() else e:GodDisable() end end, function(e) return e:HasGodMode() end, "God mode")
toggler("noclip", "Fly through walls", function(e, on) e:SetMoveType(on and MOVETYPE_NOCLIP or MOVETYPE_WALK) end,
    function(e) return e:GetMoveType() == MOVETYPE_NOCLIP end, "Noclip")

-- Everybody ----------------------------------------------------------------------------------------------------------------------

Commands.Register("ogp_who", {
    help = "Who is connected",
    run = function(ctx)
        local list = OGP.Players.GetAll()
        table.sort(list, function(a, b) return a:GetName() < b:GetName() end)
        ctx.Reply("%d player(s):", #list)
        for _, p in ipairs(list) do
            local rank = Permissions.GetRank(p:GetEntity())
            ctx.Reply("  %-24s %-14s %s", p:GetName(), rank == "everyone" and "" or rank, tostring(p.job and p.job.Get() or ""))
        end
    end })

Commands.Register("ogp_announce", {
    help = "Tell everybody something", permission = "ogp_core.announce", cooldown = 3, flags = {},
    args = { { "message", "text", max = 240 } },
    run = function(ctx, a)
        for _, ply in ipairs(player.GetAll()) do ply:ChatPrint("[Announcement] " .. a.message) end
        ctx.Reply("Announced.")
        OGP.Log.Write("admin.announce", { actor = ctx.ply, data = { message = a.message } })
    end })
OGP.Log.Category("admin.announce", { description = "An announcement to everybody" })
