-- What OGP Core records by itself (each category is switched on or off in logs.txt). Positions are where it happened: the victim
-- for a death or damage, the shooter for a shot (with where the bullet went, for the trajectory).
--
--   player.connect      a player starts to connect (name, SteamID, address)       player.disconnect   a player leaves
--   player.spawn        a player appears                                         player.death        a player dies (killer, weapon)
--   combat.damage       damage that was taken (attacker, weapon, amount, type)   combat.shot         a bullet fired by a player
--   chat.say            a chat message (team or not)                             spawn.*             what a player spawns from the menu
--   economy.money       the money of a player changes                            job.change          a player changes job
--   admin.rank          a player is given a rank

local Log = OGP.Log

local function category(id, description, on) Log.Category(id, { description = description, enabled = on ~= false }) end

category("player.connect", "A player starts to connect (name, SteamID, address)")
category("player.disconnect", "A player leaves")
category("player.spawn", "A player appears")
category("player.death", "A player dies (killer, weapon)")
category("combat.damage", "Damage that was taken (attacker, weapon, amount, type)")
category("combat.shot", "A bullet fired by a player, with where it went")
category("chat.say", "A chat message")
category("spawn.prop", "A player spawns a prop")
category("spawn.entity", "A player spawns an entity")
category("spawn.npc", "A player spawns an NPC")
category("spawn.vehicle", "A player spawns a vehicle")
category("spawn.weapon", "A player spawns a weapon")
category("spawn.ragdoll", "A player spawns a ragdoll")
category("spawn.effect", "A player spawns an effect")
category("economy.money", "The money of a player changes")
category("job.change", "A player changes job")
category("admin.rank", "A player is given a rank")

local function posOf(ent) return IsValid(ent) and ent.GetPos and ent:GetPos() or nil end

-- A position inside the details: [x, y, z] to a tenth of a unit (plain JSON, small).
local function point(v)
    if not v then return nil end
    return { math.floor(v.x * 10 + 0.5) / 10, math.floor(v.y * 10 + 0.5) / 10, math.floor(v.z * 10 + 0.5) / 10 }
end
Log.Point = point

-- The weapon behind something: the weapon held by a player or an NPC, else the class of the entity.
local function weaponOf(inflictor, attacker)
    if IsValid(inflictor) and inflictor ~= attacker then return inflictor:GetClass() end
    if IsValid(attacker) and attacker.GetActiveWeapon then
        local weapon = attacker:GetActiveWeapon()
        if IsValid(weapon) then return weapon:GetClass() end
    end
    return IsValid(inflictor) and inflictor:GetClass() or nil
end

-- Players ------------------------------------------------------------------------------------------------------------------------

if gameevent and gameevent.Listen then
    gameevent.Listen("player_connect")
    hook.Add("player_connect", "OGP.Log", function(data)
        local id = tonumber(data.bot) == 1 and nil or (util.SteamIDTo64 and util.SteamIDTo64(tostring(data.networkid or "")))
        Log.Write("player.connect", { actor = id ~= "0" and id or nil,
            data = { name = data.name, steamid = data.networkid, address = data.address, bot = tonumber(data.bot) == 1 } })
    end)
end

hook.Add("PlayerDisconnected", "OGP.Log", function(ply)
    Log.Write("player.disconnect", { actor = ply, pos = posOf(ply), data = { name = ply:Nick() } })
end)

hook.Add("PlayerSpawn", "OGP.Log", function(ply)
    Log.Write("player.spawn", { actor = ply, pos = posOf(ply) })
end)

hook.Add("PlayerDeath", "OGP.Log", function(victim, inflictor, attacker)
    local killer = IsValid(attacker) and attacker ~= victim and attacker or nil
    Log.Write("player.death", { actor = killer, target = victim, pos = posOf(victim), data = {
        weapon = weaponOf(inflictor, attacker), suicide = attacker == victim or nil, from = killer and point(posOf(killer)) or nil,
    } })
end)

-- Combat -------------------------------------------------------------------------------------------------------------------------

-- After the damage, so that what was blocked (a god mode, a protection) is not counted.
hook.Add("PostEntityTakeDamage", "OGP.Log", function(ent, dmg, took)
    if not took or not IsValid(ent) or not (ent:IsPlayer() or ent:IsNPC()) then return end
    local attacker = dmg:GetAttacker()
    Log.Write("combat.damage", { actor = IsValid(attacker) and attacker or nil, target = ent, pos = posOf(ent), data = {
        amount = math.floor(dmg:GetDamage() * 100 + 0.5) / 100, type = dmg:GetDamageType(), weapon = weaponOf(dmg:GetInflictor(), attacker),
        from = IsValid(attacker) and attacker ~= ent and point(posOf(attacker)) or nil,
    } })
end)

local MASK = MASK_SHOT or 1174421507

-- A bullet: from where, in which direction, and where it went (the first thing it hits). Nothing is changed in the bullet.
hook.Add("EntityFireBullets", "OGP.Log", function(ent, bullet)
    if not IsValid(ent) or not ent:IsPlayer() or not Log.IsEnabled("combat.shot") then return end
    local src, dir = bullet.Src, bullet.Dir
    if not src or not dir then return end
    local tr = util.TraceLine({ start = src, endpos = src + dir * (bullet.Distance or 56756), filter = ent, mask = MASK })
    local weapon = ent:GetActiveWeapon()
    Log.Write("combat.shot", { actor = ent, target = IsValid(tr.Entity) and tr.Entity or nil, pos = src, data = {
        to = point(tr.HitPos), weapon = IsValid(weapon) and weapon:GetClass() or nil, count = bullet.Num ~= 1 and bullet.Num or nil,
        damage = bullet.Damage ~= 0 and bullet.Damage or nil,
    } })
end)

-- Chat ---------------------------------------------------------------------------------------------------------------------------

-- Nothing is returned: what the chat does with the message is not changed.
hook.Add("PlayerSay", "OGP.Log", function(ply, text, team)
    Log.Write("chat.say", { actor = ply, pos = posOf(ply), data = { text = text, team = team or nil } })
end)

-- Spawning -----------------------------------------------------------------------------------------------------------------------

local function spawned(id, withModel)
    return function(ply, a, b)
        local model, ent = nil, a
        if withModel then model, ent = a, b end
        Log.Write(id, { actor = ply, target = ent, pos = posOf(ent), data = { class = IsValid(ent) and ent:GetClass() or nil,
            model = model or (IsValid(ent) and ent:GetModel() or nil) } })
    end
end

hook.Add("PlayerSpawnedProp", "OGP.Log", spawned("spawn.prop", true))
hook.Add("PlayerSpawnedRagdoll", "OGP.Log", spawned("spawn.ragdoll", true))
hook.Add("PlayerSpawnedEffect", "OGP.Log", spawned("spawn.effect", true))
hook.Add("PlayerSpawnedSENT", "OGP.Log", spawned("spawn.entity"))
hook.Add("PlayerSpawnedNPC", "OGP.Log", spawned("spawn.npc"))
hook.Add("PlayerSpawnedVehicle", "OGP.Log", spawned("spawn.vehicle"))
hook.Add("PlayerSpawnedSWEP", "OGP.Log", spawned("spawn.weapon"))

-- OGP ----------------------------------------------------------------------------------------------------------------------------

hook.Add("OGP.MoneyChanged", "OGP.Log", function(player, delta, balance, reason)
    Log.Write("economy.money", { actor = player.id, data = { delta = delta, balance = balance, reason = reason } })
end)

hook.Add("OGP.JobChanged", "OGP.Log", function(player, old, id, reason)
    Log.Write("job.change", { actor = player.id, data = { from = old, to = id, reason = reason } })
end)

hook.Add("OGP.RankChanged", "OGP.Log", function(player, rank)
    Log.Write("admin.rank", { target = player.id, data = { rank = rank or "everyone" } })
end)
