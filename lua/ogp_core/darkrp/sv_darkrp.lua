-- The link with DarkRP. OGP does not call DarkRP from addons: they use OGP, and this is the only file that knows
-- DarkRP's names. What is linked: notifications. The money (OGP RP's money module follows DarkRP's own) and the jobs (OGP RP
-- switches its own off) ask OGP.DarkRP.IsRunning(). The police (wanted, arrest, gun license) is not linked on purpose.
--
-- DarkRP is loaded after OGP, so nothing here looks at it before it is used.

OGP.DarkRP = OGP.DarkRP or {}
local DarkRP_ = OGP.DarkRP
local Player = OGP.Player

local KINDS = { generic = 0, error = 1, undo = 2, hint = 3, cleanup = 4 }

util.AddNetworkString("ogp_notice")

-- Is the server running DarkRP? Not when an addon only stands in for it (see SetEmulator).
function DarkRP_.IsRunning()
    if DarkRP_._emulator then return false end
    return type(DarkRP) == "table" and type(DarkRP.notify) == "function"
end

-- An addon that gives addons made for DarkRP the functions of DarkRP on top of OGP says so here, before it makes the table
-- DarkRP: OGP then knows that DarkRP is not the real one, and lets OGP RP keep its own jobs and money, and notices.
function DarkRP_.SetEmulator(name)
    if type(name) ~= "string" or name == "" then error("OGP.DarkRP.SetEmulator: give the name of the addon", 2) end
    DarkRP_._emulator = name
end

-- The name of the addon that stands in for DarkRP, or nil.
function DarkRP_.GetEmulator() return DarkRP_._emulator end

-- Notices ------------------------------------------------------------------------------------------------------------

-- Shows a message in the corner of the screen: through DarkRP's notifications when it runs, else the game's own (cl_darkrp.lua).
--   player:Notice("Saved.")  player:Notice("Not enough money", "error", 6)
-- kind: "generic" (default), "error", "undo", "hint" or "cleanup". seconds: how long, 4 by default.
function Player:Notice(text, kind, seconds)
    kind = kind or "generic"
    seconds = seconds or 4
    if type(text) ~= "string" or text == "" then error("a notice needs a text", 2) end
    if KINDS[kind] == nil then error("unknown kind of notice '" .. tostring(kind) .. "' (generic, error, undo, hint or cleanup)", 2) end
    if type(seconds) ~= "number" or seconds <= 0 then error("the duration of a notice is a number of seconds above zero", 2) end

    if DarkRP_.IsRunning() then
        DarkRP.notify(self:GetEntity(), KINDS[kind], seconds, text)
    else
        net.Start("ogp_notice")
        net.WriteString(text)
        net.WriteUInt(KINDS[kind], 3)
        net.WriteUInt(math.min(math.ceil(seconds), 255), 8)
        net.Send(self:GetEntity())
    end
end
