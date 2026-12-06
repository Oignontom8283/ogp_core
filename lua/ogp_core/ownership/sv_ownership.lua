-- Ownership on the server: who owns what, set when a player spawns something, changed by addons.
--   OGP.Ownership.Set(ent, owner)            -- owner: a Player, a player entity, an id, or nil (nobody); the co-owners are cleared
--   OGP.Ownership.AddCoOwner(ent, who)       -- who: a Player, a player entity or an id
--   OGP.Ownership.RemoveCoOwner(ent, who)
--   OGP.Ownership.GetOwned(id)              -- the entities a player owns (connected or not)
--   OGP.Ownership.CanTouch(ply, ent, action) -- may ply act on ent ("physgun", "tool", "use"...)?
-- Hooks: OGP.OwnerChanged(ent, oldId, newId)
--        OGP.CanTouch(ply, ent, action, detail) -> true / false to decide instead of the default rule, which is: an entity nobody owns,
--        its owner, its co-owners, and whoever has the right ogp_core.touch_anything.
-- What is spawned from the spawn menu belongs to whoever spawned it. When another prop protection gives CPPI (FPP), it is told too.

local Ownership = OGP.Ownership

OGP.Permissions.Register("ogp_core.touch_anything", { description = "Act on entities owned by anybody", min = "superadmin" })

local owned = setmetatable({}, { __mode = "k" }) -- entity -> true, for GetOwned

local function idOf(who)
    if who == nil then return nil end
    if type(who) == "string" then return who end
    if type(who) == "table" and who.IsA and who:IsA(OGP.Player) then return who.id end
    if IsValid(who) and who.IsPlayer and who:IsPlayer() then return Ownership.IdOf(who) end
    return nil
end

local function nameOf(who, id)
    if type(who) == "table" and who.IsA and who:IsA(OGP.Player) then who = who:GetEntity() end
    if IsValid(who) and who.Nick then return who:Nick() end
    local ply = Ownership.FindPlayer(id)
    return ply and ply:Nick() or id
end

local function foreignCPPI() return CPPI ~= nil and not Ownership.IsCPPIProvider() end

-- Sets the owner of an entity. Returns true, or false and why.
function Ownership.Set(ent, owner)
    if type(ent) == "table" and ent.GetEntity and not ent.EntIndex then ent = ent:GetEntity() end
    if not IsValid(ent) then return false, "not a valid entity" end
    local id = idOf(owner)
    if owner ~= nil and not id then return false, "the owner must be a player, a player entity or an id" end
    local old = Ownership.GetOwnerId(ent)
    ent:SetNW2String(Ownership.OWNER_KEY, id or "")
    ent:SetNW2String(Ownership.NAME_KEY, id and tostring(nameOf(owner, id)) or "")
    ent:SetNW2String(Ownership.CO_KEY, "")
    ent.OGPOwnerId = id
    owned[ent] = id and true or nil
    if foreignCPPI() and ent.CPPISetOwner then
        local ply = Ownership.FindPlayer(id)
        if ply or not id then pcall(ent.CPPISetOwner, ent, ply) end
    end
    if old ~= id then hook.Run("OGP.OwnerChanged", ent, old, id) end
    return true
end

local function writeCo(ent, list)
    ent:SetNW2String(Ownership.CO_KEY, table.concat(list, ","))
end

function Ownership.AddCoOwner(ent, who)
    local id = idOf(who)
    if not IsValid(ent) or not id then return false, "needs an entity and a player" end
    if not Ownership.GetOwnerId(ent) then return false, "nobody owns it" end
    if Ownership.GetOwnerId(ent) == id then return false, "already the owner" end
    local list = Ownership.GetCoOwnerIds(ent)
    for _, other in ipairs(list) do if other == id then return false, "already a co-owner" end end
    list[#list + 1] = id
    writeCo(ent, list)
    hook.Run("OGP.CoOwnersChanged", ent)
    return true
end

function Ownership.RemoveCoOwner(ent, who)
    local id = idOf(who)
    local list = Ownership.GetCoOwnerIds(ent)
    for i, other in ipairs(list) do
        if other == id then
            table.remove(list, i)
            writeCo(ent, list)
            hook.Run("OGP.CoOwnersChanged", ent)
            return true
        end
    end
    return false, "not a co-owner"
end

function Ownership.GetOwned(who)
    local id = idOf(who)
    local list = {}
    for ent in pairs(owned) do
        if IsValid(ent) and Ownership.GetOwnerId(ent) == id then list[#list + 1] = ent end
    end
    table.sort(list, function(a, b) return a:EntIndex() < b:EntIndex() end)
    return list
end

function Ownership.CanTouch(ply, ent, action, detail)
    if not IsValid(ent) then return false end
    local decided = hook.Run("OGP.CanTouch", ply, ent, action, detail)
    if decided ~= nil then return decided == true end
    if not Ownership.GetOwnerId(ent) then return true end
    if Ownership.HasAccess(ent, ply) then return true end
    return OGP.Permissions.Has(ply, "ogp_core.touch_anything")
end

-- What players spawn is theirs.
local function claim(ply, ent)
    if IsValid(ent) and not Ownership.GetOwnerId(ent) then Ownership.Set(ent, ply) end
end
hook.Add("PlayerSpawnedProp", "OGP.Ownership", function(ply, _, ent) claim(ply, ent) end)
hook.Add("PlayerSpawnedRagdoll", "OGP.Ownership", function(ply, _, ent) claim(ply, ent) end)
hook.Add("PlayerSpawnedEffect", "OGP.Ownership", function(ply, _, ent) claim(ply, ent) end)
hook.Add("PlayerSpawnedSENT", "OGP.Ownership", function(ply, ent) claim(ply, ent) end)
hook.Add("PlayerSpawnedNPC", "OGP.Ownership", function(ply, ent) claim(ply, ent) end)
hook.Add("PlayerSpawnedVehicle", "OGP.Ownership", function(ply, ent) claim(ply, ent) end)
hook.Add("PlayerSpawnedSWEP", "OGP.Ownership", function(ply, ent) claim(ply, ent) end)
