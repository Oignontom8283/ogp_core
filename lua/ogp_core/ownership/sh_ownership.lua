-- Who owns an entity (a prop, a door, a vehicle...): one owner and, if they want, co-owners. Both sides read it:
--   OGP.Ownership.GetOwnerId(ent)      -- the id of the owner (OGP player id), or nil when nobody owns it
--   OGP.Ownership.GetOwner(ent)        -- the owner's player entity when they are connected, or nil
--   OGP.Ownership.GetOwnerName(ent)    -- the owner's name, even when they left (as it was when they got it)
--   OGP.Ownership.GetCoOwnerIds(ent)   -- { id, ... }
--   OGP.Ownership.IsOwner(ent, ply)    -- ply is the owner
--   OGP.Ownership.HasAccess(ent, ply)  -- ply is the owner or a co-owner
-- The server changes it (sv_ownership.lua). When no other prop protection gives CPPI, OGP gives it, so addons that ask an entity
-- for its owner the usual way (ent:CPPIGetOwner()) get this owner.

OGP.Ownership = OGP.Ownership or {}
local Ownership = OGP.Ownership

Ownership.OWNER_KEY = "OGP.Owner"
Ownership.NAME_KEY = "OGP.OwnerName"
Ownership.CO_KEY = "OGP.CoOwners"
Ownership.CPPI_NAME = "OGP"

-- The OGP id of a player entity (the same rule as OGP.Players on the server).
function Ownership.IdOf(ply)
    if not IsValid(ply) then return nil end
    if ply:IsBot() then return "bot_" .. string.lower((string.gsub(ply:Nick(), "[^%w]", "_"))) end
    return ply:SteamID64() or ("unknown_" .. ply:EntIndex())
end

local function read(ent, key)
    if not IsValid(ent) or not ent.GetNW2String then return nil end
    local value = ent:GetNW2String(key, "")
    if value == "" then return nil end
    return value
end

function Ownership.GetOwnerId(ent) return read(ent, Ownership.OWNER_KEY) end

function Ownership.GetOwnerName(ent) return read(ent, Ownership.NAME_KEY) end

function Ownership.FindPlayer(id)
    if not id then return nil end
    for _, ply in ipairs(player.GetAll()) do
        if Ownership.IdOf(ply) == id then return ply end
    end
    return nil
end

function Ownership.GetOwner(ent) return Ownership.FindPlayer(Ownership.GetOwnerId(ent)) end

function Ownership.GetCoOwnerIds(ent)
    local list = {}
    for id in string.gmatch(read(ent, Ownership.CO_KEY) or "", "[^,]+") do list[#list + 1] = id end
    return list
end

function Ownership.IsOwner(ent, ply)
    local id = Ownership.GetOwnerId(ent)
    return id ~= nil and id == Ownership.IdOf(ply)
end

function Ownership.HasAccess(ent, ply)
    local me = Ownership.IdOf(ply)
    if not me then return false end
    if Ownership.GetOwnerId(ent) == me then return true end
    for _, id in ipairs(Ownership.GetCoOwnerIds(ent)) do
        if id == me then return true end
    end
    return false
end

-- Whether OGP is the one answering CPPI (no other prop protection took it).
function Ownership.IsCPPIProvider()
    return CPPI ~= nil and CPPI.GetName ~= nil and CPPI:GetName() == Ownership.CPPI_NAME
end

-- CPPI, the interface prop protections share. Given only when nobody gives it: a prop protection that loads later (FPP, which comes
-- with DarkRP) puts its own in place, and OGP then follows it (sv_ownership.lua).
if CPPI == nil then
    CPPI = {}
    CPPI.CPPI_DEFER = 7971 -- "OG"
    CPPI.CPPI_NOTIMPLEMENTED = 7980 -- "OP"
    function CPPI:GetName() return Ownership.CPPI_NAME end
    function CPPI:GetVersion() return OGP.Version end
    function CPPI:GetInterfaceVersion() return 1.3 end
    function CPPI:GetNameFromUID() return CPPI.CPPI_NOTIMPLEMENTED end

    local PLAYER = FindMetaTable("Player")
    function PLAYER:CPPIGetFriends() return CPPI.CPPI_NOTIMPLEMENTED end

    local ENTITY = FindMetaTable("Entity")
    function ENTITY:CPPIGetOwner()
        local id = Ownership.GetOwnerId(self)
        if not id then return nil, nil end
        return Ownership.FindPlayer(id), id
    end

    if SERVER then
        function ENTITY:CPPISetOwner(ply)
            Ownership.Set(self, ply)
            return true
        end
        function ENTITY:CPPISetOwnerUID(uid)
            if uid == nil then Ownership.Set(self, nil) return true end
            return false
        end
        local function can(action)
            return function(self, ply, detail) return Ownership.CanTouch(ply, self, action, detail) end
        end
        ENTITY.CPPICanTool = can("tool")
        ENTITY.CPPICanPhysgun = can("physgun")
        ENTITY.CPPICanPickup = can("pickup")
        ENTITY.CPPICanPunt = can("punt")
        ENTITY.CPPICanUse = can("use")
        ENTITY.CPPICanDamage = can("damage")
        ENTITY.CPPIDrive = can("drive")
        ENTITY.CPPICanProperty = can("property")
        function ENTITY:CPPICanEditVariable(ply) return Ownership.CanTouch(ply, self, "property", "editentity") end
    end
end
